
-- ============================================================
-- OLIST DATA ANALYTICS PROJECT
-- STEP 02: BUILD CLEAN STAGING LAYER
-- Database: olist_analytics
-- ============================================================

-- 1. Recreate staging schema
-- WARNING: this drops and recreates the ENTIRE stg schema using CASCADE.
-- It does not delete raw source tables. Keep unrelated objects out of stg.
-- This script must be rerun before downstream analysis scripts.

DROP SCHEMA IF EXISTS stg CASCADE;
CREATE SCHEMA stg;


-- 2. ORDER-LEVEL REVENUE
-- Aggregate order items before joining to avoid double counting.

CREATE VIEW stg.order_revenue AS
SELECT
    order_id,
    SUM(price) AS item_revenue,
    SUM(freight_value) AS freight,
    SUM(price + freight_value) AS order_value,
    COUNT(*) AS items
FROM raw.order_items
GROUP BY order_id;


-- 3. LATEST REVIEW PER ORDER
-- If an order has multiple reviews, retain the latest one.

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
            ORDER BY review_answer_timestamp DESC NULLS LAST, review_id DESC NULLS LAST, review_score DESC NULLS LAST
        ) AS rn
    FROM raw.order_reviews
) r
WHERE rn = 1;


-- 4. MAIN CLEAN ORDERS
-- One row per valid order with customer, revenue and review details.

CREATE MATERIALIZED VIEW stg.orders AS
SELECT
    o.order_id,
    c.customer_unique_id,
    c.customer_state,
    o.order_status,
    o.order_purchase_timestamp AS purchase_ts,
    o.order_purchase_timestamp::date AS purchase_date,
    DATE_TRUNC(
        'month',
        o.order_purchase_timestamp
    )::date AS purchase_month,
    o.order_delivered_customer_date AS delivered_ts,
    o.order_estimated_delivery_date AS estimated_delivery_ts,
    -- Check diagnostic 8 in 01_data_quality_checks.sql before changing
    -- this rule. If estimated delivery timestamps are always midnight,
    -- compare DATE values here to avoid flagging same-day deliveries as late.
    (
        o.order_delivered_customer_date::date >
        o.order_estimated_delivery_date::date
    ) AS delivered_late,
    r.order_value,
    r.items,
    rv.review_score

FROM raw.orders o

JOIN raw.customers c
    ON c.customer_id = o.customer_id

JOIN stg.order_revenue r
    ON r.order_id = o.order_id

LEFT JOIN stg.order_review rv
    ON rv.order_id = o.order_id

WHERE o.order_status NOT IN ('canceled', 'unavailable');


-- 5. PRIMARY CATEGORY PER ORDER
-- Category of the highest-priced item in each order.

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


-- 6. FIRST ORDER PER CUSTOMER
-- Customer identity = customer_unique_id.

CREATE MATERIALIZED VIEW stg.customer_first_order AS
SELECT
    customer_unique_id,
    order_id AS first_order_id,
    purchase_ts AS first_order_ts,
    purchase_month AS cohort_month,
    customer_state,
    order_value AS first_order_value,
    delivered_late AS first_order_late,
    review_score AS first_order_review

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


-- 7. UPDATE QUERY PLANNER STATISTICS

ANALYZE stg.orders;
ANALYZE stg.order_category;
ANALYZE stg.customer_first_order;


-- 8. VALIDATION: RECONCILE ELIGIBLE RAW ORDERS TO STAGING
-- stg.orders requires a matched customer and at least one order-item row
-- because order_revenue is an inner join.

WITH eligible AS (
    SELECT *
    FROM raw.orders
    WHERE order_status NOT IN ('canceled', 'unavailable')
),
drop_reasons AS (
    SELECT
        e.order_id,
        NOT EXISTS (
            SELECT 1 FROM raw.order_items i WHERE i.order_id = e.order_id
        ) AS missing_items,
        NOT EXISTS (
            SELECT 1 FROM raw.customers c WHERE c.customer_id = e.customer_id
        ) AS missing_customer
    FROM eligible e
)
SELECT
    (SELECT COUNT(*) FROM raw.orders) AS raw_orders,
    (SELECT COUNT(*) FROM eligible) AS eligible_by_status,
    (SELECT COUNT(*) FROM stg.orders) AS staged_orders,
    (SELECT COUNT(*) FROM stg.customer_first_order) AS first_order_rows,
    (SELECT COUNT(*) FROM drop_reasons WHERE missing_items) AS eligible_orders_without_items,
    (SELECT COUNT(*) FROM drop_reasons WHERE missing_customer) AS eligible_orders_without_customer,
    (SELECT COUNT(*) FROM drop_reasons WHERE missing_items OR missing_customer) AS eligible_orders_excluded_by_required_joins,
    (SELECT COUNT(*) FROM eligible WHERE order_purchase_timestamp IS NULL) AS eligible_orders_without_purchase_timestamp;
