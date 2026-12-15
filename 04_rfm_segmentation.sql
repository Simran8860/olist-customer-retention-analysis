-- =====================================================================
-- 04_rfm_segmentation.sql
-- Segment customers by Recency, Frequency, Monetary value.
--
-- DESIGN NOTE:
-- ~97% of customers have exactly 1 order, so NTILE on
-- frequency is meaningless (most ties).
--
-- We bucket frequency with CASE and use NTILE only
-- for recency and monetary.
-- =====================================================================


-- STEP 1: CREATE CUSTOMER RFM VIEW

CREATE OR REPLACE VIEW stg.customer_rfm AS

WITH snapshot AS (

    SELECT
        MAX(purchase_date) + 1 AS snapshot_date
    FROM stg.orders

),

base AS (

    SELECT
        o.customer_unique_id,

        (s.snapshot_date - MAX(o.purchase_date))
            AS recency_days,

        COUNT(*) AS frequency,

        SUM(o.order_value) AS monetary

    FROM stg.orders o

    CROSS JOIN snapshot s

    GROUP BY
        o.customer_unique_id,
        s.snapshot_date

),

scored AS (

    SELECT
        *,

        NTILE(4) OVER (
            ORDER BY recency_days DESC, customer_unique_id
        ) AS r_score,

        CASE
            WHEN frequency >= 3 THEN 3
            WHEN frequency = 2 THEN 2
            ELSE 1
        END AS f_score,

        NTILE(4) OVER (
            ORDER BY monetary, customer_unique_id
        ) AS m_score

    FROM base

)

SELECT
    *,

    CASE

        WHEN f_score >= 2 AND r_score >= 3
            THEN 'Loyal / Active Repeaters'

        WHEN f_score >= 2 AND r_score <= 2
            THEN 'Lapsed Repeaters'

        WHEN f_score = 1 AND r_score = 4 AND m_score >= 3
            THEN 'New High-Value'

        WHEN f_score = 1 AND r_score = 4
            THEN 'New Customers'

        WHEN f_score = 1 AND m_score = 4
            THEN 'At-Risk Big Spenders'

        WHEN f_score = 1 AND r_score <= 2
            THEN 'Lost One-Timers'

        ELSE 'One-Time, Cooling'

    END AS segment

FROM scored;


-- =====================================================================
-- STEP 2: CUSTOMER SEGMENT SUMMARY
-- =====================================================================

SELECT
    segment,

    COUNT(*) AS customers,

    ROUND(
        100.0 * COUNT(*) / SUM(COUNT(*)) OVER (),
        2
    ) AS pct_customers,

    ROUND(
        SUM(monetary),
        0
    ) AS total_revenue,

    ROUND(
        100.0 * SUM(monetary) /
        SUM(SUM(monetary)) OVER (),
        2
    ) AS pct_revenue,

    ROUND(
        AVG(monetary),
        2
    ) AS avg_value,

    ROUND(
        AVG(recency_days),
        0
    ) AS avg_recency_days

FROM stg.customer_rfm

GROUP BY segment

ORDER BY total_revenue DESC;


-- =====================================================================
-- STEP 3: SANITY CHECK
-- Check whether RFM scores behave as expected.
-- =====================================================================

SELECT
    r_score,
    COUNT(*),
    MIN(recency_days),
    MAX(recency_days)

FROM stg.customer_rfm

GROUP BY r_score

ORDER BY r_score;