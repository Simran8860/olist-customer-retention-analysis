-- =====================================================================
-- 03_cohort_retention.sql
-- Customer cohort retention, repeat-purchase rate, and time to second order.
--
-- Run after:
--   00_setup_schema.sql
--   01_data_quality_checks.sql
--   02_build_clean_layer.sql
--
-- Cohort definition:
--   Month of each customer's first eligible order, using customer_unique_id.
--
-- Retention definition:
--   Share of the original cohort with at least one eligible order in
--   calendar month N after acquisition. Month 0 is the acquisition month.
--   This is NOT cumulative retention.
--
-- Cohort window (2017-01 to 2018-06):
--   * 2016 cohorts are excluded: the marketplace had only a handful of orders.
--   * Jul/Aug 2018 cohorts are excluded: with a last complete activity month
--     of Aug 2018 they have at most one follow-up month.
--   Change the two dates in the `params` CTE below to use another window.
--
-- Censoring:
--   The last purchase month in the dataset may be incomplete. To avoid
--   treating a partial month as a fully observed retention period, this
--   script uses the calendar month before the month containing
--   MAX(purchase_ts) as the last complete activity month.
-- =====================================================================


-- 3A. BUILD THE LONG-FORM COHORT RETENTION RESULT
-- One row per cohort month x fully observed month number (0 to 12).
-- Zero-return months are retained as 0%; immature periods are omitted.

DROP MATERIALIZED VIEW IF EXISTS stg.cohort_retention;

CREATE MATERIALIZED VIEW stg.cohort_retention AS

WITH params AS (
    SELECT
        DATE '2017-01-01' AS first_cohort_month,
        DATE '2018-06-01' AS last_cohort_month
),

data_end AS (
    SELECT
        (
            DATE_TRUNC('month', MAX(purchase_ts))
            - INTERVAL '1 month'
        )::date AS last_complete_activity_month
    FROM stg.orders
),

cohort_members AS (
    SELECT
        f.customer_unique_id,
        f.cohort_month
    FROM stg.customer_first_order f
    CROSS JOIN params p
    WHERE f.cohort_month BETWEEN p.first_cohort_month AND p.last_cohort_month
),

cohort_sizes AS (
    SELECT
        cohort_month,
        COUNT(DISTINCT customer_unique_id) AS cohort_customers
    FROM cohort_members
    GROUP BY cohort_month
),

activity AS (
    SELECT DISTINCT
        customer_unique_id,
        purchase_month AS activity_month
    FROM stg.orders
),

periods AS (
    SELECT GENERATE_SERIES(0, 12)::int AS month_number
),

period_grid AS (
    SELECT
        cs.cohort_month,
        cs.cohort_customers,
        p.month_number,
        d.last_complete_activity_month
    FROM cohort_sizes cs
    CROSS JOIN periods p
    CROSS JOIN data_end d
    WHERE
        (
            cs.cohort_month
            + (p.month_number * INTERVAL '1 month')
        )::date <= d.last_complete_activity_month
)

SELECT
    pg.cohort_month,
    pg.cohort_customers,
    pg.month_number,
    pg.last_complete_activity_month,

    COUNT(DISTINCT a.customer_unique_id) AS active_customers,

    ROUND(
        100.0 * COUNT(DISTINCT a.customer_unique_id)
        / NULLIF(pg.cohort_customers, 0),
        2
    ) AS retention_pct

FROM period_grid pg

JOIN cohort_members cm
    ON cm.cohort_month = pg.cohort_month

LEFT JOIN activity a
    ON a.customer_unique_id = cm.customer_unique_id
   AND a.activity_month = (
        pg.cohort_month
        + (pg.month_number * INTERVAL '1 month')
   )::date

GROUP BY
    pg.cohort_month,
    pg.cohort_customers,
    pg.month_number,
    pg.last_complete_activity_month;


ANALYZE stg.cohort_retention;


-- 3A RESULT: LONG FORMAT
-- Export this first result grid as CSV for the README heatmap and chart.

SELECT
    cohort_month,
    cohort_customers,
    month_number,
    active_customers,
    retention_pct,
    last_complete_activity_month
FROM stg.cohort_retention
ORDER BY cohort_month, month_number;


-- 3B. PIVOTED RETENTION TABLE
-- NULL means the period is not fully observable; 0 means observed but no
-- customer in that cohort returned during that month.

SELECT
    cohort_month,
    MAX(cohort_customers) AS cohort_customers,

    MAX(retention_pct) FILTER (WHERE month_number = 1)  AS m1,
    MAX(retention_pct) FILTER (WHERE month_number = 2)  AS m2,
    MAX(retention_pct) FILTER (WHERE month_number = 3)  AS m3,
    MAX(retention_pct) FILTER (WHERE month_number = 6)  AS m6,
    MAX(retention_pct) FILTER (WHERE month_number = 12) AS m12

FROM stg.cohort_retention

GROUP BY cohort_month
ORDER BY cohort_month;


-- 3B-2. POOLED (WEIGHTED) RETENTION BY MONTH NUMBER
-- Reproduces the "Selected cohort-period results" table in the README.

SELECT
    month_number,
    COUNT(*)                        AS cohorts_observed,
    SUM(cohort_customers)           AS original_cohort_customers,
    SUM(active_customers)           AS active_customers,
    ROUND(100.0 * SUM(active_customers) / SUM(cohort_customers), 2)
                                    AS weighted_retention_pct
FROM stg.cohort_retention
WHERE month_number IN (1, 2, 3, 6, 12)
GROUP BY month_number
ORDER BY month_number;


-- 3C. HEADLINE REPEAT RATE, UNDER TWO DEFINITIONS
--   any_gap    : the customer has at least one later eligible order.
--   at_least_1d: the customer has a later order placed >= 24h after the
--                first one. The cutoff is a sensitivity definition; the
--                data cannot tell whether shorter gaps are split carts or
--                distinct purchase occasions.
-- Report both; the gap shows how sensitive the headline is to this cutoff.

WITH later AS (
    SELECT
        f.customer_unique_id,
        COUNT(*) AS later_orders,
        COUNT(*) FILTER (
            WHERE o.purchase_ts >= f.first_order_ts + INTERVAL '1 day'
        ) AS later_orders_1d_plus
    FROM stg.customer_first_order f
    JOIN stg.orders o
      ON o.customer_unique_id = f.customer_unique_id
     AND (o.purchase_ts, o.order_id) > (f.first_order_ts, f.first_order_id)
    GROUP BY f.customer_unique_id
)
SELECT
    (SELECT COUNT(*) FROM stg.customer_first_order) AS customers,

    COUNT(*) AS repeat_customers_any_gap,
    ROUND(100.0 * COUNT(*)
          / (SELECT COUNT(*) FROM stg.customer_first_order), 2)
        AS repeat_rate_any_gap_pct,

    COUNT(*) FILTER (WHERE later_orders_1d_plus >= 1)
        AS repeat_customers_1d_plus,
    ROUND(100.0 * COUNT(*) FILTER (WHERE later_orders_1d_plus >= 1)
          / (SELECT COUNT(*) FROM stg.customer_first_order), 2)
        AS repeat_rate_1d_plus_pct
FROM later;


-- 3D. TIME TO SECOND PURCHASE
-- Helper view: gap between each repeat customer's first and second order.

CREATE OR REPLACE VIEW stg.first_to_second_gap AS
WITH ordered AS (
    SELECT
        customer_unique_id,
        purchase_ts,
        ROW_NUMBER() OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts, order_id
        ) AS order_number,
        LEAD(purchase_ts) OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts, order_id
        ) AS next_ts
    FROM stg.orders
)
SELECT
    customer_unique_id,
    EXTRACT(EPOCH FROM (next_ts - purchase_ts)) / 86400.0 AS days_to_second_order
FROM ordered
WHERE order_number = 1
  AND next_ts IS NOT NULL;


-- 3D-1. Average and median
SELECT
    COUNT(*) AS repeat_customers,
    ROUND(AVG(days_to_second_order)::numeric, 1) AS avg_days_to_second_order,
    ROUND(
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_to_second_order)::numeric,
        1
    ) AS median_days_to_second_order
FROM stg.first_to_second_gap;


-- 3D-2. Distribution of the gap
SELECT
    CASE
        WHEN days_to_second_order < 1   THEN '0: under 24 hours'
        WHEN days_to_second_order < 8   THEN '1: 1-7 days'
        WHEN days_to_second_order < 31  THEN '2: 8-30 days'
        WHEN days_to_second_order < 91  THEN '3: 31-90 days'
        WHEN days_to_second_order < 181 THEN '4: 91-180 days'
        ELSE                                 '5: > 180 days'
    END AS gap_bucket,
    COUNT(*) AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_repeaters
FROM stg.first_to_second_gap
GROUP BY 1
ORDER BY 1;


-- 3D-3. SECOND-ORDER GAP IN THE MATURE 180-DAY COHORT
-- Restrict eligibility to customers with a full 180-day follow-up window.
-- The counts below include all mature customers, including those with no
-- second order in the window. Average/median gap statistics are conditional
-- on customers whose second order occurred within 180 days; they are NOT
-- all-customer event-time estimates or a survival-analysis result.
-- The 24h+ columns refer to the SECOND order's gap only. They differ from
-- returned_180d_ge1d, which counts any later order >= 24h after the first.

WITH data_end AS (
    SELECT MAX(purchase_ts) AS max_ts
    FROM stg.orders
),
mature AS (
    SELECT f.customer_unique_id
    FROM stg.customer_first_order f
    CROSS JOIN data_end d
    WHERE f.first_order_ts <= d.max_ts - INTERVAL '180 days'
),
mature_gaps AS (
    SELECT
        m.customer_unique_id,
        g.days_to_second_order
    FROM mature m
    LEFT JOIN stg.first_to_second_gap g
        ON g.customer_unique_id = m.customer_unique_id
       AND g.days_to_second_order <= 180
)
SELECT
    COUNT(*) AS mature_customers,
    COUNT(days_to_second_order) AS customers_with_second_order_within_180d,
    COUNT(*) FILTER (
        WHERE days_to_second_order IS NULL
    ) AS customers_without_second_order_within_180d,

    ROUND(AVG(days_to_second_order)::numeric, 1)
        AS avg_days_among_second_orderers,
    ROUND(
        PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_to_second_order)::numeric,
        1
    ) AS median_days_among_second_orderers,

    COUNT(*) FILTER (
        WHERE days_to_second_order >= 1
    ) AS customers_second_order_24h_plus_within_180d,
    ROUND(
        (
            AVG(days_to_second_order) FILTER (
                WHERE days_to_second_order >= 1
            )
        )::numeric,
        1
    ) AS avg_days_24h_plus_second_orderers,
    ROUND(
        (
            PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_to_second_order)
                FILTER (WHERE days_to_second_order >= 1)
        )::numeric,
        1
    ) AS median_days_24h_plus_second_orderers
FROM mature_gaps;


-- 3E. OBSERVATION-WINDOW CHECK
-- Keep this result with your project notes so the censoring cutoff is clear.

SELECT
    MAX(purchase_ts) AS latest_purchase_timestamp,
    (
        DATE_TRUNC('month', MAX(purchase_ts))
        - INTERVAL '1 month'
    )::date AS last_complete_activity_month
FROM stg.orders;