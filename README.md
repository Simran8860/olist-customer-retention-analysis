# Olist E-Commerce Customer Analytics (SQL)

Nearly all observed Olist customers place only one order. This project uses **PostgreSQL** to investigate repeat purchasing, customer value, cohort activity, and which first-order experiences are associated with a return.

> **Tech:** PostgreSQL · pgAdmin · CTEs · window functions (`ROW_NUMBER()`, `NTILE()`) · views & materialized views
> **Focus areas:** data quality · cohorts · RFM segmentation · retention drivers · observed customer revenue and repeat revenue

---

## Table of Contents

1. [Business Questions](#business-questions)
2. [TL;DR: Headline Results](#tldr-headline-results)
3. [Dataset](#dataset)
4. [Data Model and Analytical Decisions](#data-model-and-analytical-decisions)
5. [Analysis and Findings](#analysis-and-findings)
   - [1. RFM Segmentation](#1-rfm-customer-segmentation)
   - [2. First-Order Delivery and Retention](#2-first-order-delivery-experience-and-retention)
   - [3. First-Order Review Score and Retention](#3-first-order-review-score-and-retention)
   - [4. First-Order Category and Retention](#4-first-order-product-category-and-retention)
   - [5. First-Order Value and Retention](#5-first-order-value-and-retention)
   - [6. Payment Type and Retention](#6-payment-type-and-retention)
   - [7. Category-Level Average Customer Revenue to Date](#7-category-level-average-customer-revenue-to-date)
8. [Cohort Retention](#8-cohort-retention)
9. [Overall Business Takeaways](#overall-business-takeaways)
10. [Data Quality and Reconciliation](#data-quality-and-reconciliation)
11. [Methodological Considerations and Limitations](#methodological-considerations-and-limitations)
12. [SQL Concepts Demonstrated](#sql-concepts-demonstrated)
13. [Repository Structure](#repository-structure)
14. [How to Run](#how-to-run)
15. [Additional SQL Outputs](#additional-sql-outputs-to-report-after-refresh)

---

## Business Questions

This project goes beyond basic sales reporting. It analyses **customers**, not orders treated as independent customers, to answer:

- Which customer segments contribute the most revenue?
- How many customers return to make another purchase?
- Does the first-order experience relate to future purchasing behaviour?
- Which product categories have higher observed customer value?
- Do payment methods, delivery performance, or review scores show differences in repeat-purchase rates?

---

## TL;DR: Headline Results

| # | Finding | Key Numbers |
|---|---|---|
| 1 | **A one-time high-spend group accounts for a large share of observed revenue.** | At-Risk Big Spenders: **17.24%** of customers, **40.53%** of revenue; this share is partly by construction because the segment is selected using the top monetary score |
| 2 | **One-time buying is the main retention challenge.** | **96.96%** had one observed order; repeat customers were **3.04%** (2,887 of 94,983) |
| 3 | **High first-order spend does not guarantee a return.** | Lowest value quartile: **3.37%** return rate vs. highest: **2.95%** |
| 4 | **The late-delivery retention difference is inconclusive.** | **2.83%** late vs. **3.18%** not late; difference **+0.35 pp** (approx. 95% CI: **−0.15 to +0.85 pp**) |
| 5 | **Review score and repeat purchasing show no simple linear pattern.** | Range: **2.79%** (score 4) to **3.32%** (score 3) |
| 6 | **First-order category is a useful segmentation dimension, with sample-size caveats.** | Among categories with **2,000+ customers**: **5.11%** (bed_bath_table, n=5,562) to **1.31%** (cool_stuff, n=2,667) |
| 7 | **Payment-type differences are small.** | Voucher **3.76%** vs. Debit Card **2.67%** |

> All results are **associations**, not causal claims. The delivery confidence interval is an approximate normal interval calculated from displayed rounded rates and counts. See [Limitations](#methodological-considerations-and-limitations).

---

## Dataset

The project uses the **[Olist Brazilian E-Commerce](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)** dataset. Seven source tables were loaded into PostgreSQL:

| Table | Rows |
|---|---:|
| Customers | 99,441 |
| Orders | 99,441 |
| Order Items | 112,650 |
| Order Payments | 103,886 |
| Order Reviews | 99,224 |
| Products | 32,951 |
| Category Translation | 71 |
| **Total** | **547,664** |

Original data lives in a dedicated **`raw`** schema. A separate **`stg`** schema holds analysis-ready views and materialized views. The CSV data is not committed to this repository. Import these seven files from the Kaggle download: `olist_customers_dataset.csv`, `olist_orders_dataset.csv`, `olist_order_items_dataset.csv`, `olist_order_payments_dataset.csv`, `olist_order_reviews_dataset.csv`, `olist_products_dataset.csv`, and `product_category_name_translation.csv`. A related [e-commerce dashboard project](https://github.com/Simran8860/ecommerce-customer-insights) is maintained separately.

---

## Data Model and Analytical Decisions

Before any customer analysis, a staging layer was built to standardise the analytical grain and avoid common SQL aggregation errors.

```text
raw schema (7 source tables)
        │
        ▼
stg.order_revenue ──┐   (view)                  order-level revenue
stg.order_review  ──┤   (view)                  latest review per order
stg.orders        ──┤   (materialized view)     clean, eligible orders
stg.order_category ─┤   (materialized view)     primary category per order
stg.customer_first_order (materialized view)    first order per customer
        │
        ▼
Cohort / RFM / Retention-driver / LTV analyses
```

### Key decisions

| # | Decision | Rationale |
|---|---|---|
| 1 | **Customer identity:** use `customer_unique_id`, not `customer_id` | The same customer can have multiple customer records across orders |
| 2 | **Order eligibility:** exclude `canceled` and `unavailable` orders | Keeps only orders relevant to customer behaviour |
| 3 | **Revenue:** order value = sum of item price + freight value | Consistent order-level revenue definition |
| 4 | **Join fan-out prevention:** aggregate order revenue *before* joining other order-level attributes | Prevents inflated totals from one-to-many joins |
| 5 | **Review selection:** keep the latest review per order via `ROW_NUMBER()` | Avoids duplicate rows when joining reviews |
| 6 | **Primary category:** category of the order's highest-priced item | One category per order for category-level analysis |
| 7 | **First order:** `ROW_NUMBER()` partitioned by `customer_unique_id` | Identifies each customer's first purchase |

---

## Analysis and Findings

### 1. RFM Customer Segmentation

RFM scores customers on three dimensions:

- **Recency:** how recently a customer purchased
- **Frequency:** how often a customer purchased
- **Monetary:** how much revenue a customer generated

> **Note on frequency:** approximately 97% of customers had exactly one order. Applying `NTILE()` directly to frequency would create many tied values and no meaningful groups, so frequency required special treatment.

#### Customer Segment Results

| Customer Segment | Customers | % Customers | Revenue (R$) | % Revenue | Avg. Customer Spend (R$) | Avg. Recency (Days) |
|---|---:|---:|---:|---:|---:|---:|
| At-Risk Big Spenders | 16,373 | 17.24% | 6,378,130 | 40.53% | 389.55 | 305 |
| Lost One-Timers | 35,268 | 37.13% | 3,120,308 | 19.83% | 88.47 | 371 |
| New High-Value | 11,467 | 12.07% | 3,056,353 | 19.42% | 266.53 | 64 |
| One-Time, Cooling | 17,519 | 18.44% | 1,566,069 | 9.95% | 89.39 | 173 |
| New Customers | 11,469 | 12.07% | 724,451 | 4.60% | 63.17 | 62 |
| Loyal / Active Repeaters | 1,576 | 1.66% | 495,339 | 3.15% | 314.30 | 118 |
| Lapsed Repeaters | 1,311 | 1.38% | 394,876 | 2.51% | 301.20 | 359 |

**Refresh required:** the table and chart below were generated before deterministic `NTILE()` tie-breakers were added to `04_rfm_segmentation.sql`. Rerun the updated script and refresh segment totals and the RFM chart before treating these figures as final.

*Percentages are reproduced from the prior RFM query output. Currency is the Brazilian real (R$).* Average customer spend is the customer's total monetary value across all eligible orders; it is not average order value. The updated SQL also returns true average order value as total monetary value divided by total order frequency.* 

![RFM segment customer share versus revenue share](images/rfm_segments.png)

<details><summary>Exact RFM segment rules used in the SQL CASE expression</summary>

The labels follow the order of the `CASE` branches in `04_rfm_segmentation.sql`:

- **Loyal / Active Repeaters:** `f_score >= 2 AND r_score >= 3`.
- **Lapsed Repeaters:** `f_score >= 2 AND r_score <= 2`.
- **New High-Value:** `f_score = 1 AND r_score = 4 AND m_score >= 3`.
- **New Customers:** `f_score = 1 AND r_score = 4` after the New High-Value branch (remaining lower monetary scores).
- **At-Risk Big Spenders:** `f_score = 1 AND m_score = 4` after the New High-Value branch; these are not the `r_score = 4` customers already assigned above.
- **Lost One-Timers:** `f_score = 1 AND r_score <= 2` after the At-Risk branch.
- **One-Time, Cooling:** the remaining single-order customers not assigned to an earlier branch.

</details>

#### Key findings

1. **At-Risk Big Spenders are high-value one-time buyers who have not returned.** They are 17.24% of customers and account for 40.53% of revenue in the RFM output. Because the segment explicitly selects customers in the top monetary score, that revenue share is partly by construction—not an independent discovery. The actionable signal is their single-order status and 305-day average recency; they may be candidates for carefully targeted reactivation.
2. **Lost One-Timers are the largest segment.** They account for 37.13% of customers, with average recency of 371 days and average customer spend of R$88.47. This highlights the challenge of converting one-time buyers into repeat customers.
3. **New High-Value customers are a promising group.** They contribute 19.42% of revenue from 12.07% of customers, with average recency of 64 days and average customer spend of R$266.53. Worth prioritising for early retention initiatives.
4. **Loyal / Active Repeaters are small but valuable.** They are only 1.66% of customers, with average customer spend of R$314.30. Their small size reinforces the opportunity to improve repeat purchasing.

#### Business implications

- Prioritise reactivation campaigns for high-value customers who have become inactive.
- Focus on converting one-time buyers into repeat customers.
- Develop early engagement strategies for new high-value customers.
- Investigate what distinguishes repeat purchasers from one-time buyers.

---

### 2. First-Order Delivery Experience and Retention

Compares the **180-day repeat-purchase rate** by whether the customer's first order was delivered late.

| First Order Delivered Late? | Customers | 180-Day Return Rate |
|---|---:|---:|
| No | Previous run: 52,240 | Previous run: 3.18% |
| Yes | Previous run: 4,693 | Previous run: 2.83% |

**Refresh required:** these rates predate the date-level correction to `delivered_late`. Rerun `02_build_clean_layer.sql` and `05_retention_drivers_and_clv.sql`; replace this table, the direct confidence interval and the delivery panel in `images/retention_drivers.svg` with refreshed results.

![First-order delivery, review and value retention comparisons](images/retention_drivers.svg)

**Finding:** customers whose first order was late returned at 2.83%, versus 3.18% for those whose first order was not late, an observed difference of **0.35 percentage points**. The observed not-late minus late difference is **+0.35 percentage points**. The updated `05_retention_drivers_and_clv.sql` computes the difference and its 95% confidence interval from unrounded group proportions; the README interval will be refreshed from that query before the result is treated as final.

**Implication:** delivery reliability may be worth investigating as part of a broader retention strategy. This comparison alone does not establish that late delivery *causes* lower retention; other factors may influence the result.

---

### 3. First-Order Review Score and Retention

| First-Order Review Score | Customers | 180-Day Return Rate |
|---|---:|---:|
| 1 | 6,580 | 3.25% |
| 2 | 1,903 | 2.84% |
| 3 | 5,035 | 3.32% |
| 4 | 11,412 | 2.79% |
| 5 | 32,688 | 3.26% |

**Finding:** return rates do not rise or fall consistently with review score.

- Score 3 has the highest return rate (3.32%).
- Score 4 has the lowest (2.79%).
- Score 5 sits at 3.26%.

**Implication:** a higher review score does not automatically correspond to a higher repeat-purchase rate here. Satisfaction and retention should not be treated as interchangeable metrics; further analysis is needed to understand the relationship.

---

### 4. First-Order Product Category and Retention

Customers are grouped by the **primary category** of their first order (the category of the highest-priced item).

| First-Order Category | Customers | 180-Day Return Rate |
|---|---:|---:|
| fashion_bags_accessories | 1,196 | 5.52% |
| bed_bath_table | 5,562 | 5.11% |
| furniture_decor | 3,905 | 4.74% |
| sports_leisure | 4,718 | 4.05% |
| pet_shop | 853 | 3.40% |
| health_beauty | 4,572 | 3.32% |
| computers_accessories | 4,025 | 3.23% |
| garden_tools | 2,376 | 2.65% |
| housewares | 3,039 | 2.60% |
| perfumery | 2,060 | 2.57% |
| baby | 1,554 | 2.57% |
| office_furniture | 825 | 2.42% |
| small_appliances | 383 | 2.35% |
| unknown | 1,078 | 2.32% |
| toys | 2,704 | 2.29% |
| watches_gifts | 2,761 | 2.21% |
| telephony | 2,704 | 2.14% |
| auto | 1,976 | 2.13% |
| electronics | 1,461 | 2.12% |
| stationery | 1,423 | 2.11% |
| consoles_games | 775 | 1.55% |
| luggage_accessories | 719 | 1.53% |
| cool_stuff | 2,667 | 1.31% |
| musical_instruments | 336 | 1.19% |

![First-order category return rate for categories with at least 2,000 customers](images/category_return_rate.svg)

**Findings**

- Fashion bags and accessories had the highest *displayed* rate (5.52%), but its sample is 1,196 customers. It is excluded from the chart's 2,000-customer comparison.
- Among categories with at least 2,000 customers, bed_bath_table is highest (5.11%, n=5,562) and cool_stuff is lowest (1.31%, n=2,667). Telephony is 2.14% (n=2,704), not the lowest large-sample category.
- Furniture decor followed bed_bath_table at 4.74% among the larger categories.
- Musical instruments had a 1.19% displayed rate, but only 336 customers (approximately four repeaters); this is a small-sample result. The refreshed Wilson interval is needed to communicate its uncertainty.

**Implication:** first product category may be useful for customer segmentation and retention experiments. Interpret carefully: customer counts vary considerably across categories, and category alone does not explain *why* customers return.

**Statistical note:** the revised category query reports Wilson 95% intervals, returner counts and percentage-point differences versus the overall baseline. The category table above is from the earlier export and does not yet contain those refreshed columns. Twenty-four categories are examined, so individual highs and lows are exploratory; no multiple-comparison correction is applied.

---

### 5. First-Order Value and Retention

Customers are divided into four quartiles by first-order value.

| Quartile | Min First-Order Value (R$) | Max First-Order Value (R$) | Customers | 180-Day Return Rate |
|---|---:|---:|---:|---:|
| 1 | 10.07 | 61.64 | 14,524 | 3.37% |
| 2 | 61.64 | 104.19 | 14,523 | 3.26% |
| 3 | 104.19 | 175.32 | 14,523 | 3.03% |
| 4 | 175.32 | 13,664.08 | 14,523 | 2.95% |

**Prior-run finding:** the lowest-value quartile had the highest displayed return rate (3.37%) and the highest-value quartile the lowest (2.95%). The updated `NTILE()` now uses a deterministic customer-ID tie-breaker; refresh the quartile table and direct Q1–Q4 confidence interval before finalizing this finding. The updated SQL now calculates a direct confidence interval for this Q1–Q4 gap; its refreshed output is needed before describing the difference as statistically distinguishable.

**Implication:** first-order value alone may not be a reliable indicator of future loyalty. Retention strategies should consider purchasing behaviour and customer experience, not just initial order value.

---

### 6. Payment Type and Retention

| Payment Type | Customers | 180-Day Return Rate |
|---|---:|---:|
| Voucher | 1,888 | 3.76% |
| Boleto | 12,149 | 3.14% |
| Credit Card | 43,456 | 3.14% |
| Debit Card | 599 | 2.67% |

**Findings**

- Voucher users had the highest return rate (3.76%).
- Boleto and credit card users both recorded 3.14%.
- Debit card users had the lowest (2.67%).

**Implication:** payment type may be a useful segmentation variable. However, differences are relatively small and the debit card group is much smaller than the credit card group, so these results do not establish that payment method drives repeat purchasing.

---

### 7. Category-Level Average Customer Revenue to Date

This is the average historical customer revenue observed in the extract for customers grouped by their first-order category. It is **not predictive LTV** and is not adjusted for acquisition date. Earlier cohorts have had more time to accumulate revenue, so category comparisons may reflect unequal observation windows.

*Previous export shown for context only. The revised SQL Step 10 provides the preferred common-window repeat-revenue measure; refresh the SQL outputs before treating the older revenue-to-date figures as final.*

| First-Order Category | Customers | Average Customer Revenue to Date (R$) | Average Orders to Date |
|---|---:|---:|---:|
| musical_instruments | 606 | 338.37 | 1.018 |
| small_appliances | 607 | 333.57 | 1.023 |
| office_furniture | 1,243 | 276.57 | 1.022 |
| watches_gifts | 5,425 | 238.07 | 1.024 |
| construction_tools_construction | 711 | 229.40 | 1.023 |
| furniture_living_room | 396 | 220.49 | 1.061 |
| home_construction | 456 | 209.72 | 1.026 |
| cool_stuff | 3,529 | 199.01 | 1.022 |
| home_confort | 363 | 187.31 | 1.044 |
| auto | 3,763 | 180.81 | 1.023 |
| baby | 2,743 | 174.14 | 1.023 |
| garden_tools | 3,369 | 171.84 | 1.032 |
| consoles_games | 1,030 | 170.55 | 1.020 |
| luggage_accessories | 998 | 169.80 | 1.022 |
| health_beauty | 8,502 | 169.20 | 1.031 |
| audio | 339 | 165.84 | 1.027 |
| computers_accessories | 6,412 | 163.37 | 1.032 |
| sports_leisure | 7,324 | 156.57 | 1.045 |
| pet_shop | 1,647 | 153.68 | 1.032 |
| unknown | 1,357 | 153.24 | 1.032 |
| furniture_decor | 6,012 | 149.25 | 1.049 |
| toys | 3,737 | 149.03 | 1.028 |
| perfumery | 3,044 | 148.46 | 1.030 |
| bed_bath_table | 8,859 | 140.22 | 1.050 |
| housewares | 5,597 | 138.46 | 1.029 |
| home_appliances | 688 | 137.87 | 1.105 |
| stationery | 2,228 | 124.73 | 1.025 |
| books_general_interest | 494 | 112.37 | 1.026 |
| fashion_bags_accessories | 1,727 | 106.42 | 1.070 |
| telephony | 4,076 | 97.99 | 1.026 |
| food | 429 | 86.24 | 1.033 |
| electronics | 2,484 | 82.66 | 1.017 |

**Findings**

- Musical instruments and small appliances have the highest average customer revenue to date in this extract; this comparison is affected by unequal observation windows.
- Office furniture and watches/gifts also show relatively high LTV.
- Electronics, food, and telephony are among the lower-value categories.
- Average order counts are close to one across all categories.

**Implication:** the highest-revenue-to-date first-order categories are not necessarily those with the highest repeat-purchase rates. The updated Step 10 adds a fairer comparison: revenue from orders placed after the first purchase within a common, fully observed 180-day window. Its result should replace or accompany this unadjusted to-date comparison after refresh.

---

## 8. Cohort Retention

Cohorts are grouped by the calendar month of each customer's first eligible purchase, using `customer_unique_id`. Month 0 is the acquisition month; month 1 is the following calendar month. Retention for a cohort-month cell is the percentage of the original cohort with at least one eligible order in that calendar month.

The query explicitly reports cohorts from January 2017 through June 2018. The early launch months before January 2017 are outside this report's selected window; the final two cohorts (July and August 2018) are excluded because, at the August 2018 complete-month cutoff, they have fewer than two fully observed post-acquisition months. This is a report selection, not a claim that these customers are absent from the source. The updated `03_cohort_retention.sql` uses the last fully observed activity month as its maturity boundary. It distinguishes an observed month with zero returning customers (0%) from an immature month that is not yet fully observable (not returned). This avoids treating a partial final month as a completed retention period. The script's first result set (`3A`) is the long-format export for the heatmap; the second (`3B`) is a compact pivot.

**Observed result:** 18 monthly cohorts from January 2017 through June 2018, representing **82,467 customers** in the selected cohort window. The exported result contains **179 cohort-month observations** (no duplicate cohort-period keys and no missing values). The latest purchase timestamp is **3 September 2018**; the final fully observed activity month is **August 2018**.

![Olist monthly cohort retention heatmap](images/cohort_retention_heatmap.svg)

#### Selected cohort-period results

The following pooled rates are calculated as total active customers divided by the sum of original cohort sizes **only for cohorts with that period fully observable**.

| Period | Cohorts observed | Original-cohort customers in denominator | Active customers | Weighted monthly retention |
|---|---:|---:|---:|---:|
| Month 1 | 18 | 82,467 | 396 | **0.48%** |
| Month 2 | 18 | 82,467 | 277 | **0.34%** |
| Month 3 | 17 | 76,547 | 198 | **0.26%** |
| Month 6 | 14 | 56,332 | 129 | **0.23%** |
| Month 12 | 8 | 21,933 | 39 | **0.18%** |

**Interpretation**

- Across the 18 cohorts, **396 of 82,467 customers (0.48%)** were active in the calendar month immediately after their acquisition month. Month 2 activity was **277 of 82,467 (0.34%)**.
- The weighted monthly activity rate was **0.23% at Month 6** and **0.18% at Month 12**. Month 12 is based on only eight cohorts (21,933 customers), so the longer-horizon figure represents a smaller, older-cohort subset.
- Month 1 varies across cohorts: from **0.22%** for December 2017 (12 of 5,437) to **0.71%** for October 2017 (31 of 4,392). These are descriptive differences; this analysis does not explain their causes.
- Month 0 is **100% by definition**, because it is the acquisition month. It is excluded from the heatmap colour scale so later-month activity can be seen.
- A blank cell means that cohort-period was not fully observable by the August 2018 cutoff. It is not a zero-retention result.

**How to read this metric:** each Month N cell measures customers active in that *specific calendar month* after acquisition. It is **not cumulative retention** and not a rolling “returned at any time within N months” measure. A customer can be active in one month and inactive in the next, so monthly percentages can move up or down.

**Scope caveat:** activity is sourced from `stg.orders`. As defined in `02_build_clean_layer.sql`, this staging table excludes `canceled` and `unavailable` statuses but does not restrict orders to `delivered` status. The cohort output therefore follows the project's current eligible-order rule; it should not be described as delivered-order-only retention.

**Relationship to the 180-day analysis:** the 180-day return measure elsewhere in this README asks whether a customer placed any second eligible order within 180 days. Cohort retention instead measures activity in one distinct calendar month. The percentages answer different questions and should not be compared as though they were the same metric.

---

## Overall Business Takeaways

1. **Revenue is concentrated among high-value segments.** At-Risk Big Spenders account for 40.53% of the revenue in the RFM output despite being 17.24% of customers.
2. **One-time purchasing is a major retention challenge.** Lost One-Timers form the largest RFM segment at 37.13%.
3. **High initial spending does not guarantee repeat purchasing.** The lowest first-order value quartile has a higher return rate than the highest.
4. **The delivery comparison is inconclusive.** Late first orders have an observed 0.35 percentage-point lower return rate, but the direct confidence interval from the updated SQL must be checked; the previous approximate interval includes zero.
5. **Review score and repeat purchasing show no simple linear relationship** in the observed results.
6. **First-order category is a useful segmentation dimension.** Return rates and average customer revenue to date vary, but category differences are exploratory and revenue-to-date is not maturity-adjusted.
7. **Payment-type differences are relatively small.** Voucher users show the highest return rate, but this is an association, not evidence of causation.

**The key opportunity** is not simply acquiring more customers, but retaining valuable ones and converting one-time buyers into repeat purchasers.

---

## Data Quality and Reconciliation

The updated `01_data_quality_checks.sql` profiles all seven raw tables and checks referential integrity, missing timestamps, orders without items, review duplication, payment-to-item reconciliation, item price/freight validity, category translation coverage, and whether estimated delivery timestamps are stored at midnight.

The updated `02_build_clean_layer.sql` reports how many status-eligible orders are excluded because they have no item rows or no matching customer. Its `stg.orders` materialized view still uses the current rule (excludes `canceled` and `unavailable` only); it is not a delivered-only population.

**Observed raw-data quality results** from the initial diagnostic run:

| Check | Result |
|---|---:|
| Raw customers / orders | 99,441 / 99,441 |
| Raw order items / payments | 112,650 / 103,886 |
| Raw reviews / products | 99,224 / 32,951 |
| Category translation rows | 71 |
| Eligible orders without items | 8 |
| Orders without customer match | 0 |
| Orders with multiple reviews | 547 |
| Payment orders without items | 775 |
| Item orders without payment | 1 |
| Payment/item differences over R$1 | 249 |
| Products missing category | 610 |
| Items with null/nonpositive price or null/negative freight | 0 |
| Estimated-delivery timestamps at midnight | 99,441 of 99,441 |

**Interpretation:** the 775 payment-only order IDs and the 8 status-eligible orders without items are different populations; the former includes all statuses, while the latter applies the staging status rule. Payment/item mismatches require review and are not automatically classified as errors because the raw order/payment definitions and status mix may differ.

All 99,441 estimated-delivery timestamps were stored at midnight. Therefore, the original full-timestamp comparison could mark a delivery later on the same calendar date as late. The updated `02_build_clean_layer.sql` now compares `delivered_customer_date::date` with `order_estimated_delivery_date::date`.

**Important:** these counts are from the diagnostic export provided for the existing raw dataset. The corrected delivery-date logic changes `stg.delivered_late` and downstream delivery results; rerun `02_build_clean_layer.sql` and `05_retention_drivers_and_clv.sql` before using the delivery rates, confidence interval or chart as final. The staging rebuild does not change the raw tables.

---

## Methodological Considerations and Limitations

- **180-day return rate** measures whether a customer placed another order within 180 days of their first purchase. It is not a monthly retention rate.
- **Right-censoring:** customers without a full 180-day observation window are excluded. The retention-driver analysis applies a maturity filter.
- **Differing customer counts:** counts differ across result tables because availability of review, delivery, payment, and category information differs.
- **Single category per order:** category analysis uses the highest-priced item's category, which simplifies multi-category orders.
- **RFM** segments are based on observed historical behaviour, not a predictive model.
- **Revenue to date** is a historical, unadjusted measure and is affected by unequal observation windows. The updated SQL adds post-first-order revenue within a common 180-day window.
- **Multiple comparisons:** 24 first-order categories are examined. Wilson intervals communicate uncertainty for each category, but no family-wise or false-discovery correction is applied; apparent extremes should be treated as exploratory.
- **Association, not causation:** these analyses identify patterns only.
- **No acquisition channel:** the Olist core dataset lacks a reliable acquisition-channel field, so channel-level retention and marketing ROI are not claimed.

---

## SQL Concepts Demonstrated

- Multi-table joins and aggregation
- Common Table Expressions (CTEs)
- Window functions: `ROW_NUMBER()` and `NTILE()`
- Customer-level vs. order-level analytical grain
- Conditional aggregation
- Date and interval calculations
- Cohort analysis
- RFM segmentation
- Views and materialized views
- Data validation and reconciliation
- Retention-rate calculations, Wilson score intervals and observed customer revenue calculations

---

## Repository Structure

```text
olist-customer-analytics-sql/
│
├── 00_setup_schema.sql              # Create raw schema and source tables
├── 01_data_quality_checks.sql       # Inspect source data quality
├── 02_build_clean_layer.sql         # Build stg views / materialized views
├── 03_cohort_retention.sql          # Customer cohorts and repeat purchasing
├── 04_rfm_segmentation.sql          # RFM scoring and segments
├── 05_retention_drivers_and_clv.sql # Retention drivers and observed/repeat revenue
│
├── images/
│   ├── rfm_segments.png
│   ├── category_return_rate.svg
│   ├── retention_drivers.svg
│   └── cohort_retention_heatmap.svg
│
└── README.md
```

---

## How to Run

1. Create a PostgreSQL database named `olist_analytics`.
2. Run `00_setup_schema.sql` to create the `raw` schema and source tables.
3. Import the seven Olist CSV files into their respective raw tables.
4. Run `01_data_quality_checks.sql`.
5. Run `02_build_clean_layer.sql`.
6. Run `03_cohort_retention.sql`.
7. Run `04_rfm_segmentation.sql`.
8. Run `05_retention_drivers_and_clv.sql`.

> Run the scripts **in numerical order**; later scripts depend on objects created by earlier ones.

---

## Additional SQL outputs to report after refresh

The SQL also includes a state-level 180-day return-rate query (`05`, Step 6), a first-to-second purchase interval query (`03`, Step 3E), repeat-order timing sensitivity checks on both the full customer population (`03`, Step 3D) and the mature 180-day population (`05`, Step 2B), a common-window post-first-order revenue query (`05`, Step 10), and an illustrative reactivation scenario (`05`, Step 11).

These results are not yet summarized here. Refresh the scripts and capture the result grids before adding numerical claims or sizing retention opportunities. The Step 11 scenarios use overall mature-returner repeat revenue as a proxy; they are gross-revenue scenarios, not forecasts, and exclude campaign costs and margin.

---

## Conclusion

This project shows how SQL can turn raw e-commerce data into customer-level insight. Rather than stopping at total sales and order counts, it investigates who the customers are, how valuable they are, when they return, and how their first-order experience relates to later purchasing.
