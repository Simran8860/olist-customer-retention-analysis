
-- =====================================================================
-- 05_retention_drivers_and_clv.sql
--
-- Q: What about a customer's FIRST order predicts whether they return?
--
-- NOTE:
-- Olist's core dataset has no acquisition-channel field, so we
-- analyse first-order drivers instead:
-- category, delivery experience, review score, payment type,
-- state, and order value.
--
-- METHOD:
-- "Returned within 180 days" only for customers whose first order
-- is >= 180 days before the end of the data.
-- This avoids right-censoring bias.
-- =====================================================================


-- STEP 1: BUILD FIRST-ORDER OUTCOMES MATERIALIZED VIEW

DROP MATERIALIZED VIEW IF EXISTS stg.first_order_outcomes;

CREATE MATERIALIZED VIEW stg.first_order_outcomes AS

WITH data_end AS (
    SELECT MAX(purchase_ts) AS max_ts
    FROM stg.orders
),

second_order AS (
    SELECT
        customer_unique_id,
        MIN(purchase_ts) AS second_ts

    FROM (
        SELECT
            customer_unique_id,
            purchase_ts,

            ROW_NUMBER() OVER (
                PARTITION BY customer_unique_id
                ORDER BY purchase_ts, order_id
            ) AS rn

        FROM stg.orders
    ) x

    WHERE rn = 2

    GROUP BY customer_unique_id
)

SELECT
    f.customer_unique_id,
    f.cohort_month,
    f.customer_state,
    f.first_order_value,
    f.first_order_late,
    f.first_order_review,

    oc.category AS first_category,

    (
        s.second_ts IS NOT NULL
        AND s.second_ts <= f.first_order_ts + INTERVAL '180 days'
    ) AS returned_180d

FROM stg.customer_first_order f

CROSS JOIN data_end d

JOIN stg.order_category oc
    ON oc.order_id = f.first_order_id

LEFT JOIN second_order s
    ON s.customer_unique_id = f.customer_unique_id

WHERE f.first_order_ts <= d.max_ts - INTERVAL '180 days';


ANALYZE stg.first_order_outcomes;


-- =====================================================================
-- STEP 2: BASELINE 180-DAY RETURN RATE
-- =====================================================================

SELECT
    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct

FROM stg.first_order_outcomes;


-- =====================================================================
-- STEP 3: DOES A LATE FIRST DELIVERY HURT REPEAT PURCHASE?
-- =====================================================================

-- moe_95_pts = 95% margin of error in percentage points:
-- 1.96 * sqrt(p(1-p)/n).
--
-- If two groups' ranges overlap, the gap may just be noise.
-- Mention this in your write-up.

SELECT
    first_order_late,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct,

    ROUND(
        100.0 * 1.96 * SQRT(
            AVG(returned_180d::int)
            * (1 - AVG(returned_180d::int))
            / COUNT(*)
        ),
        2
    ) AS moe_95_pts

FROM stg.first_order_outcomes

WHERE first_order_late IS NOT NULL

GROUP BY first_order_late;


-- =====================================================================
-- STEP 4: FIRST-ORDER REVIEW SCORE VS RETURN RATE
-- =====================================================================

SELECT
    first_order_review,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct

FROM stg.first_order_outcomes

WHERE first_order_review IS NOT NULL

GROUP BY first_order_review

ORDER BY first_order_review;


-- =====================================================================
-- STEP 5: FIRST-ORDER CATEGORY VS RETURN RATE
-- Minimum sample size to avoid noise.
-- =====================================================================

SELECT
    first_category,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct,

    ROUND(
        100.0 * 1.96 * SQRT(
            AVG(returned_180d::int)
            * (1 - AVG(returned_180d::int))
            / COUNT(*)
        ),
        2
    ) AS moe_95_pts,

    ROUND(
        100.0 * AVG(returned_180d::int)
        - (
            SELECT 100.0 * AVG(returned_180d::int)
            FROM stg.first_order_outcomes
        ),
        2
    ) AS pts_vs_baseline

FROM stg.first_order_outcomes

GROUP BY first_category

HAVING COUNT(*) >= 300

ORDER BY return_rate_pct DESC;


-- =====================================================================
-- STEP 6: STATE VS RETURN RATE
-- =====================================================================

SELECT
    customer_state,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct

FROM stg.first_order_outcomes

GROUP BY customer_state

HAVING COUNT(*) >= 500

ORDER BY return_rate_pct DESC;


-- =====================================================================
-- STEP 7: FIRST-ORDER VALUE QUARTILE VS RETURN RATE
-- =====================================================================

SELECT
    quartile,

    MIN(first_order_value) AS min_value,

    MAX(first_order_value) AS max_value,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(returned_180d::int),
        2
    ) AS return_rate_pct

FROM (
    SELECT
        *,
        NTILE(4) OVER (
            ORDER BY first_order_value
        ) AS quartile

    FROM stg.first_order_outcomes

) q

GROUP BY quartile

ORDER BY quartile;


-- =====================================================================
-- STEP 8: PAYMENT TYPE OF FIRST ORDER VS RETURN RATE
-- =====================================================================

SELECT
    p.payment_type,

    COUNT(*) AS customers,

    ROUND(
        100.0 * AVG(o.returned_180d::int),
        2
    ) AS return_rate_pct

FROM stg.first_order_outcomes o

JOIN stg.customer_first_order f
    USING (customer_unique_id)

JOIN (
    -- Main payment method = largest payment on the order

    SELECT
        order_id,
        payment_type

    FROM (
        SELECT
            order_id,
            payment_type,

            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY payment_value DESC
            ) AS rn

        FROM raw.order_payments

    ) x

    WHERE rn = 1

) p
    ON p.order_id = f.first_order_id

GROUP BY p.payment_type

HAVING COUNT(*) >= 200

ORDER BY return_rate_pct DESC;


-- =====================================================================
-- STEP 9: CUSTOMER LIFETIME VALUE (OBSERVED REVENUE)
-- By first-order category.
-- =====================================================================

SELECT
    oc.category AS first_category,

    COUNT(*) AS customers,

    ROUND(
        AVG(t.total_revenue),
        2
    ) AS avg_ltv,

    ROUND(
        AVG(t.orders),
        3
    ) AS avg_orders

FROM stg.customer_first_order f

JOIN stg.order_category oc
    ON oc.order_id = f.first_order_id

JOIN (
    SELECT
        customer_unique_id,

        SUM(order_value) AS total_revenue,

        COUNT(*) AS orders

    FROM stg.orders

    GROUP BY customer_unique_id

) t
    USING (customer_unique_id)

GROUP BY oc.category

HAVING COUNT(*) >= 300

ORDER BY avg_ltv DESC;
