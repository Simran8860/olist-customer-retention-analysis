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
--
-- Censoring:
--   The last purchase month in the dataset may be incomplete. To avoid
--   treating a partial month as a fully observed retention period, this
--   script conservatively uses the calendar month before the month
--   containing MAX(purchase_ts) as the last complete activity month.
-- =====================================================================


-- 3A. BUILD THE LONG-FORM COHORT RETENTION RESULT
-- One row per cohort month x fully observed month number (0 to 12).
-- Zero-return months are retained as 0%; immature periods are omitted.

DROP MATERIALIZED VIEW IF EXISTS stg.cohort_retention;

CREATE MATERIALIZED VIEW stg.cohort_retention AS

WITH data_end AS (
    SELECT
        (
            DATE_TRUNC('month', MAX(purchase_ts))
            - INTERVAL '1 month'
        )::date AS last_complete_activity_month
    FROM stg.orders
),

cohort_members AS (
    SELECT
        customer_unique_id,
        cohort_month
    FROM stg.customer_first_order
    WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-06-01'
    -- Reporting window: excludes early launch cohorts and the final two
    -- months, which have very limited fully observed post-acquisition history.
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

    MAX(retention_pct) FILTER (WHERE month_number = 1) AS m1,
    MAX(retention_pct) FILTER (WHERE month_number = 2) AS m2,
    MAX(retention_pct) FILTER (WHERE month_number = 3) AS m3,
    MAX(retention_pct) FILTER (WHERE month_number = 6) AS m6,
    MAX(retention_pct) FILTER (WHERE month_number = 12) AS m12

FROM stg.cohort_retention

GROUP BY cohort_month
ORDER BY cohort_month;


-- 3C. HEADLINE NUMBERS
-- How many customers ever come back for another eligible order?

SELECT
    COUNT(*) AS customers,

    COUNT(*) FILTER (
        WHERE order_count >= 2
    ) AS repeat_customers,

    ROUND(
        100.0 * COUNT(*) FILTER (WHERE order_count >= 2)
        / NULLIF(COUNT(*), 0),
        2
    ) AS repeat_rate_pct

FROM (
    SELECT
        customer_unique_id,
        COUNT(*) AS order_count
    FROM stg.orders
    GROUP BY customer_unique_id
) t;


-- 3D. REPEAT-ORDER GAP SENSITIVITY
-- A second order within 24 hours may be a split/duplicate purchase rather
-- than meaningful re-engagement. Report both definitions. This is a
-- sensitivity cutoff, not a claim that every order within 24 hours is invalid.

WITH ranked_orders AS (
    SELECT
        customer_unique_id,
        order_id,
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
first_second AS (
    SELECT
        customer_unique_id,
        purchase_ts AS first_purchase_ts,
        second_purchase_ts
    FROM ranked_orders
    WHERE rn = 1
      AND second_purchase_ts IS NOT NULL
)
SELECT
    (SELECT COUNT(DISTINCT customer_unique_id) FROM stg.orders) AS customers,
    COUNT(*) AS repeat_customers,
    ROUND(100.0 * COUNT(*) / NULLIF(
        (SELECT COUNT(DISTINCT customer_unique_id) FROM stg.orders), 0
    ), 2) AS raw_repeat_rate_pct,
    COUNT(*) FILTER (
        WHERE second_purchase_ts - first_purchase_ts < INTERVAL '24 hours'
    ) AS second_order_within_24h,
    COUNT(*) FILTER (
        WHERE second_purchase_ts::date = first_purchase_ts::date
    ) AS second_order_same_calendar_day,
    COUNT(*) FILTER (
        WHERE second_purchase_ts - first_purchase_ts >= INTERVAL '24 hours'
    ) AS repeat_customers_after_24h,
    ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE second_purchase_ts - first_purchase_ts >= INTERVAL '24 hours'
        ) / NULLIF(
            (SELECT COUNT(DISTINCT customer_unique_id) FROM stg.orders), 0
        ),
        2
    ) AS repeat_rate_after_24h_pct
FROM first_second;


-- 3E. TIME TO SECOND PURCHASE
-- Average and median elapsed time from first to second eligible order.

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
),

first_to_second AS (
    SELECT
        customer_unique_id,
        EXTRACT(EPOCH FROM (next_ts - purchase_ts)) / 86400
            AS days_to_second_order
    FROM ordered
    WHERE order_number = 1
      AND next_ts IS NOT NULL
)

SELECT
    ROUND(AVG(days_to_second_order)::numeric, 1)
        AS avg_days_to_second_order,

    ROUND(
        PERCENTILE_CONT(0.5)
        WITHIN GROUP (ORDER BY days_to_second_order)::numeric,
        1
    ) AS median_days_to_second_order

FROM first_to_second;


-- 3F. OBSERVATION-WINDOW CHECK
-- Keep this result with your project notes so the censoring cutoff is clear.

SELECT
    MAX(purchase_ts) AS latest_purchase_timestamp,
    (
        DATE_TRUNC('month', MAX(purchase_ts))
        - INTERVAL '1 month'
    )::date AS last_complete_activity_month
FROM stg.orders;
