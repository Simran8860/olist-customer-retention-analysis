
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


-- STEP 2B: REPEAT-ORDER TIMING SENSITIVITY ON THE MATURE 180-DAY POPULATION.
-- The raw 180-day outcome counts any second eligible order within 180 days.
-- This companion result identifies customers whose first second order was
-- within 24 hours; the adjusted rate excludes those near-immediate orders.

WITH ranked_orders AS (
    SELECT
        customer_unique_id,
        purchase_ts,
        ROW_NUMBER() OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts, order_id
        ) AS rn,
        LEAD(purchase_ts) OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts, order_id
        ) AS second_purchase_ts
    FROM stg.orders
),
second_order_gap AS (
    SELECT
        customer_unique_id,
        purchase_ts AS first_purchase_ts,
        second_purchase_ts
    FROM ranked_orders
    WHERE rn = 1
      AND second_purchase_ts IS NOT NULL
),
mature_population AS (
    SELECT customer_unique_id, returned_180d
    FROM stg.first_order_outcomes
)
SELECT
    COUNT(*) AS mature_customers,
    COUNT(*) FILTER (WHERE m.returned_180d) AS raw_180d_repeat_customers,
    COUNT(*) FILTER (
        WHERE m.returned_180d
          AND g.second_purchase_ts - g.first_purchase_ts < INTERVAL '24 hours'
    ) AS 180d_repeat_customers_with_second_order_within_24h,
    COUNT(*) FILTER (
        WHERE m.returned_180d
          AND g.second_purchase_ts - g.first_purchase_ts >= INTERVAL '24 hours'
    ) AS adjusted_180d_repeat_customers,
    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE m.returned_180d
              AND g.second_purchase_ts - g.first_purchase_ts >= INTERVAL '24 hours'
        ) / NULLIF(COUNT(*), 0),
        2
    ) AS adjusted_180d_repeat_rate_pct
FROM mature_population m
LEFT JOIN second_order_gap g USING (customer_unique_id);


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
-- Difference in 180-day return rates: not-late minus late.
-- Uses unrounded group proportions for the approximate Wald interval.
WITH g AS (
    SELECT
        first_order_late,
        COUNT(*) AS n,
        AVG(returned_180d::int) AS p
    FROM stg.first_order_outcomes
    WHERE first_order_late IS NOT NULL
    GROUP BY first_order_late
),
comparison AS (
    SELECT
        a.n AS not_late_n,
        b.n AS late_n,
        a.p AS not_late_p,
        b.p AS late_p,
        SQRT(
            a.p * (1 - a.p) / a.n
            + b.p * (1 - b.p) / b.n
        ) AS standard_error
    FROM g a
    JOIN g b
      ON a.first_order_late = false
     AND b.first_order_late = true
)
SELECT
    not_late_n,
    late_n,
    ROUND(100.0 * (not_late_p - late_p), 4) AS diff_pp,
    ROUND(100.0 * (not_late_p - late_p) - 1.96 * 100.0 * standard_error, 4) AS ci_low_pp,
    ROUND(100.0 * (not_late_p - late_p) + 1.96 * 100.0 * standard_error, 4) AS ci_high_pp,
    ROUND((not_late_p - late_p) / NULLIF(standard_error, 0), 3) AS z_score
FROM comparison;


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
-- Wilson score intervals are used because some categories have small
-- numbers of returners. Results are descriptive; many categories are
-- examined, so unadjusted intervals should not be read as confirmatory tests.

WITH category_stats AS (
    SELECT
        first_category,
        COUNT(*) AS customers,
        COUNT(*) FILTER (WHERE returned_180d) AS repeat_customers,
        (COUNT(*) FILTER (WHERE returned_180d))::numeric
            / NULLIF(COUNT(*), 0) AS p
    FROM stg.first_order_outcomes
    GROUP BY first_category
    HAVING COUNT(*) >= 300
),
baseline AS (
    SELECT AVG(returned_180d::int) AS baseline_p
    FROM stg.first_order_outcomes
),
wilson AS (
    SELECT
        s.*,
        (
            s.p + (1.96 * 1.96) / (2.0 * s.customers)
        ) / (
            1 + (1.96 * 1.96) / s.customers
        ) AS wilson_center,
        (
            1.96 * SQRT(
                s.p * (1 - s.p) / s.customers
                + (1.96 * 1.96) / (4.0 * s.customers * s.customers)
            )
        ) / (
            1 + (1.96 * 1.96) / s.customers
        ) AS wilson_half_width
    FROM category_stats s
)
SELECT
    w.first_category,
    w.customers,
    w.repeat_customers,
    ROUND(100.0 * w.p, 2) AS return_rate_pct,
    ROUND(100.0 * (w.wilson_center - w.wilson_half_width), 2) AS wilson_95_low_pct,
    ROUND(100.0 * (w.wilson_center + w.wilson_half_width), 2) AS wilson_95_high_pct,
    ROUND(100.0 * (w.p - b.baseline_p), 2) AS pts_vs_baseline
FROM wilson w
CROSS JOIN baseline b
ORDER BY return_rate_pct DESC;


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
            ORDER BY first_order_value, customer_unique_id
        ) AS quartile

    FROM stg.first_order_outcomes

) q

GROUP BY quartile

ORDER BY quartile;


-- =====================================================================
-- Difference in 180-day return rates: Q1 (lowest first-order value)
-- minus Q4 (highest first-order value). Uses unrounded proportions.

WITH customer_quartiles AS (
    SELECT
        *,
        NTILE(4) OVER (
            ORDER BY first_order_value, customer_unique_id
        ) AS quartile
    FROM stg.first_order_outcomes
),
q AS (
    SELECT
        quartile,
        COUNT(*) AS n,
        AVG(returned_180d::int) AS p
    FROM customer_quartiles
    WHERE quartile IN (1, 4)
    GROUP BY quartile
),
comparison AS (
    SELECT
        q1.n AS q1_n,
        q4.n AS q4_n,
        q1.p AS q1_p,
        q4.p AS q4_p,
        SQRT(
            q1.p * (1 - q1.p) / q1.n
            + q4.p * (1 - q4.p) / q4.n
        ) AS standard_error
    FROM q q1
    CROSS JOIN q q4
    WHERE q1.quartile = 1
      AND q4.quartile = 4
)
SELECT
    q1_n,
    q4_n,
    ROUND(100.0 * (q1_p - q4_p), 4) AS q1_minus_q4_diff_pp,
    ROUND(100.0 * (q1_p - q4_p) - 1.96 * 100.0 * standard_error, 4) AS ci_low_pp,
    ROUND(100.0 * (q1_p - q4_p) + 1.96 * 100.0 * standard_error, 4) AS ci_high_pp,
    ROUND((q1_p - q4_p) / NULLIF(standard_error, 0), 3) AS z_score
FROM comparison;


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
                ORDER BY payment_value DESC NULLS LAST, payment_sequential ASC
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
-- STEP 9: AVERAGE CUSTOMER REVENUE TO DATE
-- Historical revenue summed over the dataset's observation window.
-- This is not normalized for acquisition date; later cohorts have had less
-- time to generate revenue. Use Step 10 for a common 180-day repeat-revenue
-- comparison.

SELECT
    oc.category AS first_category,
    COUNT(*) AS customers,
    ROUND(AVG(t.total_revenue), 2) AS avg_customer_revenue_to_date,
    ROUND(AVG(t.orders), 3) AS avg_orders_to_date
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
) t USING (customer_unique_id)
GROUP BY oc.category
HAVING COUNT(*) >= 300
ORDER BY avg_customer_revenue_to_date DESC;


-- STEP 10: REPEAT REVENUE AFTER THE FIRST ORDER, WITH A COMMON 180-DAY WINDOW
-- Population is the mature first-order cohort in stg.first_order_outcomes.
-- Repeat revenue excludes the first order and includes subsequent eligible
-- orders strictly after the first purchase timestamp through day 180.
-- Average repeat revenue includes zero for customers who did not return.

WITH mature_customers AS (
    SELECT
        o.customer_unique_id,
        o.first_category,
        f.first_order_ts
    FROM stg.first_order_outcomes o
    JOIN stg.customer_first_order f USING (customer_unique_id)
),
customer_repeat_revenue AS (
    SELECT
        m.customer_unique_id,
        m.first_category,
        COALESCE(SUM(r.order_value), 0) AS repeat_revenue_180d
    FROM mature_customers m
    LEFT JOIN stg.orders r
        ON r.customer_unique_id = m.customer_unique_id
       AND r.purchase_ts > m.first_order_ts
       AND r.purchase_ts <= m.first_order_ts + INTERVAL '180 days'
    GROUP BY m.customer_unique_id, m.first_category
)
SELECT
    first_category,
    COUNT(*) AS mature_customers,
    COUNT(*) FILTER (WHERE repeat_revenue_180d > 0) AS repeat_customers_180d,
    ROUND(
        100.0 * COUNT(*) FILTER (WHERE repeat_revenue_180d > 0)
        / NULLIF(COUNT(*), 0),
        2
    ) AS repeat_rate_180d_pct,
    ROUND(AVG(repeat_revenue_180d), 2) AS avg_repeat_revenue_per_customer_180d,
    ROUND(
        AVG(repeat_revenue_180d) FILTER (WHERE repeat_revenue_180d > 0),
        2
    ) AS avg_repeat_revenue_per_returner_180d
FROM customer_repeat_revenue
GROUP BY first_category
HAVING COUNT(*) >= 300
ORDER BY avg_repeat_revenue_per_customer_180d DESC;


-- STEP 11: ILLUSTRATIVE REACTIVATION SCENARIO FOR AT-RISK BIG SPENDERS
-- The RFM "At-Risk Big Spenders" segment consists of one-order customers
-- with top-quartile monetary value. The scenario applies hypothetical
-- 1%, 3% and 5% 180-day reactivation uplifts to the MATURE subset of this
-- segment. The revenue proxy is average 180-day repeat revenue per returner
-- across all mature customers, not an observed segment-specific outcome.
-- This is gross revenue scenario sizing only: it excludes margin, discounts,
-- contactability, campaign costs and causal treatment effects.

WITH mature_customers AS (
    SELECT
        fo.customer_unique_id,
        fo.first_category,
        f.first_order_ts
    FROM stg.first_order_outcomes fo
    JOIN stg.customer_first_order f USING (customer_unique_id)
),
customer_repeat_revenue AS (
    SELECT
        m.customer_unique_id,
        COALESCE(SUM(r.order_value), 0) AS repeat_revenue_180d
    FROM mature_customers m
    LEFT JOIN stg.orders r
        ON r.customer_unique_id = m.customer_unique_id
       AND r.purchase_ts > m.first_order_ts
       AND r.purchase_ts <= m.first_order_ts + INTERVAL '180 days'
    GROUP BY m.customer_unique_id
),
at_risk AS (
    SELECT COUNT(*) AS mature_at_risk_customers
    FROM mature_customers m
    JOIN stg.customer_rfm r USING (customer_unique_id)
    WHERE r.segment = 'At-Risk Big Spenders'
),
benchmark AS (
    SELECT
        AVG(repeat_revenue_180d) FILTER (
            WHERE repeat_revenue_180d > 0
        ) AS avg_repeat_revenue_per_returner
    FROM customer_repeat_revenue
)
SELECT
    a.mature_at_risk_customers,
    s.uplift_pct,
    CEIL(a.mature_at_risk_customers * s.uplift_pct / 100.0)
        AS illustrative_incremental_returners,
    ROUND(b.avg_repeat_revenue_per_returner, 2)
        AS benchmark_avg_repeat_revenue_per_returner,
    ROUND(
        CEIL(a.mature_at_risk_customers * s.uplift_pct / 100.0)
        * b.avg_repeat_revenue_per_returner,
        2
    ) AS illustrative_gross_repeat_revenue_brl
FROM at_risk a
CROSS JOIN benchmark b
CROSS JOIN (VALUES (1.0), (3.0), (5.0)) AS s(uplift_pct)
ORDER BY s.uplift_pct;
