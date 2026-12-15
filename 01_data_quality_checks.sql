-- =====================================================================
-- 01_data_quality_checks.sql
-- Profile all seven raw tables before analytical transformations.
-- Run after importing the seven source CSVs.
-- These are diagnostic queries: inspect the outputs before proceeding.
-- =====================================================================

-- 1. Row counts for all seven source tables
SELECT 'customers' AS tbl, COUNT(*) AS row_count FROM raw.customers
UNION ALL SELECT 'orders', COUNT(*) FROM raw.orders
UNION ALL SELECT 'order_items', COUNT(*) FROM raw.order_items
UNION ALL SELECT 'order_payments', COUNT(*) FROM raw.order_payments
UNION ALL SELECT 'order_reviews', COUNT(*) FROM raw.order_reviews
UNION ALL SELECT 'products', COUNT(*) FROM raw.products
UNION ALL SELECT 'category_translation', COUNT(*) FROM raw.category_translation
ORDER BY tbl;

-- 2. customer_id vs customer_unique_id
SELECT
    COUNT(DISTINCT customer_id) AS distinct_customer_ids,
    COUNT(DISTINCT customer_unique_id) AS distinct_real_customers
FROM raw.customers;

-- 3. Order status distribution
SELECT
    order_status,
    COUNT(*) AS orders,
    ROUND(100.0 * COUNT(*) / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM raw.orders
GROUP BY order_status
ORDER BY orders DESC;

-- 4. Orders by purchase month
SELECT
    DATE_TRUNC('month', order_purchase_timestamp)::date AS month,
    COUNT(*) AS orders
FROM raw.orders
GROUP BY 1
ORDER BY 1;

-- 5. Orders without line items, by status
SELECT
    o.order_status,
    COUNT(*) AS orders_without_items
FROM raw.orders o
WHERE NOT EXISTS (
    SELECT 1 FROM raw.order_items i WHERE i.order_id = o.order_id
)
GROUP BY o.order_status
ORDER BY orders_without_items DESC;

-- 6. Customer/order referential integrity and missing fields
SELECT
    COUNT(*) FILTER (WHERE c.customer_id IS NULL) AS orders_without_customer_match,
    COUNT(*) FILTER (WHERE o.order_purchase_timestamp IS NULL) AS orders_without_purchase_timestamp,
    COUNT(*) FILTER (WHERE o.order_status IS NULL) AS orders_without_status
FROM raw.orders o
LEFT JOIN raw.customers c ON c.customer_id = o.customer_id;

-- 7. Illogical timestamps and missing estimated dates
SELECT
    COUNT(*) FILTER (WHERE order_delivered_customer_date < order_purchase_timestamp) AS delivered_before_purchase,
    COUNT(*) FILTER (WHERE order_approved_at < order_purchase_timestamp) AS approved_before_purchase,
    COUNT(*) FILTER (
        WHERE order_status = 'delivered'
          AND order_delivered_customer_date IS NULL
    ) AS delivered_but_no_date,
    COUNT(*) FILTER (WHERE order_estimated_delivery_date IS NULL) AS missing_estimated_delivery_date
FROM raw.orders;

-- 8. Estimated-delivery timestamp diagnostic.
-- If the estimated timestamp is always midnight, compare dates rather than
-- timestamps when deriving delivered_late in 02_build_clean_layer.sql.
SELECT
    COUNT(*) AS orders_with_estimated_delivery_date,
    COUNT(*) FILTER (
        WHERE order_estimated_delivery_date::time = TIME '00:00:00'
    ) AS estimated_delivery_at_midnight,
    COUNT(*) FILTER (
        WHERE order_estimated_delivery_date::time <> TIME '00:00:00'
    ) AS estimated_delivery_with_time_component
FROM raw.orders
WHERE order_estimated_delivery_date IS NOT NULL;

-- 9. Duplicate review IDs and multiple reviews per order
SELECT COUNT(*) AS duplicated_review_ids
FROM (
    SELECT review_id
    FROM raw.order_reviews
    WHERE review_id IS NOT NULL
    GROUP BY review_id
    HAVING COUNT(*) > 1
) d;

SELECT COUNT(*) AS orders_with_multiple_reviews
FROM (
    SELECT order_id
    FROM raw.order_reviews
    GROUP BY order_id
    HAVING COUNT(*) > 1
) d;

-- 10. Payments vs item value. FULL OUTER JOIN retains unmatched orders.
WITH items AS (
    SELECT order_id, SUM(price + freight_value) AS items_total
    FROM raw.order_items
    GROUP BY order_id
),
pay AS (
    SELECT order_id, SUM(payment_value) AS paid_total
    FROM raw.order_payments
    GROUP BY order_id
),
recon AS (
    SELECT
        COALESCE(i.order_id, p.order_id) AS order_id,
        i.items_total,
        p.paid_total
    FROM items i
    FULL OUTER JOIN pay p USING (order_id)
)
SELECT
    COUNT(*) AS order_ids_in_either_table,
    COUNT(*) FILTER (WHERE items_total IS NULL) AS orders_with_payment_but_no_items,
    COUNT(*) FILTER (WHERE paid_total IS NULL) AS orders_with_items_but_no_payment,
    COUNT(*) FILTER (
        WHERE items_total IS NOT NULL
          AND paid_total IS NOT NULL
          AND ABS(items_total - paid_total) > 1
    ) AS mismatched_over_1_brl,
    ROUND(AVG(ABS(items_total - paid_total)) FILTER (
        WHERE items_total IS NOT NULL AND paid_total IS NOT NULL
    ), 2) AS avg_absolute_difference_brl
FROM recon;

-- 11. Item price and freight quality
SELECT
    COUNT(*) AS item_rows,
    COUNT(*) FILTER (WHERE price IS NULL) AS null_prices,
    COUNT(*) FILTER (WHERE price <= 0) AS nonpositive_prices,
    COUNT(*) FILTER (WHERE freight_value IS NULL) AS null_freight,
    COUNT(*) FILTER (WHERE freight_value < 0) AS negative_freight
FROM raw.order_items;

-- 12. Products with missing or untranslated categories
SELECT
    COUNT(*) FILTER (WHERE p.product_category_name IS NULL) AS products_missing_category,
    COUNT(*) FILTER (
        WHERE p.product_category_name IS NOT NULL
          AND t.product_category_name IS NULL
    ) AS products_without_translation_row,
    COUNT(*) FILTER (
        WHERE p.product_category_name IS NOT NULL
          AND t.product_category_name IS NOT NULL
          AND t.product_category_name_english IS NULL
    ) AS products_with_null_english_translation
FROM raw.products p
LEFT JOIN raw.category_translation t
    ON t.product_category_name = p.product_category_name;

-- 13. Duplicate order-item keys (should be zero if the declared PK was enforced)
SELECT COUNT(*) AS duplicated_order_item_keys
FROM (
    SELECT order_id, order_item_id
    FROM raw.order_items
    GROUP BY order_id, order_item_id
    HAVING COUNT(*) > 1
) d;

-- 14. KEY QUALITY INDICATORS IN ONE RESULT GRID
-- Use this result for the README data-quality summary after running checks 1-13.

WITH payment_items AS (
    SELECT order_id, SUM(price + freight_value) AS items_total
    FROM raw.order_items
    GROUP BY order_id
),
payment_totals AS (
    SELECT order_id, SUM(payment_value) AS paid_total
    FROM raw.order_payments
    GROUP BY order_id
),
payment_recon AS (
    SELECT
        COALESCE(i.order_id, p.order_id) AS order_id,
        i.items_total,
        p.paid_total
    FROM payment_items i
    FULL OUTER JOIN payment_totals p USING (order_id)
),
quality_metrics AS (
    SELECT 'raw_customers_rows' AS metric, COUNT(*)::numeric AS metric_value FROM raw.customers
    UNION ALL SELECT 'raw_orders_rows', COUNT(*)::numeric FROM raw.orders
    UNION ALL SELECT 'raw_order_items_rows', COUNT(*)::numeric FROM raw.order_items
    UNION ALL SELECT 'raw_order_payments_rows', COUNT(*)::numeric FROM raw.order_payments
    UNION ALL SELECT 'raw_order_reviews_rows', COUNT(*)::numeric FROM raw.order_reviews
    UNION ALL SELECT 'raw_products_rows', COUNT(*)::numeric FROM raw.products
    UNION ALL SELECT 'raw_category_translation_rows', COUNT(*)::numeric FROM raw.category_translation

    UNION ALL
    SELECT 'eligible_orders_without_items', COUNT(*)::numeric
    FROM raw.orders o
    WHERE o.order_status NOT IN ('canceled', 'unavailable')
      AND NOT EXISTS (SELECT 1 FROM raw.order_items i WHERE i.order_id = o.order_id)

    UNION ALL
    SELECT 'orders_without_customer_match', COUNT(*)::numeric
    FROM raw.orders o
    LEFT JOIN raw.customers c ON c.customer_id = o.customer_id
    WHERE c.customer_id IS NULL

    UNION ALL
    SELECT 'orders_with_multiple_reviews', COUNT(*)::numeric
    FROM (
        SELECT order_id
        FROM raw.order_reviews
        GROUP BY order_id
        HAVING COUNT(*) > 1
    ) x

    UNION ALL
    SELECT 'payment_item_mismatches_over_1_brl', COUNT(*)::numeric
    FROM payment_recon
    WHERE items_total IS NOT NULL
      AND paid_total IS NOT NULL
      AND ABS(items_total - paid_total) > 1

    UNION ALL
    SELECT 'orders_with_payment_but_no_items', COUNT(*)::numeric
    FROM payment_recon
    WHERE items_total IS NULL AND paid_total IS NOT NULL

    UNION ALL
    SELECT 'orders_with_items_but_no_payment', COUNT(*)::numeric
    FROM payment_recon
    WHERE items_total IS NOT NULL AND paid_total IS NULL

    UNION ALL
    SELECT 'estimated_delivery_at_midnight', COUNT(*)::numeric
    FROM raw.orders
    WHERE order_estimated_delivery_date IS NOT NULL
      AND order_estimated_delivery_date::time = TIME '00:00:00'

    UNION ALL
    SELECT 'estimated_delivery_with_time_component', COUNT(*)::numeric
    FROM raw.orders
    WHERE order_estimated_delivery_date IS NOT NULL
      AND order_estimated_delivery_date::time <> TIME '00:00:00'

    UNION ALL
    SELECT 'products_missing_category', COUNT(*)::numeric
    FROM raw.products
    WHERE product_category_name IS NULL

    UNION ALL
    SELECT 'items_with_null_or_nonpositive_price', COUNT(*)::numeric
    FROM raw.order_items
    WHERE price IS NULL OR price <= 0

    UNION ALL
    SELECT 'items_with_null_or_negative_freight', COUNT(*)::numeric
    FROM raw.order_items
    WHERE freight_value IS NULL OR freight_value < 0
)
SELECT metric, metric_value
FROM quality_metrics
ORDER BY metric;

-- 15. Additional key-integrity checks from the source tables
SELECT
    (SELECT COUNT(*) - COUNT(DISTINCT order_id)
       FROM raw.orders) AS duplicate_order_ids,
    (SELECT COUNT(*) - COUNT(DISTINCT customer_id)
       FROM raw.customers) AS duplicate_customer_ids,
    (SELECT COUNT(*) FROM raw.order_items i
      WHERE NOT EXISTS (
          SELECT 1 FROM raw.orders o WHERE o.order_id = i.order_id
      )) AS items_without_order,
    (SELECT COUNT(*) FROM raw.orders o
      WHERE NOT EXISTS (
          SELECT 1 FROM raw.customers c WHERE c.customer_id = o.customer_id
      )) AS orders_without_customer,
    (SELECT COUNT(*) FROM raw.orders WHERE order_status IS NULL)
        AS orders_without_status,
    (SELECT COUNT(*) FROM raw.orders WHERE order_purchase_timestamp IS NULL)
        AS orders_without_purchase_timestamp;

-- 16. Customer identity: count people represented by more than one customer_id
SELECT
    COUNT(*) AS real_customers,
    COUNT(*) FILTER (WHERE n_ids > 1) AS customers_with_multiple_ids,
    MAX(n_ids) AS max_customer_ids_for_one_person
FROM (
    SELECT customer_unique_id, COUNT(*) AS n_ids
    FROM raw.customers
    GROUP BY customer_unique_id
) t;

-- 17. Invalid review scores and duplicated review IDs
SELECT
    (SELECT COUNT(*) FROM raw.order_reviews
      WHERE review_score IS NULL OR review_score NOT BETWEEN 1 AND 5)
        AS invalid_review_scores,
    (SELECT COUNT(*) FROM (
        SELECT review_id
        FROM raw.order_reviews
        WHERE review_id IS NOT NULL
        GROUP BY review_id
        HAVING COUNT(*) > 1
    ) d) AS duplicated_review_ids;
