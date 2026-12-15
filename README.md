# Olist E-Commerce Customer Analytics (SQL)

Customer-level analysis of the Brazilian Olist e-commerce dataset using **PostgreSQL**: who the customers are, how valuable they are, how often they come back, and whether the first-order experience relates to repeat purchasing.

> **Tech:** PostgreSQL · pgAdmin · CTEs · window functions (`ROW_NUMBER()`, `NTILE()`) · views & materialized views
> **Focus areas:** data quality · cohorts · RFM segmentation · retention drivers · observed customer lifetime value (LTV)

> **In one sentence:** roughly 97% of customers in the eligible-order population have no later eligible order. The analysis tests whether first-order delivery, reviews, payment type, value and product category are associated with repeat purchasing; statistical conclusions are kept provisional until the refreshed scripts are run.

---

## Table of Contents

1. [Business Questions](#business-questions)
2. [TL;DR: Headline Results](#tldr-headline-results)
3. [Dataset](#dataset) (incl. [Data Quality Findings](#data-quality-findings))
4. [Data Model and Analytical Decisions](#data-model-and-analytical-decisions)
5. [Analysis and Findings](#analysis-and-findings)
   - [1. RFM Segmentation](#1-rfm-customer-segmentation)
   - [2. First-Order Delivery and Retention](#2-first-order-delivery-experience-and-retention)
   - [3. First-Order Review Score and Retention](#3-first-order-review-score-and-retention)
   - [4. First-Order Category and Retention](#4-first-order-product-category-and-retention)
   - [5. First-Order Value and Retention](#5-first-order-value-and-retention)
   - [6. Payment Type and Retention](#6-payment-type-and-retention)
   - [7. Common 180-Day Customer Value by First-Order Category](#7-common-180-day-customer-value-by-first-order-category)
   - [8. Cohort Retention](#8-cohort-retention)
   - [9. Sensitivity: What Counts as a Return?](#9-sensitivity-what-counts-as-a-return)
6. [Overall Business Takeaways](#overall-business-takeaways)
7. [Methodological Considerations and Limitations](#methodological-considerations-and-limitations)
8. [SQL Concepts Demonstrated](#sql-concepts-demonstrated)
9. [Repository Structure](#repository-structure)
10. [How to Run](#how-to-run)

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
| 3 | **High first-order spend does not guarantee a return.** | Lowest value quartile: **3.37%** return rate vs. highest: **2.95%**; gap 0.42 pp (95% CI 0.02 to 0.82), weak evidence |
| 4 | **The late-delivery retention difference is inconclusive.** | **2.83%** late vs. **3.18%** not late; difference **+0.35 pp** (approx. 95% CI: **−0.15 to +0.85 pp**) |
| 5 | **Review score and repeat purchasing show no simple linear pattern.** | Range: **2.79%** (score 4) to **3.32%** (score 3) |
| 6 | **First-order category shows descriptive variation; formal comparison is being strengthened.** | Previous run: bed_bath_table **5.11%** (n=5,562) and cool_stuff **1.31%** (n=2,667). Updated SQL compares each category with the rest and applies a conservative family-wise screen; refresh required before claiming significance |
| 7 | **Payment-type differences are small.** | Voucher **3.76%** vs. Debit Card **2.67%** |

> All results are **associations**, not causal claims. Prior delivery rates used a timestamp-based flag and are superseded by the corrected calendar-date logic. Refreshed outputs are required before publishing delivery conclusions.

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

### Data Quality Findings

`01_data_quality_checks.sql` runs before any analysis. Results and how each issue is handled:

| Check | Result | Handling |
|---|---:|---|
| Raw orders | 99,441 | Source order population |
| Orders outside the current status-eligibility predicate | 1,234 | Excluded before staging |
| Eligible orders with no line items | 8 | Excluded; no order value can be computed |
| Staged orders | 98,199 | Analysis base after required joins |
| Distinct customers in staging | 94,983 | Customer grain uses `customer_unique_id` |
| Orders without a matching customer | 0 | No observed loss from the customer join |
| Orders with more than one review | 547 | Latest review retained; deterministic tie-breakers |
| Payment-only order IDs | 775 | Full-outer reconciliation; includes all source statuses |
| Item-only order IDs | 1 | Full-outer reconciliation |
| Orders with item/payment differences over R$1 | 249 | Item-based gross order value retained; investigate differences |
| Estimated-delivery timestamps at midnight | 99,441 of 99,441 | Compare delivery and estimate at calendar-date grain |
| Products with missing category | 610 | Fall back to `unknown` / source category where possible |
| Items with null/nonpositive price or null/negative freight | 0 | No issue found by these checks |

*The status-exclusion count is the difference between raw orders and the status-eligible count (98,207). The 775 payment-only IDs are not the same population as the 8 status-eligible orders without line items.*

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
| 2 | **Order eligibility:** exclude canceled/unavailable or missing-status orders, missing purchase timestamps, orders without line items, and orders without a matched customer | Keeps a reproducible order grain and reconciles each exclusion in `02` |
| 3 | **Order value:** sum of item price + freight value (gross order value / GMV, not Olist's net revenue) | Consistent order-level definition; payment records are used for payment reconciliation and payment type |
| 4 | **Join fan-out prevention:** aggregate order revenue *before* joining other order-level attributes | Prevents inflated totals from one-to-many joins |
| 5 | **Review selection:** keep the latest review per order via `ROW_NUMBER()` | Avoids duplicate rows when joining reviews |
| 6 | **Primary category:** category of the order's highest-priced item | One category per order for category-level analysis |
| 7 | **First order:** `ROW_NUMBER()` partitioned by `customer_unique_id` | Identifies each customer's first eligible purchase |
| 8 | **Late delivery:** delivered on a later *calendar day* than the estimated delivery date | The estimate is a date, so dates (not timestamps) are compared; undelivered orders are `NULL` |
| 9 | **Return definition:** any later eligible order within 180 days; a stricter variant requires a gap of at least 24 hours | Separates genuine returns from split carts; sensitivity is reported in Section 9 |
| 10 | **Deterministic ranking:** every `ROW_NUMBER()` and `NTILE()` has a unique tie-breaker | Re-running gives identical segments and quartiles |
| 11 | **Uncertainty:** Wilson 95% intervals, implemented as SQL functions (`stg.wilson_low`, `stg.wilson_high`) | Reliable for small groups and rates near zero |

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

*Previous-run snapshot; refresh the table and `rfm_segments.png` after running the updated deterministic `04_rfm_segmentation.sql`. Currency is the Brazilian real (R$). Average customer spend is mean total spend per customer; it is distinct from average order value for repeater segments.*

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
2. **Lost One-Timers are the largest segment.** They account for 37.13% of customers, with average recency of 371 days and average spend of R$88.47 per customer. This highlights the challenge of converting one-time buyers into repeat customers.
3. **New High-Value customers are a promising group.** They contribute 19.42% of revenue from 12.07% of customers, with average recency of 64 days and average spend of R$266.53 per customer. Worth prioritising for early retention initiatives.
4. **Loyal / Active Repeaters are small but valuable.** They are only 1.66% of customers, with average lifetime spend of R$314.30 per customer across their two or more orders. Their small size reinforces the opportunity to improve repeat purchasing.

#### Business implications

- Prioritise reactivation campaigns for high-value customers who have become inactive.
- Focus on converting one-time buyers into repeat customers.
- Develop early engagement strategies for new high-value customers.
- Investigate what distinguishes repeat purchasers from one-time buyers.

---

### 2. First-Order Delivery Experience and Retention

Compares the **180-day repeat-purchase rate** by whether the customer's first order was delivered late (delivered on a later calendar day than estimated; undelivered first orders are excluded).

**Refresh required:** the previous table used a timestamp comparison. All 99,441 estimated delivery timestamps in the raw data are midnight, so a delivery later on the estimated calendar day could be incorrectly flagged as late. The updated `02_build_clean_layer.sql` compares calendar dates. Run the refreshed `02` and `05` scripts before reporting delivery group rates or confidence intervals.

![First-order delivery, review and value retention comparisons](images/retention_drivers.svg)

**Previous-run result (superseded):** the earlier timestamp-based flag showed a 0.35 percentage-point gap, but that comparison is no longer valid after the calendar-date correction. Do not use the old delivery rates or interval.

**Implication:** delivery reliability may be worth investigating as part of a broader retention strategy. This comparison alone does not establish that late delivery *causes* lower retention; other factors may influence the result.

---

### 3. First-Order Review Score and Retention

*Previous-run descriptive rates; refresh after running the updated `05_retention_drivers_and_clv.sql` because review selection now uses a deterministic tie-breaker.*

| First-Order Review Score | Customers | 180-Day Return Rate | 95% CI |
|---|---:|---:|---:|
| 1 | 6,580 | 3.25% | 2.85–3.71% |
| 2 | 1,903 | 2.84% | 2.18–3.68% |
| 3 | 5,035 | 3.32% | 2.86–3.85% |
| 4 | 11,412 | 2.79% | 2.50–3.10% |
| 5 | 32,688 | 3.26% | 3.07–3.46% |

**Finding:** return rates do not rise or fall consistently with review score, and the confidence intervals overlap heavily. Score 4 is marginally below the 3.15% baseline, but it sits between scores that are not, so there is no monotonic pattern to interpret.

- Score 3 has the highest return rate (3.32%).
- Score 4 has the lowest (2.79%).
- Score 5 sits at 3.26%.

**Implication:** a higher review score does not automatically correspond to a higher repeat-purchase rate here. Satisfaction and retention should not be treated as interchangeable metrics; further analysis is needed to understand the relationship.

---

### 4. First-Order Product Category and Retention

*Previous-run descriptive rates; the updated SQL now compares each category with the remaining categories and uses Wilson/Newcombe intervals plus a conservative multiple-comparison screen. Refresh this section before making significance claims.*

Customers are grouped by the **primary category** of their first order (the category of the highest-priced item).

| First-Order Category | Customers | 180-Day Return Rate | 95% CI | vs. baseline (3.15%) |
|---|---:|---:|---:|---|
| fashion_bags_accessories | 1,196 | 5.52% | 4.36–6.96% | Higher † |
| bed_bath_table | 5,562 | 5.11% | 4.56–5.72% | Higher † |
| furniture_decor | 3,905 | 4.74% | 4.11–5.45% | Higher † |
| sports_leisure | 4,718 | 4.05% | 3.52–4.65% | Higher † |
| pet_shop | 853 | 3.40% | 2.38–4.84% | – |
| health_beauty | 4,572 | 3.32% | 2.84–3.88% | – |
| computers_accessories | 4,025 | 3.23% | 2.73–3.82% | – |
| garden_tools | 2,376 | 2.65% | 2.08–3.38% | – |
| housewares | 3,039 | 2.60% | 2.09–3.23% | – |
| perfumery | 2,060 | 2.57% | 1.97–3.35% | – |
| baby | 1,554 | 2.57% | 1.90–3.49% | – |
| office_furniture | 825 | 2.42% | 1.57–3.71% | – |
| small_appliances | 383 | 2.35% | 1.24–4.41% | – |
| unknown | 1,078 | 2.32% | 1.58–3.40% | – |
| toys | 2,704 | 2.29% | 1.79–2.93% | Lower |
| watches_gifts | 2,761 | 2.21% | 1.72–2.83% | Lower |
| telephony | 2,704 | 2.14% | 1.66–2.76% | Lower |
| auto | 1,976 | 2.13% | 1.58–2.86% | Lower |
| electronics | 1,461 | 2.12% | 1.50–3.00% | Lower |
| stationery | 1,423 | 2.11% | 1.48–2.99% | Lower |
| consoles_games | 775 | 1.55% | 0.89–2.69% | Lower |
| luggage_accessories | 719 | 1.53% | 0.86–2.72% | Lower |
| cool_stuff | 2,667 | 1.31% | 0.95–1.82% | Lower † |
| musical_instruments | 336 | 1.19% | 0.46–3.02% | Lower |

*Intervals are Wilson 95% intervals computed from the displayed rates and counts; `05_retention_drivers_and_clv.sql` Step 5 reproduces them from unrounded data.*

![First-order category return rate for categories with at least 2,000 customers](images/category_return_rate.svg)

**Findings** (baseline 180-day return rate: 3.15% across 58,093 customers; "Higher"/"Lower" means the 95% interval excludes the baseline; † also holds at a stricter z = 3.0 threshold, roughly a correction for ~20 simultaneous comparisons)

- **Reliably above baseline:** fashion_bags_accessories (5.52%, n=1,196), bed_bath_table (5.11%, n=5,562), furniture_decor (4.74%, n=3,905) and sports_leisure (4.05%, n=4,718). All four survive the strict threshold.
- **Reliably below baseline:** cool_stuff (1.31%, n=2,667) survives the strict threshold. Nine more categories (toys, watches_gifts, telephony, auto, electronics, stationery, consoles_games, luggage_accessories, musical_instruments) are below baseline at 95% only; with ~24 comparisons, a few of those could be chance.
- **Small samples:** musical_instruments (336 customers, about 4 returners) has a wide interval and should not be used as a headline.
- The remaining categories cannot be distinguished from the baseline.

**Implication:** first product category is the clearest differentiator of repeat purchasing in this data and a sensible dimension for retention experiments. It is still an association: category is entangled with price level and purchase timing (for example Black Friday 2017), and the analysis does not explain *why* customers return.

---

### 5. First-Order Value and Retention

*Previous-run quartiles; refresh after the updated deterministic customer-ID tie-breaker and direct Q1-versus-Q4 comparison.*

Customers are divided into four quartiles by first-order value.

| Quartile | Min First-Order Value (R$) | Max First-Order Value (R$) | Customers | 180-Day Return Rate | 95% CI |
|---:|---:|---:|---:|---:|---:|
| 1 | 10.07 | 61.64 | 14,524 | 3.37% | 3.09–3.67% |
| 2 | 61.64 | 104.19 | 14,523 | 3.26% | 2.98–3.56% |
| 3 | 104.19 | 175.32 | 14,523 | 3.03% | 2.76–3.32% |
| 4 | 175.32 | 13,664.08 | 14,523 | 2.95% | 2.68–3.23% |

**Finding:** the lowest-value quartile has the highest return rate (3.37%) and the highest-value quartile the lowest (2.95%). The gap is 0.42 percentage points (95% CI 0.02 to 0.82; z ≈ 2.05, computed in `05` Step 7B), so it only just excludes zero: weak evidence at best. Customers who spend more on their first purchase clearly do not return *more* often, but this is not strong evidence that they return less.

**Implication:** first-order value alone may not be a reliable indicator of future loyalty. Retention strategies should consider purchasing behaviour and customer experience, not just initial order value.

---

### 6. Payment Type and Retention

*Previous-run descriptive rates; refresh from the updated SQL before treating the figures as final.*

| Payment Type | Customers | 180-Day Return Rate | 95% CI |
|---|---:|---:|---:|
| Voucher | 1,888 | 3.76% | 2.99–4.72% |
| Boleto | 12,149 | 3.14% | 2.84–3.46% |
| Credit Card | 43,456 | 3.14% | 2.98–3.31% |
| Debit Card | 599 | 2.67% | 1.65–4.29% |

**Findings**

- Voucher users had the highest return rate (3.76%).
- Boleto and credit card users both recorded 3.14%.
- Debit card users had the lowest (2.67%).
- All four intervals overlap (voucher 2.99–4.72%, debit card 1.65–4.29%), so none of these differences can be distinguished from noise.

**Implication:** payment type may be a useful segmentation variable. However, differences are relatively small and the debit card group is much smaller than the credit card group, so these results do not establish that payment method drives repeat purchasing.

---

### 7. Common 180-Day Customer Value by First-Order Category

The preferred customer-value comparison uses a common 180-day observation window and separates first-order value from repeat-order value. This makes category comparisons more comparable than summing all revenue available to date, because every included customer has a complete 180-day follow-up window.

The updated `05_retention_drivers_and_clv.sql` reports:
- Average first-order value.
- Average repeat order value within 180 days under the any-gap definition.
- Average repeat order value when the next order is at least 24 hours later.
- Average 180-day value under both definitions.
- The share of 180-day value attributable to repeat orders under the stricter 24-hour definition.

**Results pending refresh:** run Step 9A in the updated `05_retention_drivers_and_clv.sql` and export its result before adding category rankings or monetary claims. The former all-time customer-revenue-to-date metric is retained in Step 9B for historical context, but it is not predictive LTV and is not maturity-adjusted.

**Business interpretation:** repeat revenue after the first order is the part most directly connected to retention behaviour. First-order price alone should not be presented as customer lifetime value.

---

### 8. Cohort Retention

Cohorts are grouped by the calendar month of each customer's first eligible purchase, using `customer_unique_id`. Month 0 is the acquisition month; month 1 is the following calendar month. Retention for a cohort-month cell is the percentage of the original cohort with at least one eligible order in that calendar month.

The updated `03_cohort_retention.sql` uses the last fully observed activity month as its maturity boundary. It distinguishes an observed month with zero returning customers (0%) from an immature month that is not yet fully observable (not returned). This avoids treating a partial final month as a completed retention period. The script's first result set (`3A`) is the long-format export for the heatmap; the second (`3B`) is a compact pivot.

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

### 9. Sensitivity: What Counts as a Return?

About 97% of customers place only one eligible order, so the repeat definition matters. The scripts report both:
- **Any-gap repeat:** any later eligible order after the first, including a second order within 24 hours.
- **24-hour repeat:** a later eligible order at least 24 hours after the first.

A second order within 24 hours may represent a split cart or same-session purchase, but the data alone cannot determine intent. The 24-hour definition is a sensitivity test, not proof of genuine re-engagement.

| Definition | Count / rate |
|---|---|
| Any later eligible order, all customers (previous run) | 2,887 / 94,983 (**3.04%**) |
| Later order at least 24 hours after first, all customers | Pending run of `03`, Step 3C |
| 180-day return, any gap, mature cohort | Pending refreshed run of `05`, Step 2 |
| 180-day return, at least 24 hours after first, mature cohort | Pending refreshed run of `05`, Step 2 |

The updated `03_cohort_retention.sql` also reports the distribution and median time to second purchase. The updated `05_retention_drivers_and_clv.sql` repeats the mature-cohort sensitivity by delivery group.

**Interpretation pending:** the strict repeat counts and time-to-second-purchase distribution must be populated from the new query results before deciding how much the 3.04% headline changes under the stricter definition.

---

## Overall Business Takeaways

1. **One-time purchasing is a major retention challenge.** In the previous all-customer run, 2,887 of 94,983 customers had a later eligible order (3.04%).
2. **RFM identifies a small high-spend one-time segment.** At-Risk Big Spenders represented 17.24% of customers and 40.53% of RFM revenue in the previous run; this revenue share is partly by construction because the segment is selected using the top monetary score. Refresh RFM outputs after deterministic scoring.
3. **First-order value alone should not be treated as a loyalty signal.** The earlier Q1/Q4 rate difference needs to be refreshed with deterministic quartiles and the direct confidence interval.
4. **Delivery conclusions are pending.** The old timestamp-based late flag was incorrect for the midnight estimated dates; refreshed date-level delivery rates and confidence intervals are required.
5. **Review score and payment type are descriptive segmentation dimensions, not causal explanations.** Refresh their group rates and intervals before interpreting differences.
6. **Category variation is worth investigating, but formal claims are pending.** The revised SQL compares a category with the rest of the cohort and applies a conservative family-wise screen; do not describe a category as a statistically reliable differentiator until the refreshed results support it.
7. **Use common-window repeat revenue for customer-value decisions.** All-time revenue to date is affected by unequal observation windows and largely reflects first-order price in a dataset where average order counts are close to one.

**The practical opportunity** is to understand why one-time buyers do not return, then evaluate retention initiatives against measurable repeat orders and repeat revenue. Scenario sizing in Step 11 is illustrative gross order value, not forecast revenue, profit or campaign ROI.

---

## Methodological Considerations and Limitations

- **180-day return rate** measures whether a customer placed another order within 180 days of their first purchase. It is not a monthly retention rate.
- **Right-censoring:** customers without a full 180-day observation window are excluded from the retention-driver and 180-day customer-value analyses.
- **Differing customer counts:** counts differ across result tables because availability of review, delivery, payment, and category information differs.
- **Single category per order:** category analysis uses the highest-priced item's category, which simplifies multi-category orders.
- **RFM** segments are based on observed historical behaviour, not a predictive model.
- **Customer value:** the preferred view uses a common 180-day window and separates first-order value from repeat-order value. Revenue to date is historical and not maturity-adjusted.
- **Association, not causation:** these analyses identify patterns only.
- **Return definition:** the analysis reports any later eligible order and a stricter variant requiring at least 24 hours between purchases. A short gap may reflect split-session purchasing; the data cannot establish customer intent.
- **Multiple comparisons:** category results are exploratory. The updated category-versus-rest comparison uses a conservative z >= 3.10 screen for up to 24 categories; this is an approximate family-wise screen, not a formal adjusted p-value. If more than 24 categories meet the minimum sample rule, the SQL marks the strict screen as not evaluated.
- **Confounding:** first-order category, order value, state and cohort month are correlated, and all comparisons are univariate. A multivariable model would be the natural next step.
- **Order value** is gross item price plus freight (GMV / gross order value), not Olist's net revenue.
- **Revenue to date** (Section 7) is not maturity-adjusted; use the 180-day customer value for like-for-like comparisons.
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
- Data validation and reconciliation, including `DO`-block assertions that fail loudly
- Reusable SQL functions (Wilson confidence intervals) and indexes on materialized views
- Retention-rate and observed LTV calculations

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
├── 05_retention_drivers_and_clv.sql # Retention drivers and 180-day customer value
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
5. Run `02_build_clean_layer.sql` (WARNING: this drops/recreates the entire `stg` schema using CASCADE; it does not drop `raw`).
6. Run `03_cohort_retention.sql`.
7. Run `04_rfm_segmentation.sql`.
8. Run `05_retention_drivers_and_clv.sql`.

> Run the scripts **in numerical order**; later scripts depend on objects created by earlier ones. `02` prints an order reconciliation and raises an error if any assertion fails; `05` creates the helper functions `stg.wilson_low` and `stg.wilson_high`.

---

## Conclusion

This project shows how SQL can turn raw e-commerce data into customer-level insight. Rather than stopping at total sales and order counts, it investigates who the customers are, how valuable they are, when they return, and how their first-order experience relates to later purchasing.