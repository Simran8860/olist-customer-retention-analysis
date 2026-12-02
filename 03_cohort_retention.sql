-- =====================================================================
-- 03_cohort_retention.sql
-- Q: Of customers acquired in month X, what % ordered again in month X+n?
-- Scope: cohorts 2017-01 .. 2018-06. Earlier months are tiny; the last
-- months of the dataset are incomplete (right-censored).
-- =====================================================================


-- 3a. CLASSIC COHORT RETENTION MATRIX
-- Long format, ready for Power BI

WITH cohort AS (
    SELECT customer_unique_id, cohort_month
    FROM stg.customer_first_order
    WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-06-01'
),

activity AS (
    SELECT DISTINCT
        customer_unique_id,
        purchase_month AS activity_month
    FROM stg.orders
),

cohort_activity AS (
    SELECT
        c.cohort_month,
        c.customer_unique_id,
        (EXTRACT(YEAR FROM a.activity_month)
         - EXTRACT(YEAR FROM c.cohort_month)) * 12
         +
        (EXTRACT(MONTH FROM a.activity_month)
         - EXTRACT(MONTH FROM c.cohort_month)) AS month_number
    FROM cohort c
    JOIN activity a USING (customer_unique_id)
),

cohort_size AS (
    SELECT
        cohort_month,
        COUNT(*) AS cohort_customers
    FROM cohort
    GROUP BY cohort_month
)

SELECT
    ca.cohort_month,
    cs.cohort_customers,
    ca.month_number::int,
    COUNT(DISTINCT ca.customer_unique_id) AS active_customers,
    ROUND(
        100.0 * COUNT(DISTINCT ca.customer_unique_id)
        / cs.cohort_customers,
        2
    ) AS retention_pct
FROM cohort_activity ca
JOIN cohort_size cs USING (cohort_month)
WHERE ca.month_number BETWEEN 0 AND 12
GROUP BY
    ca.cohort_month,
    cs.cohort_customers,
    ca.month_number
ORDER BY
    ca.cohort_month,
    ca.month_number;

-- =====================================================================
-- 3b. PIVOTED RETENTION TABLE
-- Months 1, 2, 3 and 6
-- =====================================================================

WITH cohort AS (
    SELECT customer_unique_id, cohort_month
    FROM stg.customer_first_order
    WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-06-01'
),

activity AS (
    SELECT DISTINCT
        customer_unique_id,
        purchase_month AS activity_month
    FROM stg.orders
),

ca AS (
    SELECT
        c.cohort_month,
        c.customer_unique_id,
        (
            (EXTRACT(YEAR FROM a.activity_month)
             - EXTRACT(YEAR FROM c.cohort_month)) * 12
            +
            (EXTRACT(MONTH FROM a.activity_month)
             - EXTRACT(MONTH FROM c.cohort_month))
        )::int AS m
    FROM cohort c
    JOIN activity a USING (customer_unique_id)
),

agg AS (
    SELECT
        cohort_month,
        COUNT(DISTINCT customer_unique_id)
            FILTER (WHERE m = 0) AS size,

        COUNT(DISTINCT customer_unique_id)
            FILTER (WHERE m = 1) AS c1,

        COUNT(DISTINCT customer_unique_id)
            FILTER (WHERE m = 2) AS c2,

        COUNT(DISTINCT customer_unique_id)
            FILTER (WHERE m = 3) AS c3,

        COUNT(DISTINCT customer_unique_id)
            FILTER (WHERE m = 6) AS c6

    FROM ca
    GROUP BY cohort_month
)

SELECT
    cohort_month,
    size,

    CASE
        WHEN cohort_month + INTERVAL '1 month'
             <= DATE '2018-08-01'
        THEN ROUND(100.0 * c1 / size, 2)
    END AS m1,

    CASE
        WHEN cohort_month + INTERVAL '2 months'
             <= DATE '2018-08-01'
        THEN ROUND(100.0 * c2 / size, 2)
    END AS m2,

    CASE
        WHEN cohort_month + INTERVAL '3 months'
             <= DATE '2018-08-01'
        THEN ROUND(100.0 * c3 / size, 2)
    END AS m3,

    CASE
        WHEN cohort_month + INTERVAL '6 months'
             <= DATE '2018-08-01'
        THEN ROUND(100.0 * c6 / size, 2)
    END AS m6

FROM agg
ORDER BY cohort_month;

-- =====================================================================
-- 3c. HEADLINE NUMBERS
-- How many customers ever come back?
-- =====================================================================

SELECT
    COUNT(*) AS customers,

    COUNT(*) FILTER (
        WHERE orders >= 2
    ) AS repeat_customers,

    ROUND(
        100.0 * COUNT(*) FILTER (WHERE orders >= 2)
        / COUNT(*),
        2
    ) AS repeat_rate_pct

FROM (
    SELECT
        customer_unique_id,
        COUNT(*) AS orders
    FROM stg.orders
    GROUP BY customer_unique_id
) t;

-- =====================================================================
-- 3d. TIME TO SECOND PURCHASE
-- Using the LEAD window function
-- =====================================================================

WITH ordered AS (
    SELECT
        customer_unique_id,
        purchase_ts,

        LEAD(purchase_ts) OVER (
            PARTITION BY customer_unique_id
            ORDER BY purchase_ts
        ) AS next_ts

    FROM stg.orders
)

SELECT
    ROUND(
        AVG(
            EXTRACT(EPOCH FROM (next_ts - purchase_ts)) / 86400
        )::numeric,
        1
    ) AS avg_days_to_next_order,

    PERCENTILE_CONT(0.5)
        WITHIN GROUP (
            ORDER BY EXTRACT(EPOCH FROM (next_ts - purchase_ts)) / 86400
        ) AS median_days

FROM ordered
WHERE next_ts IS NOT NULL;
