
-- =====================================================================
-- 01_data_quality_checks.sql
-- Goal: Find out what is wrong with the data BEFORE analysing it.
-- =====================================================================

-- 1. Row counts per table
SELECT 'customers' AS tbl, COUNT(*) FROM raw.customers
UNION ALL SELECT 'orders',         COUNT(*) FROM raw.orders
UNION ALL SELECT 'order_items',    COUNT(*) FROM raw.order_items
UNION ALL SELECT 'order_payments', COUNT(*) FROM raw.order_payments
UNION ALL SELECT 'order_reviews',  COUNT(*) FROM raw.order_reviews;

-- 2. customer_id vs customer_unique_id
-- Important: These are NOT the same thing.
SELECT COUNT(DISTINCT customer_id) AS distinct_customer_ids,
       COUNT(DISTINCT customer_unique_id) AS distinct_real_customers
FROM raw.customers;

-- 3. Order status distribution
SELECT order_status,
       COUNT(*) AS orders,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM raw.orders
GROUP BY order_status
ORDER BY orders DESC;

-- 4. Orders per month
SELECT DATE_TRUNC('month', order_purchase_timestamp)::date AS month,
       COUNT(*) AS orders
FROM raw.orders
GROUP BY 1
ORDER BY 1;

-- 5. Orders with no line items
SELECT o.order_status, COUNT(*) AS orders_without_items
FROM raw.orders o
LEFT JOIN raw.order_items i ON i.order_id = o.order_id
WHERE i.order_id IS NULL
GROUP BY o.order_status;

-- 6. Illogical timestamps
SELECT
  COUNT(*) FILTER (
      WHERE order_delivered_customer_date < order_purchase_timestamp
  ) AS delivered_before_purchase,

  COUNT(*) FILTER (
      WHERE order_approved_at < order_purchase_timestamp
  ) AS approved_before_purchase,

  COUNT(*) FILTER (
      WHERE order_status = 'delivered'
      AND order_delivered_customer_date IS NULL
  ) AS delivered_but_no_date
FROM raw.orders;


-- 7. Duplicate review_ids
SELECT COUNT(*) AS duplicated_review_ids
FROM (
    SELECT review_id
    FROM raw.order_reviews
    GROUP BY review_id
    HAVING COUNT(*) > 1
) d;

-- 8. Orders with more than one review
SELECT COUNT(*) AS orders_with_multiple_reviews
FROM (
    SELECT order_id
    FROM raw.order_reviews
    GROUP BY order_id
    HAVING COUNT(*) > 1
) d;

-- 9. Payments vs items reconciliation
WITH items AS (
    SELECT order_id, SUM(price + freight_value) AS items_total
    FROM raw.order_items
    GROUP BY order_id
),
pay AS (
    SELECT order_id, SUM(payment_value) AS paid_total
    FROM raw.order_payments
    GROUP BY order_id
)
SELECT COUNT(*) AS orders_compared,
       COUNT(*) FILTER (
           WHERE ABS(i.items_total - p.paid_total) > 1
       ) AS mismatched_over_1_brl
FROM items i
JOIN pay p USING (order_id);

-- 10. Products with missing category
SELECT COUNT(*) AS products_missing_category
FROM raw.products
WHERE product_category_name IS NULL;

-- 11. Categories with no English translation
SELECT DISTINCT p.product_category_name
FROM raw.products p
LEFT JOIN raw.category_translation t
USING (product_category_name)
WHERE p.product_category_name IS NOT NULL
  AND t.product_category_name IS NULL;
