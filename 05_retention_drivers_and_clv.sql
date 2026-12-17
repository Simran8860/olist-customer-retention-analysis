-- =====================================================================
-- 05_retention_drivers_and_clv.sql
--
-- Q: What about a customer's FIRST order is associated with whether they
--    return? (Associations only - nothing here is causal.)
--
-- NOTE:
-- Olist's core dataset has no acquisition-channel field, so we analyse
-- first-order attributes instead: category, delivery experience, review
-- score, payment type, state, and order value.
--
-- METHOD
--   * "Returned within 180 days" is measured only for customers whose first
--     order is >= 180 days before the end of the data (no right-censoring).
--   * Two return definitions are carried side by side:
--       returned_180d       : any later eligible order within 180 days.
--       returned_180d_ge1d  : a later order placed >= 24h after the first
--                             one, within 180 days (a sensitivity definition).
--     A short gap may be a distinct purchase occasion or a split-cart-like
--     event; timestamps alone cannot establish customer intent.
--     All headline comparisons use returned_180d; Step 2 and Step 10 show
--     how sensitive the results are to the stricter definition.
--   * Uncertainty is reported with Wilson 95% intervals (stg.wilson_low/high),
--     which behave well for small samples and rates near 0.
-- =====================================================================


-- ---------------------------------------------------------------------
-- STEP 0: HELPER FUNCTIONS - WILSON SCORE INTERVAL FOR A PROPORTION
--   k = successes, n = trials, z = 1.96 for a 95% interval.
--   Returns a proportion (0-1); multiply by 100 for percent.
-- ---------------------------------------------------------------------

CREATE OR REPLACE FUNCTION stg.wilson_low(k numeric, n numeric, z numeric DEFAULT 1.96)
RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN n = 0 THEN NULL ELSE
        ( (k / n) + z * z / (2 * n)
          - z * SQRT( ((k / n) * (1 - k / n) + z * z / (4 * n)) / n ) )
        / (1 + z * z / n)
    END
$$;

CREATE OR REPLACE FUNCTION stg.wilson_high(k numeric, n numeric, z numeric DEFAULT 1.96)
RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN n = 0 THEN NULL ELSE
        ( (k / n) + z * z / (2 * n)
          + z * SQRT( ((k / n) * (1 - k / n) + z * z / (4 * n)) / n ) )
        / (1 + z * z / n)
    END
$$;


-- ---------------------------------------------------------------------
-- STEP 1: BUILD FIRST-ORDER OUTCOMES MATERIALIZED VIEW
-- ---------------------------------------------------------------------

DROP MATERIALIZED VIEW IF EXISTS stg.first_order_outcomes;

CREATE MATERIALIZED VIEW stg.first_order_outcomes AS

WITH data_end AS (
    SELECT MAX(purchase_ts) AS max_ts
    FROM stg.orders
),

later_orders AS (
    SELECT
        f.customer_unique_id,

        -- earliest later order (any gap)
        MIN(o.purchase_ts) AS second_ts,

        -- earliest later order placed at least 24h after the first
        MIN(o.purchase_ts) FILTER (
            WHERE o.purchase_ts >= f.first_order_ts + INTERVAL '1 day'
        ) AS second_ts_1d_plus,

        -- Repeat order value after the first purchase timestamp, within 180 days.
        -- The stricter variant excludes orders placed less than 24 hours later.
        -- The tuple join ensures each row is later than the first order,
        -- including a later order_id with the same purchase timestamp.
        -- Keep revenue aligned with the any-gap return definition.
        SUM(o.order_value) FILTER (
            WHERE o.purchase_ts <= f.first_order_ts + INTERVAL '180 days'
        ) AS repeat_revenue_180d_any_gap,

        SUM(o.order_value) FILTER (
            WHERE o.purchase_ts >= f.first_order_ts + INTERVAL '1 day'
              AND o.purchase_ts <= f.first_order_ts + INTERVAL '180 days'
        ) AS repeat_revenue_180d_ge1d

    FROM stg.customer_first_order f
    JOIN stg.orders o
      ON o.customer_unique_id = f.customer_unique_id
     AND (o.purchase_ts, o.order_id) > (f.first_order_ts, f.first_order_id)
    GROUP BY f.customer_unique_id, f.first_order_ts
)

SELECT
    f.customer_unique_id,
    f.first_order_id,
    f.cohort_month,
    f.customer_state,
    f.first_order_value,
    f.first_order_late,
    f.first_order_review,

    oc.category AS first_category,

    (
        l.second_ts IS NOT NULL
        AND l.second_ts <= f.first_order_ts + INTERVAL '180 days'
    ) AS returned_180d,

    (
        l.second_ts_1d_plus IS NOT NULL
        AND l.second_ts_1d_plus <= f.first_order_ts + INTERVAL '180 days'
    ) AS returned_180d_ge1d,

    COALESCE(l.repeat_revenue_180d_any_gap, 0) AS repeat_revenue_180d_any_gap,
    COALESCE(l.repeat_revenue_180d_ge1d, 0) AS repeat_revenue_180d_ge1d

FROM stg.customer_first_order f

CROSS JOIN data_end d

JOIN stg.order_category oc
    ON oc.order_id = f.first_order_id

LEFT JOIN later_orders l
    ON l.customer_unique_id = f.customer_unique_id

-- maturity filter: only customers with a full 180-day follow-up window
WHERE f.first_order_ts <= d.max_ts - INTERVAL '180 days';

CREATE UNIQUE INDEX ux_first_order_outcomes_customer
    ON stg.first_order_outcomes (customer_unique_id);

ANALYZE stg.first_order_outcomes;


-- ---------------------------------------------------------------------
-- STEP 2: BASELINE 180-DAY RETURN RATE (BOTH DEFINITIONS)
-- ---------------------------------------------------------------------

SELECT
    COUNT(*) AS customers,

    SUM(returned_180d::int) AS returners_any_gap,
    ROUND(100.0 * AVG(returned_180d::int), 2) AS return_rate_any_gap_pct,
    ROUND(100 * stg.wilson_low (SUM(returned_180d::int), COUNT(*)), 2) AS ci_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d::int), COUNT(*)), 2) AS ci_high_pct,

    SUM(returned_180d_ge1d::int) AS returners_1d_plus,
    ROUND(100.0 * AVG(returned_180d_ge1d::int), 2) AS return_rate_1d_plus_pct,
    ROUND(100 * stg.wilson_low (SUM(returned_180d_ge1d::int), COUNT(*)), 2) AS ci_1d_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d_ge1d::int), COUNT(*)), 2) AS ci_1d_high_pct

FROM stg.first_order_outcomes;


-- ---------------------------------------------------------------------
-- STEP 3: DOES A LATE FIRST DELIVERY HURT REPEAT PURCHASE?
-- ---------------------------------------------------------------------

-- 3A. Rate per group with Wilson 95% intervals
SELECT
    first_order_late,
    COUNT(*) AS customers,
    SUM(returned_180d::int) AS returners,
    ROUND(100.0 * AVG(returned_180d::int), 2) AS return_rate_pct,
    ROUND(100 * stg.wilson_low (SUM(returned_180d::int), COUNT(*)), 2) AS ci_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d::int), COUNT(*)), 2) AS ci_high_pct
FROM stg.first_order_outcomes
WHERE first_order_late IS NOT NULL
GROUP BY first_order_late
ORDER BY first_order_late;

-- 3B. Difference (not late minus late) with an approximate 95% interval.
-- If the interval contains 0, the data do not establish a difference.
WITH g AS (
    SELECT
        first_order_late,
        COUNT(*)                   AS n,
        AVG(returned_180d::int)    AS p
    FROM stg.first_order_outcomes
    WHERE first_order_late IS NOT NULL
    GROUP BY first_order_late
)
SELECT
    ROUND(100 * (a.p - b.p), 2) AS diff_pp_not_late_minus_late,
    ROUND(100 * ((a.p - b.p)
          - 1.96 * SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n)), 2) AS ci_low_pp,
    ROUND(100 * ((a.p - b.p)
          + 1.96 * SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n)), 2) AS ci_high_pp,
    ROUND((a.p - b.p)
          / SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n), 2) AS z_score
FROM g a
JOIN g b
  ON a.first_order_late = FALSE
 AND b.first_order_late = TRUE;


-- ---------------------------------------------------------------------
-- STEP 4: FIRST-ORDER REVIEW SCORE VS RETURN RATE
-- ---------------------------------------------------------------------

SELECT
    first_order_review,
    COUNT(*) AS customers,
    SUM(returned_180d::int) AS returners,
    ROUND(100.0 * AVG(returned_180d::int), 2) AS return_rate_pct,
    ROUND(100 * stg.wilson_low (SUM(returned_180d::int), COUNT(*)), 2) AS ci_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d::int), COUNT(*)), 2) AS ci_high_pct
FROM stg.first_order_outcomes
WHERE first_order_review IS NOT NULL
GROUP BY first_order_review
ORDER BY first_order_review;


-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- STEP 5: FIRST-ORDER CATEGORY VS RETURN RATE
-- Wilson intervals are shown for each category. Inferential comparisons
-- are category-versus-ALL-OTHER-CATEGORIES (not category versus an overall
-- baseline that contains the category itself).
-- The conservative z >= 3.10 screen approximates a two-sided Bonferroni
-- threshold for up to 24 category comparisons; it is not an exact p-value.
-- ---------------------------------------------------------------------

WITH total AS (
    SELECT
        COUNT(*) AS total_n,
        SUM(returned_180d::int) AS total_k
    FROM stg.first_order_outcomes
),
cat AS (
    SELECT
        first_category,
        COUNT(*) AS n,
        SUM(returned_180d::int) AS k
    FROM stg.first_order_outcomes
    GROUP BY first_category
    HAVING COUNT(*) >= 300
),
comparison AS (
    SELECT
        c.first_category,
        c.n,
        c.k,
        t.total_n - c.n AS rest_n,
        t.total_k - c.k AS rest_k,
        COUNT(*) OVER () AS comparison_count,
        c.k::numeric / NULLIF(c.n, 0) AS p_cat,
        (t.total_k - c.k)::numeric / NULLIF(t.total_n - c.n, 0) AS p_rest,
        t.total_k::numeric / NULLIF(t.total_n, 0) AS p_overall
    FROM cat c
    CROSS JOIN total t
),
intervals AS (
    SELECT
        *,
        stg.wilson_low(k, n) AS cat_low,
        stg.wilson_high(k, n) AS cat_high,
        stg.wilson_low(rest_k, rest_n) AS rest_low,
        stg.wilson_high(rest_k, rest_n) AS rest_high,
        p_cat - p_rest AS diff,
        (p_cat - p_rest)
          / NULLIF(
              SQRT(p_overall * (1 - p_overall) * (1.0 / n + 1.0 / rest_n)),
              0
            ) AS z_score
    FROM comparison
)
SELECT
    first_category,
    n AS customers,
    k AS returners,
    ROUND(100.0 * p_cat, 2) AS return_rate_pct,
    ROUND(100 * cat_low, 2) AS wilson_95_low_pct,
    ROUND(100 * cat_high, 2) AS wilson_95_high_pct,
    ROUND(100.0 * (p_cat - p_overall), 2) AS pts_vs_overall_baseline,
    ROUND(100.0 * diff, 2) AS diff_vs_rest_pp,
    ROUND(
        100.0 * (
            diff - SQRT(POWER(p_cat - cat_low, 2) + POWER(rest_high - p_rest, 2))
        ), 2
    ) AS diff_vs_rest_ci_low_pp,
    ROUND(
        100.0 * (
            diff + SQRT(POWER(cat_high - p_cat, 2) + POWER(p_rest - rest_low, 2))
        ), 2
    ) AS diff_vs_rest_ci_high_pp,
    ROUND(z_score, 3) AS z_score_vs_rest,
    CASE
        WHEN diff - SQRT(POWER(p_cat - cat_low, 2) + POWER(rest_high - p_rest, 2)) > 0
            THEN 'higher than rest (95% Newcombe-Wilson CI)'
        WHEN diff + SQRT(POWER(cat_high - p_cat, 2) + POWER(p_rest - rest_low, 2)) < 0
            THEN 'lower than rest (95% Newcombe-Wilson CI)'
        ELSE 'not distinguishable from rest'
    END AS vs_rest_95,
    CASE
        WHEN comparison_count <= 24 AND z_score >= 3.10
            THEN 'higher (conservative family-wise screen)'
        WHEN comparison_count <= 24 AND z_score <= -3.10
            THEN 'lower (conservative family-wise screen)'
        WHEN comparison_count > 24
            THEN 'not evaluated: more than 24 comparisons'
        ELSE 'not flagged by conservative screen'
    END AS vs_rest_strict_screen
FROM intervals
ORDER BY return_rate_pct DESC;


-- STEP 6: STATE VS RETURN RATE (minimum 500 customers)
-- Same method as Step 5: compare each qualifying state with all other states.
-- The z >= 3.10 screen is a conservative approximate family-wise screen for
-- up to 24 comparisons, not an exact adjusted p-value.

WITH total AS (
    SELECT
        COUNT(*) AS total_n,
        SUM(returned_180d::int) AS total_k
    FROM stg.first_order_outcomes
),
state_groups AS (
    SELECT
        customer_state,
        COUNT(*) AS n,
        SUM(returned_180d::int) AS k
    FROM stg.first_order_outcomes
    GROUP BY customer_state
    HAVING COUNT(*) >= 500
),
comparison AS (
    SELECT
        s.customer_state,
        s.n,
        s.k,
        t.total_n - s.n AS rest_n,
        t.total_k - s.k AS rest_k,
        COUNT(*) OVER () AS comparison_count,
        s.k::numeric / NULLIF(s.n, 0) AS p_state,
        (t.total_k - s.k)::numeric / NULLIF(t.total_n - s.n, 0) AS p_rest,
        t.total_k::numeric / NULLIF(t.total_n, 0) AS p_overall
    FROM state_groups s
    CROSS JOIN total t
),
intervals AS (
    SELECT
        *,
        stg.wilson_low(k, n) AS state_low,
        stg.wilson_high(k, n) AS state_high,
        stg.wilson_low(rest_k, rest_n) AS rest_low,
        stg.wilson_high(rest_k, rest_n) AS rest_high,
        p_state - p_rest AS diff,
        (p_state - p_rest)
          / NULLIF(
              SQRT(p_overall * (1 - p_overall) * (1.0 / n + 1.0 / rest_n)),
              0
            ) AS z_score
    FROM comparison
)
SELECT
    customer_state,
    n AS customers,
    k AS returners,
    ROUND(100.0 * p_state, 2) AS return_rate_pct,
    ROUND(100 * state_low, 2) AS wilson_95_low_pct,
    ROUND(100 * state_high, 2) AS wilson_95_high_pct,
    ROUND(100.0 * diff, 2) AS diff_vs_rest_pp,
    ROUND(
        100.0 * (
            diff - SQRT(POWER(p_state - state_low, 2) + POWER(rest_high - p_rest, 2))
        ), 2
    ) AS diff_vs_rest_ci_low_pp,
    ROUND(
        100.0 * (
            diff + SQRT(POWER(state_high - p_state, 2) + POWER(p_rest - rest_low, 2))
        ), 2
    ) AS diff_vs_rest_ci_high_pp,
    ROUND(z_score, 3) AS z_score_vs_rest,
    CASE
        WHEN diff - SQRT(POWER(p_state - state_low, 2) + POWER(rest_high - p_rest, 2)) > 0
            THEN 'higher than rest (95% Newcombe-Wilson CI)'
        WHEN diff + SQRT(POWER(state_high - p_state, 2) + POWER(p_rest - rest_low, 2)) < 0
            THEN 'lower than rest (95% Newcombe-Wilson CI)'
        ELSE 'not distinguishable from rest'
    END AS vs_rest_95,
    CASE
        WHEN comparison_count <= 24 AND z_score >= 3.10
            THEN 'higher (conservative family-wise screen)'
        WHEN comparison_count <= 24 AND z_score <= -3.10
            THEN 'lower (conservative family-wise screen)'
        WHEN comparison_count > 24
            THEN 'not evaluated: more than 24 comparisons'
        ELSE 'not flagged by conservative screen'
    END AS vs_rest_strict_screen
FROM intervals
ORDER BY return_rate_pct DESC;


-- ---------------------------------------------------------------------
-- STEP 7: FIRST-ORDER VALUE QUARTILE VS RETURN RATE
-- NTILE has a unique tie-breaker so quartile membership is reproducible.
-- ---------------------------------------------------------------------

-- 7A. Return rate by quartile
WITH q AS (
    SELECT
        first_order_value,
        returned_180d,
        NTILE(4) OVER (ORDER BY first_order_value, customer_unique_id) AS quartile
    FROM stg.first_order_outcomes
)
SELECT
    quartile,
    ROUND(MIN(first_order_value), 2) AS min_value,
    ROUND(MAX(first_order_value), 2) AS max_value,
    COUNT(*) AS customers,
    SUM(returned_180d::int) AS returners,
    ROUND(100.0 * AVG(returned_180d::int), 2) AS return_rate_pct,
    ROUND(100 * stg.wilson_low (SUM(returned_180d::int), COUNT(*)), 2) AS ci_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d::int), COUNT(*)), 2) AS ci_high_pct
FROM q
GROUP BY quartile
ORDER BY quartile;

-- 7B. Lowest vs highest quartile: is the gap distinguishable from noise?
WITH q AS (
    SELECT
        returned_180d,
        NTILE(4) OVER (ORDER BY first_order_value, customer_unique_id) AS quartile
    FROM stg.first_order_outcomes
),
g AS (
    SELECT quartile, COUNT(*) AS n, AVG(returned_180d::int) AS p
    FROM q
    GROUP BY quartile
)
SELECT
    ROUND(100 * (a.p - b.p), 2) AS diff_pp_q1_minus_q4,
    ROUND(100 * ((a.p - b.p)
          - 1.96 * SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n)), 2) AS ci_low_pp,
    ROUND(100 * ((a.p - b.p)
          + 1.96 * SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n)), 2) AS ci_high_pp,
    ROUND((a.p - b.p)
          / SQRT(a.p * (1 - a.p) / a.n + b.p * (1 - b.p) / b.n), 2) AS z_score
FROM g a
JOIN g b
  ON a.quartile = 1
 AND b.quartile = 4;


-- ---------------------------------------------------------------------
-- STEP 8: PAYMENT TYPE OF FIRST ORDER VS RETURN RATE
-- Main payment method = largest payment on the order
-- (payment_type is the final tie-breaker).
-- Keep every mature customer. Distinguish no payment row from a payment row
-- whose payment_type is NULL, and flag groups below the reporting threshold.
-- ---------------------------------------------------------------------

WITH main_payment AS (
    SELECT order_id, payment_type
    FROM (
        SELECT
            order_id,
            payment_type,
            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY payment_value DESC NULLS LAST, payment_type, payment_sequential
            ) AS rn
        FROM raw.order_payments
    ) x
    WHERE rn = 1
),
labelled_payment AS (
    SELECT
        o.customer_unique_id,
        o.returned_180d,
        CASE
            WHEN p.order_id IS NULL THEN 'no payment record'
            WHEN p.payment_type IS NULL THEN 'NULL payment type'
            ELSE p.payment_type
        END AS payment_type
    FROM stg.first_order_outcomes o
    LEFT JOIN main_payment p
        ON p.order_id = o.first_order_id
)
SELECT
    payment_type,
    COUNT(*) AS customers,
    SUM(returned_180d::int) AS returners,
    ROUND(100.0 * AVG(returned_180d::int), 2) AS return_rate_pct,
    ROUND(100 * stg.wilson_low(SUM(returned_180d::int), COUNT(*)), 2) AS ci_low_pct,
    ROUND(100 * stg.wilson_high(SUM(returned_180d::int), COUNT(*)), 2) AS ci_high_pct,
    CASE
        WHEN COUNT(*) >= 200 THEN 'reported'
        ELSE 'below 200-customer threshold'
    END AS reporting_status
FROM labelled_payment
GROUP BY payment_type
ORDER BY (COUNT(*) >= 200) DESC, return_rate_pct DESC;


-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- STEP 9: CUSTOMER VALUE
-- ---------------------------------------------------------------------

-- 9A. COMMON 180-DAY CUSTOMER VALUE BY FIRST-ORDER CATEGORY.
-- Only customers with a complete 180-day follow-up window are included.
-- Any-gap and >=24h repeat revenue are separate sensitivity measures.
-- A 24-hour gap does not establish customer intent or genuine re-engagement.

SELECT
    first_category,
    COUNT(*) AS customers,
    ROUND(AVG(first_order_value), 2) AS avg_first_order_value,
    ROUND(AVG(repeat_revenue_180d_any_gap), 2) AS avg_repeat_revenue_180d_any_gap,
    ROUND(AVG(repeat_revenue_180d_ge1d), 2) AS avg_repeat_revenue_180d_ge1d,
    ROUND(AVG(first_order_value + repeat_revenue_180d_any_gap), 2) AS avg_value_180d_any_gap,
    ROUND(AVG(first_order_value + repeat_revenue_180d_ge1d), 2) AS avg_value_180d_ge1d,
    ROUND(
        100.0 * SUM(repeat_revenue_180d_ge1d)
        / NULLIF(SUM(first_order_value + repeat_revenue_180d_ge1d), 0),
        1
    ) AS repeat_share_of_value_180d_ge1d_pct
FROM stg.first_order_outcomes
GROUP BY first_category
HAVING COUNT(*) >= 300
ORDER BY avg_value_180d_ge1d DESC;


-- 9B. OBSERVED CUSTOMER REVENUE TO DATE (NOT MATURITY-ADJUSTED).
-- This is descriptive historical revenue, NOT predictive LTV. Later
-- acquisition cohorts have less time to accumulate repeat purchases.

SELECT
    oc.category AS first_category,
    COUNT(*) AS customers,
    ROUND(AVG(t.total_revenue), 2) AS avg_customer_revenue_to_date,
    ROUND(AVG(f.first_order_value), 2) AS avg_first_order_value,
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
) t
    ON t.customer_unique_id = f.customer_unique_id
GROUP BY oc.category
HAVING COUNT(*) >= 300
ORDER BY avg_customer_revenue_to_date DESC;


-- STEP 10: SENSITIVITY - DOES THE "RETURN" DEFINITION CHANGE THE STORY?
-- Compares the two definitions overall and for the delivery comparison.
-- ---------------------------------------------------------------------

SELECT
    'mature 180-day cohort' AS grp,
    COUNT(*) AS customers,
    ROUND(100.0 * AVG(returned_180d::int), 2)      AS rate_any_gap_pct,
    ROUND(100.0 * AVG(returned_180d_ge1d::int), 2) AS rate_1d_plus_pct
FROM stg.first_order_outcomes

UNION ALL

SELECT
    CASE WHEN first_order_late THEN 'first order late' ELSE 'first order not late' END,
    COUNT(*),
    ROUND(100.0 * AVG(returned_180d::int), 2),
    ROUND(100.0 * AVG(returned_180d_ge1d::int), 2)
FROM stg.first_order_outcomes
WHERE first_order_late IS NOT NULL
GROUP BY first_order_late;

-- ---------------------------------------------------------------------
-- STEP 11: ILLUSTRATIVE REACTIVATION SCENARIO - AT-RISK BIG SPENDERS
-- ---------------------------------------------------------------------
-- Scenarios apply hypothetical 1%, 3% and 5% reactivation rates to the
-- mature subset of At-Risk Big Spenders. The revenue proxy is the average
-- 180-day repeat order value among mature customers who returned >=24h
-- after their first order. These are gross order-value scenarios, not
-- forecasts, profit, causal effects or campaign ROI.
--
-- Two benchmarks are reported:
--   * all mature 24h+ returners (main benchmark);
--   * 24h+ returners whose first-order value is in the deterministic Q4
--     quartile from Step 7A (sensitivity benchmark).
-- The second benchmark uses first-order value, not lifetime spend, to avoid
-- defining the benchmark using the repeat revenue being measured.

WITH at_risk AS (
    SELECT COUNT(*) AS mature_at_risk_customers
    FROM stg.first_order_outcomes o
    JOIN stg.customer_rfm r USING (customer_unique_id)
    WHERE r.segment = 'At-Risk Big Spenders'
),
first_value_quartiles AS (
    SELECT
        customer_unique_id,
        NTILE(4) OVER (
            ORDER BY first_order_value, customer_unique_id
        ) AS first_order_value_quartile
    FROM stg.first_order_outcomes
),
benchmark AS (
    SELECT
        AVG(o.repeat_revenue_180d_ge1d) FILTER (
            WHERE o.returned_180d_ge1d
        ) AS avg_repeat_order_value_per_returner,
        AVG(o.repeat_revenue_180d_ge1d) FILTER (
            WHERE o.returned_180d_ge1d
              AND q.first_order_value_quartile = 4
        ) AS avg_repeat_value_top_value_returners
    FROM stg.first_order_outcomes o
    JOIN first_value_quartiles q USING (customer_unique_id)
)
SELECT
    a.mature_at_risk_customers,
    s.uplift_pct AS assumed_reactivation_pct,
    CEIL(a.mature_at_risk_customers * s.uplift_pct / 100.0)
        AS illustrative_incremental_returners,
    ROUND(b.avg_repeat_order_value_per_returner, 2)
        AS benchmark_repeat_order_value_per_returner,
    ROUND(
        CEIL(a.mature_at_risk_customers * s.uplift_pct / 100.0)
        * b.avg_repeat_order_value_per_returner,
        2
    ) AS illustrative_incremental_gross_order_value_brl,
    ROUND(b.avg_repeat_value_top_value_returners, 2)
        AS sensitivity_benchmark_top_value_returners,
    ROUND(
        CEIL(a.mature_at_risk_customers * s.uplift_pct / 100.0)
        * b.avg_repeat_value_top_value_returners,
        2
    ) AS sensitivity_incremental_gross_order_value_brl
FROM at_risk a
CROSS JOIN benchmark b
CROSS JOIN (VALUES (1.0), (3.0), (5.0)) AS s(uplift_pct)
ORDER BY s.uplift_pct;
