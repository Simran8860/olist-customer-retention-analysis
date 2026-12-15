-- ============================================================
-- OLIST DATA ANALYTICS PROJECT
-- STEP 02: BUILD CLEAN STAGING LAYER
-- Database: olist_analytics
--
-- Design rules
--   * Customer identity = customer_unique_id (NOT customer_id).
--   * An order is "eligible" if it is not canceled/unavailable AND has
--     at least one line item (otherwise it has no value).
--   * "Order value" = SUM(price + freight_value). This is gross order value
--     (GMV), not Olist's own revenue.
--   * Every ROW_NUMBER() has a unique tie-breaker so results are reproducible.
-- ============================================================


-- 1. Recreate staging schema
-- WARNING: DROP SCHEMA ... CASCADE removes every object in stg.
-- It does not delete raw source tables. Keep unrelated objects out of stg.

DROP SCHEMA IF EXISTS stg CASCADE;
CREATE SCHEMA stg;


-- 2. ORDER-LEVEL REVENUE
-- Aggregate order items before joining to avoid double counting.

CREATE VIEW stg.order_revenue AS
SELECT
    order_id,
    SUM(price)                  AS item_revenue,
    SUM(freight_value)          AS freight,
    SUM(price + freight_value)  AS order_value,
    COUNT(*)                    AS items
FROM raw.order_items
GROUP BY order_id;


-- 3. LATEST REVIEW PER ORDER
-- If an order has multiple reviews, retain the latest one.
-- review_id is the final tie-breaker so the pick is deterministic.

CREATE VIEW stg.order_review AS
SELECT
    order_id,
    review_score
FROM (
    SELECT
        order_id,
        review_score,
        ROW_NUMBER() OVER (
            PARTITION BY order_id
            ORDER BY review_answer_timestamp DESC NULLS LAST,
                     review_id DESC NULLS LAST,
                     review_score DESC NULLS LAST
        ) AS rn
    FROM raw.order_reviews
) r
WHERE rn = 1;


-- 4. MAIN CLEAN ORDERS
-- One row per eligible order with customer, revenue and review details.
--
-- delivered_late: TRUE when the order arrived on a LATER CALENDAR DAY than
-- the estimated delivery date. Dates (not timestamps) are compared because
-- the estimate is a date; see 01_data_quality_checks.sql, check 8.
-- NULL when the order has not been delivered.

CREATE MATERIALIZED VIEW stg.orders AS
SELECT
    o.order_id,
    c.customer_unique_id,
    c.customer_state,
    o.order_status,
    o.order_purchase_timestamp                    AS purchase_ts,
    o.order_purchase_timestamp::date              AS purchase_date,
    DATE_TRUNC('month', o.order_purchase_timestamp)::date AS purchase_month,
    o.order_delivered_customer_date               AS delivered_ts,
    o.order_estimated_delivery_date               AS estimated_delivery_ts,
    (
        o.order_delivered_customer_date::date
        > o.order_estimated_delivery_date::date
    )                                             AS delivered_late,
    (
        o.order_delivered_customer_date::date
        - o.order_estimated_delivery_date::date
    )                                             AS delivery_delay_days,
    (
        o.order_delivered_customer_date::date
        - o.order_estimated_delivery_date::date
    )                                             AS delivery_delay_days,
    r.order_value,
    r.items,
    rv.review_score

FROM raw.orders o

JOIN raw.customers c
    ON c.customer_id = o.customer_id

-- INNER JOIN on purpose: orders with no items have no value and are dropped.
-- The number dropped is reported in the validation block below.
JOIN stg.order_revenue r
    ON r.order_id = o.order_id

LEFT JOIN stg.order_review rv
    ON rv.order_id = o.order_id

WHERE o.order_status IS NOT NULL
  AND o.order_status NOT IN ('canceled', 'unavailable')
  AND o.order_purchase_timestamp IS NOT NULL;

CREATE UNIQUE INDEX ux_stg_orders_order_id ON stg.orders (order_id);
CREATE INDEX ix_stg_orders_customer        ON stg.orders (customer_unique_id);


-- 5. PRIMARY CATEGORY PER ORDER
-- Category of the highest-priced item in each order.
-- Untranslated categories fall back to the Portuguese name, then 'unknown'.

CREATE MATERIALIZED VIEW stg.order_category AS
SELECT
    order_id,
    category
FROM (
    SELECT
        i.order_id,
        COALESCE(
            t.product_category_name_english,
            p.product_category_name,
            'unknown'
        ) AS category,

        ROW_NUMBER() OVER (
            PARTITION BY i.order_id
            ORDER BY i.price DESC, i.order_item_id
        ) AS rn

    FROM raw.order_items i

    LEFT JOIN raw.products p
        ON p.product_id = i.product_id

    LEFT JOIN raw.category_translation t
        ON t.product_category_name = p.product_category_name

) x
WHERE rn = 1;

CREATE UNIQUE INDEX ux_stg_order_category_order ON stg.order_category (order_id);


-- 6. FIRST ORDER PER CUSTOMER
-- Customer identity = customer_unique_id.
-- Note: "first order" means first ELIGIBLE order. If a customer's real first
-- order was canceled, their next eligible order becomes the first order.

CREATE MATERIALIZED VIEW stg.customer_first_order AS
SELECT
    customer_unique_id,
    order_id         AS first_order_id,
    purchase_ts      AS first_order_ts,
    purchase_month   AS cohort_month,
    customer_state,
    order_value      AS first_order_value,
    delivered_late   AS first_order_late,
    review_score     AS first_order_review

FROM (
    SELECT
        o.*,
        ROW_NUMBER() OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts, order_id
        ) AS rn
    FROM stg.orders o
) x
WHERE rn = 1;

CREATE UNIQUE INDEX ux_stg_first_order_customer
    ON stg.customer_first_order (customer_unique_id);


-- 7. UPDATE QUERY PLANNER STATISTICS

ANALYZE stg.orders;
ANALYZE stg.order_category;
ANALYZE stg.customer_first_order;


-- 8. VALIDATION A: RECONCILE EVERY RAW ORDER
-- The mutually exclusive buckets are:
--   excluded by status, missing status, missing purchase timestamp,
--   excluded by required customer/item joins, and staged orders.

WITH counts AS (
    SELECT
        (SELECT COUNT(*) FROM raw.orders) AS raw_orders,
        (SELECT COUNT(*) FROM raw.orders
          WHERE order_status IN ('canceled', 'unavailable')) AS excluded_by_status,
        (SELECT COUNT(*) FROM raw.orders
          WHERE order_status IS NULL) AS missing_status,
        (SELECT COUNT(*) FROM raw.orders
          WHERE order_status IS NOT NULL
            AND order_status NOT IN ('canceled', 'unavailable')
            AND order_purchase_timestamp IS NULL) AS missing_purchase_timestamp,
        (SELECT COUNT(*) FROM raw.orders o
          WHERE o.order_status IS NOT NULL
            AND o.order_status NOT IN ('canceled', 'unavailable')
            AND o.order_purchase_timestamp IS NOT NULL
            AND (
                NOT EXISTS (SELECT 1 FROM raw.order_items i WHERE i.order_id = o.order_id)
                OR NOT EXISTS (SELECT 1 FROM raw.customers c WHERE c.customer_id = o.customer_id)
            )) AS excluded_by_required_joins,
        (SELECT COUNT(*) FROM stg.orders) AS clean_orders,
        (SELECT COUNT(DISTINCT customer_unique_id) FROM stg.orders) AS customers,
        (SELECT COUNT(*) FROM stg.customer_first_order) AS first_order_rows
)
SELECT *,
       raw_orders - excluded_by_status - missing_status
         - missing_purchase_timestamp - excluded_by_required_joins - clean_orders
           AS reconciliation_difference
FROM counts;


-- 9. VALIDATION B: ASSERTIONS (the script fails loudly if a core invariant breaks)

DO $$
DECLARE
    n_orders bigint;
    n_distinct bigint;
    n_customers bigint;
    n_first bigint;
    n_no_cat bigint;
    n_raw bigint;
    n_status bigint;
    n_null_status bigint;
    n_missing_purchase_ts bigint;
    n_join_excluded bigint;
BEGIN
    SELECT COUNT(*), COUNT(DISTINCT order_id), COUNT(DISTINCT customer_unique_id)
      INTO n_orders, n_distinct, n_customers
      FROM stg.orders;

    SELECT COUNT(*) INTO n_first
      FROM stg.customer_first_order;

    SELECT COUNT(*) INTO n_no_cat
      FROM stg.orders o
      LEFT JOIN stg.order_category c ON c.order_id = o.order_id
     WHERE c.order_id IS NULL;

    SELECT COUNT(*) INTO n_raw FROM raw.orders;

    SELECT COUNT(*) INTO n_status
      FROM raw.orders
     WHERE order_status IN ('canceled', 'unavailable');

    SELECT COUNT(*) INTO n_null_status
      FROM raw.orders
     WHERE order_status IS NULL;

    SELECT COUNT(*) INTO n_missing_purchase_ts
      FROM raw.orders
     WHERE order_status IS NOT NULL
       AND order_status NOT IN ('canceled', 'unavailable')
       AND order_purchase_timestamp IS NULL;

    SELECT COUNT(*) INTO n_join_excluded
      FROM raw.orders o
     WHERE o.order_status IS NOT NULL
       AND o.order_status NOT IN ('canceled', 'unavailable')
       AND o.order_purchase_timestamp IS NOT NULL
       AND (
           NOT EXISTS (SELECT 1 FROM raw.order_items i WHERE i.order_id = o.order_id)
           OR NOT EXISTS (SELECT 1 FROM raw.customers c WHERE c.customer_id = o.customer_id)
       );

    IF n_orders <> n_distinct THEN
        RAISE EXCEPTION 'stg.orders has duplicate order_ids';
    END IF;
    IF n_customers <> n_first THEN
        RAISE EXCEPTION 'customer_first_order must have one row per customer (% vs %)',
                        n_customers, n_first;
    END IF;
    IF n_no_cat <> 0 THEN
        RAISE EXCEPTION '% eligible orders have no category row', n_no_cat;
    END IF;
    IF n_raw <> n_status + n_null_status + n_missing_purchase_ts + n_join_excluded + n_orders THEN
        RAISE EXCEPTION
            'order reconciliation failed: raw % <> status % + null_status % + missing_purchase_ts % + join_excluded % + clean %',
            n_raw, n_status, n_null_status, n_missing_purchase_ts, n_join_excluded, n_orders;
    END IF;

    RAISE NOTICE 'stg checks passed: % eligible orders, % customers', n_orders, n_customers;
END
$$;
