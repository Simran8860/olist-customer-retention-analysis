# Olist Customer Retention & Value Analysis

**A PostgreSQL analytics project exploring repeat purchasing, customer cohorts, RFM segments, and 180-day customer value using the Brazilian Olist e-commerce dataset.**

The goal is to turn raw marketplace tables into a reliable customer-level analytical layer, then use it to answer a practical business question: **what does repeat purchasing look like, which customer groups matter, and where should retention teams investigate further?**

**Stack:** PostgreSQL 16 · pgAdmin · SQL · CTEs · window functions · views and materialized views · statistical confidence intervals

**Latest results refresh:** 17 December 2026 · Local database: `olist_analytics`

**Dataset:** [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) · 7 source tables · 99,441 raw orders

## Project snapshot

| Business question | Executed finding |
|---|---|
| How many customers place another eligible order? | **2,887 of 94,983 (3.04%)** — the primary any-gap repeat-purchase rate |
| How many mature customers return within 180 days? | **1,832 of 58,093 (3.15%)** |
| Which customer segment carries the largest GMV share? | **At-Risk Big Spenders:** 17.25% of customers and 40.55% of observed GMV. The GMV share is partly by construction because the segment uses the top monetary score. |

The project also examines monthly cohort activity, first-order delivery and review experience, category/state/payment associations, and two clearly labelled reactivation scenarios. Results are observational; the scenario values are gross order-value illustrations, not forecasts or ROI.

## Analytical workflow

```mermaid
flowchart LR
    A["7 Olist source tables"] --> B["Raw schema"]
    B --> C["Data-quality checks<br/>and reconciliation"]
    C --> D["Staging layer<br/>views + materialized views"]
    D --> E["Customer-level analysis"]
    E --> F["Cohort and repeat purchasing"]
    E --> G["RFM segmentation"]
    E --> H["180-day outcomes<br/>and customer value"]
    E --> I["Retention-driver comparisons<br/>and scenario sizing"]
```

**SQL workflow:** import and validate source data → build the staging layer → analyse cohorts and repeat orders → segment customers with RFM → compare first-order attributes → size illustrative scenarios.

## Start here

| File | What it demonstrates |
|---|---|
| [00 — Setup schema](00_setup_schema.sql) | Raw schema and source-table structure |
| [01 — Data-quality checks](01_data_quality_checks.sql) | Source profiling, integrity checks, and reconciliation diagnostics |
| [02 — Build clean layer](02_build_clean_layer.sql) | Staging views, materialized views, and analytical grain |
| [03 — Cohort retention](03_cohort_retention.sql) | Monthly cohorts, repeat purchasing, and time to second order |
| [04 — RFM segmentation](04_rfm_segmentation.sql) | Recency, frequency, monetary scoring, and customer segments |
| [05 — Retention drivers and customer value](05_retention_drivers_and_clv.sql) | 180-day outcomes, comparisons, value analysis, and scenario sizing |

**Visual outputs:** [Cohort retention heatmap](images/cohort_retention_heatmap.svg) · [RFM segments](images/rfm_segments.svg) · [Retention drivers](images/retention_drivers.svg) · [Category return rates](images/category_return_rate.svg) · [180-day customer value](images/customer_value_180d.svg)

> **Measurement note:** The 3.04% any-gap rate is the primary repeat-purchase KPI. The 24-hour version is a sensitivity definition only; timestamps alone cannot establish whether a short-gap order was a split cart or a separate purchase occasion. “Customer value” here means observed gross order value over a defined window, not predictive lifetime value.

---

## Table of Contents

1. [Business Questions](#business-questions)
2. [Detailed Results at a Glance](#detailed-results-at-a-glance)
3. [Dataset and Data Quality](#dataset-and-data-quality)
4. [Data Model and Analytical Decisions](#data-model-and-analytical-decisions)
5. [Analysis and Findings](#analysis-and-findings)
   - [Cohort Retention and Repeat Purchasing](#1-cohort-retention-and-repeat-purchasing)
   - [RFM Customer Segmentation](#2-rfm-customer-segmentation)
   - [First-Order Delivery and Retention](#3-first-order-delivery-experience-and-retention)
   - [First-Order Review Score and Retention](#4-first-order-review-score-and-retention)
   - [First-Order Category and Retention](#5-first-order-product-category-and-retention)
   - [State and Retention](#6-state-and-retention)
   - [First-Order Value and Retention](#7-first-order-value-and-retention)
   - [Payment Type and Retention](#8-payment-type-and-retention)
   - [Common 180-Day Customer Value](#9-common-180-day-customer-value-by-first-order-category)
   - [Observed Revenue to Date](#10-observed-customer-revenue-to-date)
   - [Sensitivity and Reactivation Scenario](#11-sensitivity-and-illustrative-reactivation-scenario)
6. [Overall Business Takeaways](#overall-business-takeaways)
7. [Methodological Considerations and Limitations](#methodological-considerations-and-limitations)
8. [SQL Concepts Demonstrated](#sql-concepts-demonstrated)
9. [Repository Structure](#repository-structure)
10. [How to Run](#how-to-run)

---

## Business Questions

This project analyses customers rather than treating every order as a separate customer. It addresses:

- How many customers make another eligible purchase, and how long does it take?
- How does monthly cohort activity change after acquisition?
- Which customer segments contribute the most gross order value?
- Are first-order delivery, review score, category, state, order value, or payment type associated with later purchasing?
- How much gross order value do customers generate over a common 180-day period?
- What does a carefully labelled reactivation scenario look like for high-spend one-time buyers?

The Olist core dataset does not contain a reliable acquisition-channel field. The project therefore analyses first-order attributes and does not claim channel-level retention or marketing ROI.

---

## Detailed Results at a Glance

| Finding | Latest executed result |
|---|---|
| Staging population | 99,441 raw orders reconciled to 98,199 staged orders and 94,983 distinct customers; reconciliation difference = **0** |
| Repeat purchasing, all customers | **2,887 / 94,983 (3.04%)** had a later eligible order; **2,039 / 94,983 (2.15%)** had a later order at least 24 hours after the first |
| Mature 180-day return | **1,832 / 58,093 (3.15%)** returned within 180 days; the any-later-order 24h+ sensitivity: **1,132 / 58,093 (1.95%)** |
| Cohort retention | Weighted monthly activity: **0.48%** at Month 1, **0.34%** at Month 2, **0.26%** at Month 3, **0.23%** at Month 6, and **0.18%** at Month 12 |
| Second-order timing, mature cohort | **1,832 / 58,093** customers placed a second order within 180 days; average gap **41.4 days**, median **12.3 days**. Of these, **1,092** second orders were at least 24 hours after the first (average **69.5 days**, median **58.1 days**) |
| RFM | At-Risk Big Spenders: **16,383 customers (17.25%)** and **40.55%** of observed GMV; the revenue share is partly by construction because this segment is selected using the top monetary score |
| Delivery comparison | Not-late first orders: **3.18%** return rate; late first orders: **2.73%**. Difference = **+0.45 percentage points**, approximate 95% CI **−0.07 to +0.97 pp**; the interval includes zero |
| Category comparison | Four categories passed the conservative higher-than-rest screen; one category passed the lower-than-rest screen. This is an approximate family-wise screen, not an exact adjusted p-value |
| First-order value | Q1 return rate **3.37%** vs Q4 **2.95%**; Q1−Q4 difference **+0.41 pp**, approximate 95% CI **+0.01 to +0.82 pp**. This is a small, borderline, unadjusted comparison |
| State comparison | SP was nominally higher than the remaining states; SC and CE were nominally lower. None of the 14 state comparisons passed the conservative absolute z-score ≥ 3.10 screen |
| Payment comparison | Voucher had the highest observed 180-day return rate (**3.76%**); one customer had no payment record and was retained as a below-threshold group |
| Common-window value | Highest average 180-day value under the 24-hour definition: small appliances **R$338.47** and musical instruments **R$337.37**; fashion bags & accessories had the highest 24h+ repeat share (**5.1%**) |
| Reactivation illustration | The primary benchmark produces approximately **R$21.1K**, **R$63.4K**, and **R$105.6K** at 1%, 3%, and 5%; a top-first-order-value Q4 sensitivity benchmark produces **R$29.1K**, **R$87.4K**, and **R$145.7K**. These are gross order-value illustrations, not profit, forecast, or ROI |

All monetary amounts are Brazilian reais (R$). Order value is item price plus freight (gross order value / GMV), not Olist's net revenue. All retention-driver findings are observational associations, not causal effects.

---

## Dataset and Data Quality

The project uses the [Olist Brazilian E-Commerce dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce). Seven source tables were loaded into PostgreSQL under the dedicated `raw` schema.

| Source table | Rows |
|---|---:|
| Customers | 99,441 |
| Orders | 99,441 |
| Order items | 112,650 |
| Order payments | 103,886 |
| Order reviews | 99,224 |
| Products | 32,951 |
| Category translation | 71 |
| **Total source rows** | **547,664** |

The CSV source data is not committed to this repository. The seven files to import are: `olist_customers_dataset.csv`, `olist_orders_dataset.csv`, `olist_order_items_dataset.csv`, `olist_order_payments_dataset.csv`, `olist_order_reviews_dataset.csv`, `olist_products_dataset.csv`, and `product_category_name_translation.csv`.

### Data-quality checks

The checks below were executed against the loaded raw tables. The clean-layer script also reconciled every raw order into mutually exclusive buckets.

| Check | Result | Treatment / interpretation |
|---|---:|---|
| Raw orders | 99,441 | Full source population |
| Excluded canceled/unavailable orders | 1,234 | Excluded by the current status rule |
| Missing order status | 0 | No missing status values observed |
| Missing purchase timestamp | 0 | No missing purchase timestamps observed |
| Status-eligible orders before required joins | 98,207 | Raw orders after the canceled/unavailable status exclusion |
| Eligible orders without line items | 8 | Excluded because no item-based order value can be calculated |
| Orders without a customer match | 0 | No customer-join loss observed |
| Staged orders | **98,199** | Analysis-ready order population |
| Distinct customers in staging | **94,983** | Customer identity uses `customer_unique_id` |
| First-order records | 94,983 | One first eligible order per customer |
| Raw-to-staging reconciliation difference | **0** | All 99,441 raw orders are accounted for |
| Duplicate order IDs | 0 | No duplicate order IDs found by the integrity check |
| Duplicate customer IDs | 0 | No duplicate customer IDs found by the integrity check |
| Items without a matching order | 0 | No orphan order-item rows found |
| Orders without a customer | 0 | Confirms the customer link check |
| Orders with multiple reviews | 547 | Latest review per order is selected in staging |
| Review IDs appearing more than once | 789 | Count of repeated review IDs, not the number of extra duplicate rows |
| Invalid or missing review scores | 0 | All checked review scores were between 1 and 5 |
| Payment-only order IDs | 775 | Full-outer reconciliation across source payment and item populations |
| Item-only order IDs | 1 | Full-outer reconciliation across source payment and item populations |
| Orders with item/payment difference over R$1 | 249 | Retain item-based GMV; investigate rather than silently delete |
| Estimated-delivery timestamps at midnight | 99,441 of 99,441 | Compare actual and estimated delivery at calendar-date grain |
| Estimated-delivery timestamps with a time component | 0 | Supports date-level late-delivery logic |
| Products with missing category | 610 | Use category fallback, then `unknown` where needed |
| Items with null/nonpositive price | 0 | No issue found by this check |
| Items with null/negative freight | 0 | No issue found by this check |

The 775 payment-only IDs belong to the broader payment/item reconciliation population and are not the same as the eight status-eligible orders excluded for missing line items.

The staged population reconciles as:

**99,441 raw orders = 1,234 status exclusions + 0 missing-status + 0 missing-purchase-timestamp + 8 required-join exclusions + 98,199 staged orders.**

---

## Data Model and Analytical Decisions

Original data remains in `raw`. The analysis-ready objects are created in `stg`.

| Object | Type | Purpose |
|---|---|---|
| `stg.order_revenue` | View | Aggregates item price, freight, total gross order value, and item count by order |
| `stg.order_review` | View | Selects one latest review per order with deterministic tie-breakers |
| `stg.orders` | Materialized view | Clean eligible orders with customer, purchase, delivery, GMV, and review fields |
| `stg.order_category` | Materialized view | Primary category for each order, based on its highest-priced item |
| `stg.customer_first_order` | Materialized view | First eligible order per `customer_unique_id` |
| `stg.cohort_retention` | Materialized view | Long-form customer cohort activity by month number |
| `stg.customer_rfm` | View | Customer-level recency, frequency, monetary score, and segment |
| `stg.first_to_second_gap` | View | Time between the first and second eligible orders |
| `stg.first_order_outcomes` | Materialized view | Mature 180-day customer outcomes and repeat revenue |

### Key analytical decisions

1. **Customer identity:** use `customer_unique_id`, not `customer_id`. A person may have multiple customer records.
2. **Order eligibility:** exclude canceled/unavailable or missing-status orders, missing purchase timestamps, orders without line items, and orders without a matched customer. Exclusions are reconciled in Step 02.
3. **Order value:** sum of item price plus freight value. This is gross order value / GMV, not Olist's net revenue.
4. **Join fan-out prevention:** aggregate item-level revenue to order grain before joining other order-level attributes.
5. **Review selection:** retain the latest review per order using review answer timestamp and deterministic tie-breakers.
6. **Primary category:** use the category of the highest-priced item in the order. This assigns one category to each order.
7. **First order:** use `ROW_NUMBER()` by customer, ordered by purchase timestamp and order ID. “First” means first eligible order; a canceled first attempt is not used as the customer's analytical first order.
8. **Late delivery:** mark an order late only when its delivered calendar date is later than its estimated delivery calendar date. Undelivered orders have a NULL flag.
9. **Repeat definition:** report any later eligible order and a stricter sensitivity version requiring at least 24 hours between the first and later order. The data cannot establish whether a short-gap order was a split cart or a separate purchase occasion.
10. **Deterministic ranking:** tie-break `ROW_NUMBER()` and `NTILE()` operations with stable identifiers so repeat runs are reproducible.
11. **Uncertainty:** report Wilson 95% confidence intervals for proportions. The category analysis additionally uses an approximate conservative family-wise z-score screen.

---

## Analysis and Findings

### 1. Cohort Retention and Repeat Purchasing

Cohorts are grouped by the calendar month of each customer's first eligible purchase. Month 0 is the acquisition month; Month 1 is the following calendar month. A cohort-month value measures the percentage of the original cohort with at least one eligible order in that specific calendar month. It is not cumulative retention.

The cohort window is January 2017 through June 2018. The latest purchase timestamp in the staged data is **3 September 2018**, so **August 2018** is the last complete activity month.

| Coverage metric | Result |
|---|---:|
| Monthly cohorts | 18 |
| Customers in selected cohort window | 82,467 |
| Observed cohort-month cells | 179 |
| Latest purchase timestamp | 3 September 2018 |
| Last complete activity month | August 2018 |

#### Weighted monthly retention

The weighted rate is total active customers divided by the sum of the original cohort sizes for cohorts with that month fully observable. The denominator therefore changes for longer follow-up periods.

| Period | Cohorts observed | Original-cohort customers in denominator | Active customers | Weighted monthly retention |
|---|---:|---:|---:|---:|
| Month 1 | 18 | 82,467 | 396 | **0.48%** |
| Month 2 | 18 | 82,467 | 277 | **0.34%** |
| Month 3 | 17 | 76,547 | 198 | **0.26%** |
| Month 6 | 14 | 56,332 | 129 | **0.23%** |
| Month 12 | 8 | 21,933 | 39 | **0.18%** |

![Monthly cohort retention heatmap using the executed 179-row cohort export](images/cohort_retention_heatmap.svg)

Month 12 is based on eight mature cohorts (21,933 customers), compared with all 18 cohorts (82,467 customers) at Month 1. Blank or unobservable cohort periods are not zero-retention observations. Because the measure is activity in one particular month, rates need not decline monotonically.

The staging table follows the project's eligible-order definition; it is not restricted to delivered orders only.

#### Repeat purchase across all customers

| Definition | Repeat customers | Customer base | Repeat rate |
|---|---:|---:|---:|
| Any later eligible order | 2,887 | 94,983 | **3.04%** |
| Later eligible order at least 24 hours after first | 2,039 | 94,983 | **2.15%** |

The 24-hour threshold is a sensitivity definition, not proof that orders placed closer together are duplicates or split carts.

#### Time to second purchase

Across all observed repeat customers, the second eligible order occurred after an average of **80.8 days** and a median of **28.1 days**. These figures use customers with an observed second order over the available dataset window; customers do not all have the same follow-up duration.

| Metric | Result |
|---|---:|
| Customers with a second eligible order | 2,887 |
| Average time to second order | 80.8 days |
| Median time to second order | **28.1 days** |

The median is much lower than the mean, indicating a long right tail: some repeat customers take substantially longer to place their second order.

| Gap between first and second order | Customers | Share of repeaters |
|---|---:|---:|
| Under 24 hours | 896 | 31.0% |
| 1–7 days | 192 | 6.7% |
| 8–30 days | 388 | 13.4% |
| 31–90 days | 500 | 17.3% |
| 91–180 days | 420 | 14.5% |
| More than 180 days | 491 | 17.0% |
| **Total** | **2,887** | **99.9%*** |

*Percentages sum to 99.9% due to rounding.*

The under-24-hour count above describes the gap to the second order only. The separate 24-hour repeat-rate measure counts whether a customer has any later eligible order at least 24 hours after their first; a customer whose second order is within 24 hours may still have a later third order that meets the threshold.

#### Second-order timing within the mature 180-day cohort

Section 3D-3 restricts the population to customers whose first eligible order has a complete 180-day observation window. It then measures whether their **second order specifically** occurred within that window.

| Metric | Result |
|---|---:|
| Mature customers with a complete 180-day window | 58,093 |
| Customers with a second order within 180 days | 1,832 (**3.15%**) |
| Customers without a second order within 180 days | 56,261 |
| Average second-order gap, among the 1,832 second-orderers | **41.4 days** |
| Median second-order gap, among the 1,832 second-orderers | **12.3 days** |
| Second orders at least 24 hours after the first | 1,092 (**1.88%** of the mature cohort) |
| Average gap among these 24h+ second-orderers | 69.5 days |
| Median gap among these 24h+ second-orderers | 58.1 days |

The average and median gaps are conditional on customers who placed a second order within 180 days; they do not include non-returners as 180-day event times and are not survival-analysis estimates.

**Do not conflate the two 24h+ counts:** the Step 3C measure is **1,132 customers** with *any* later order at least 24 hours after the first. Section 3D-3 finds **1,092 customers** whose *second order itself* was at least 24 hours later. A customer may have a second order within 24 hours and a later third order beyond that threshold.

---

### 2. RFM Customer Segmentation

RFM scores customers on recency, frequency, and monetary value. Approximately 97% of customers have one eligible order, so frequency is assigned through explicit business-rule buckets rather than `NTILE()`. Recency and monetary values are divided into deterministic quartiles with customer ID as a tie-breaker.

#### Customer segment results

| Customer segment | Customers | % customers | Gross order value (R$) | % GMV | Avg. customer spend (R$) | Avg. order value (R$) | Avg. orders/customer | Avg. recency (days) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| At-Risk Big Spenders | 16,383 | 17.25% | 6,381,167 | 40.55% | 389.50 | 389.50 | 1.000 | 305 |
| Lost One-Timers | 35,302 | 37.17% | 3,120,366 | 19.83% | 88.39 | 88.39 | 1.000 | 371 |
| New High-Value | 11,457 | 12.06% | 3,053,108 | 19.40% | 266.48 | 266.48 | 1.000 | 64 |
| One-Time, Cooling | 17,475 | 18.40% | 1,565,407 | 9.95% | 89.58 | 89.58 | 1.000 | 173 |
| New Customers | 11,479 | 12.09% | 725,264 | 4.61% | 63.18 | 63.18 | 1.000 | 62 |
| Loyal / Active Repeaters | 1,579 | 1.66% | 496,325 | 3.15% | 314.33 | 146.54 | 2.145 | 118 |
| Lapsed Repeaters | 1,308 | 1.38% | 393,890 | 2.50% | 301.14 | 145.03 | 2.076 | 359 |
| **Total** | **94,983** | **100.00%** | **15,735,527** | **100.00%** | | | | |

![RFM segment customer share compared with share of gross order value](images/rfm_segments.svg)

Average customer spend is the mean total gross order value per customer. Average order value is total gross order value divided by total orders; the two measures differ for repeater segments. Percentage shares may differ slightly from 100% when the displayed segment rows are added because each share is rounded to two decimal places.

#### RFM quartile validation

**Recency score** (higher score = more recent purchase):

| R score | Customers | Recency range (days) |
|---:|---:|---:|
| 1 | 23,746 | 353–730 |
| 2 | 23,746 | 225–353 |
| 3 | 23,746 | 120–225 |
| 4 | 23,745 | 1–120 |

**Monetary score** (higher score = higher spend):

| M score | Customers | Monetary range |
|---:|---:|---:|
| 1 | 23,746 | R$9.59–R$63.10 |
| 2 | 23,746 | R$63.10–R$107.90 |
| 3 | 23,746 | R$107.90–R$182.93 |
| 4 | 23,745 | R$182.94–R$13,664.08 |

Quartile sizes are balanced. Equal boundary values can appear in adjacent quartiles because tied observations are split deterministically by customer ID.

#### Interpretation

- **At-Risk Big Spenders** are one-time buyers selected using the top monetary score. They contribute 40.55% of GMV while representing 17.25% of customers. This high revenue share is partly by construction, not an independent discovery. Their average recency is 305 days.
- **Lost One-Timers** are the largest segment (37.17% of customers), with average recency of 371 days and average customer spend of R$88.39.
- **New High-Value** customers contribute 19.40% of GMV from 12.06% of customers. “New” is an RFM rule label based on recency and monetary score, not a verified acquisition-date classification.
- **Loyal / Active Repeaters** and **Lapsed Repeaters** together contain 2,887 customers, matching the all-customer any-gap repeat count.
- “At-risk”, “lost”, “new”, and “loyal” are descriptive rule-based segment labels. They are not predicted churn states.

---

### 3. First-Order Delivery Experience and Retention

The late-delivery flag compares calendar dates, not full timestamps. This matters because all 99,441 estimated-delivery timestamps in the raw data are midnight values.

| First-order delivery | Customers with known flag | Returners within 180 days | Return rate | Wilson 95% CI |
|---|---:|---:|---:|---:|
| Not late | 52,864 | 1,681 | **3.18%** | 3.03%–3.33% |
| Late | 4,069 | 111 | **2.73%** | 2.27%–3.27% |

The not-late minus late difference is **+0.45 percentage points**, with an approximate 95% confidence interval of **−0.07 to +0.97 percentage points** and a z-score of **1.70**. Since the difference interval includes zero, this comparison does not establish a statistically clear difference at the conventional 5% level.

The two delivery groups contain 56,933 customers. The remaining **1,160 mature customers have a NULL first-order delivery flag** and are included in the overall mature baseline but excluded from this group comparison.

**Interpretation:** the observed rate is higher for the not-late group, but the uncertainty interval includes no difference. This is an observational comparison and does not show that delivery timing causes repeat purchasing.

---

### 4. First-Order Review Score and Retention

| First-order review score | Customers with a score | Returners within 180 days | Return rate | Wilson 95% CI |
|---:|---:|---:|---:|---:|
| 1 | 6,580 | 214 | 3.25% | 2.85%–3.71% |
| 2 | 1,903 | 54 | 2.84% | 2.18%–3.68% |
| 3 | 5,035 | 167 | **3.32%** | 2.86%–3.85% |
| 4 | 11,412 | 318 | 2.79% | 2.50%–3.10% |
| 5 | 32,688 | 1,066 | 3.26% | 3.07%–3.46% |
| **Total with review score** | **57,618** | **1,819** | | |

Of the 58,093 mature customers, **475 have no selected first-order review score**; 13 of the 1,832 baseline returners are in that missing-score group.

The relationship is not monotonic: the 3-star group has the highest observed return rate (3.32%), while the 4-star group has the lowest (2.79%). The group intervals overlap substantially. These descriptive results do not show that a higher review score leads to more repeat purchasing.

---

### 5. First-Order Product Category and Retention

The analysis assigns each customer the primary category of their first eligible order (the category of the highest-priced item). It includes categories with at least 300 mature customers.

**24 categories and 53,672 customers** met the threshold. The category-versus-rest comparison reports a Newcombe-Wilson difference interval and a conservative z-score screen. Four categories passed the higher-than-rest screen and one passed the lower-than-rest screen.

| First-order category | Customers | Returners | Return rate | Difference vs rest (pp) | z-score vs rest | Conservative screen |
|---|---:|---:|---:|---:|---:|---|
| fashion_bags_accessories | 1,196 | 66 | **5.52%** | +2.41 | 4.729 | Higher |
| bed_bath_table | 5,562 | 284 | **5.11%** | +2.16 | 8.762 | Higher |
| furniture_decor | 3,905 | 185 | **4.74%** | +1.70 | 5.864 | Higher |
| sports_leisure | 4,718 | 191 | **4.05%** | +0.97 | 3.669 | Higher |
| cool_stuff | 2,667 | 35 | **1.31%** | −1.93 | −5.570 | Lower |

![First-order category return rates for the five categories passing the conservative category-versus-rest screen](images/category_return_rate.svg)

The remaining 19 categories were not flagged by the conservative screen. Some have ordinary 95% category-versus-rest intervals that exclude zero, but they did not pass the stricter screen.

The z-score threshold of 3.10 is an approximate family-wise screen for up to 24 comparisons. It is not an exact adjusted p-value. These are exploratory, univariate associations and may be confounded by first-order value, customer mix, geography, and cohort timing.

The 24 qualifying categories account for 53,672 of the 58,093 mature customers; **4,421 customers are outside this category table** because their category group did not meet the reporting threshold.

---

### 6. State and Retention

The state comparison includes groups with at least 500 mature customers. It reports 14 state groups, covering **55,190 customers and 1,750 returners**.

| State code | Customers | Returners | 180-day return rate | Wilson 95% CI |
|---|---:|---:|---:|---:|
| MT | 563 | 20 | **3.55%** | 2.31%–5.42% |
| DF | 1,205 | 42 | 3.49% | 2.59%–4.68% |
| SP | 23,006 | 781 | 3.39% | 3.17%–3.64% |
| RJ | 7,900 | 258 | 3.27% | 2.90%–3.68% |
| ES | 1,234 | 40 | 3.24% | 2.39%–4.38% |
| RS | 3,361 | 107 | 3.18% | 2.64%–3.83% |
| GO | 1,241 | 39 | 3.14% | 2.31%–4.27% |
| MG | 6,981 | 209 | 2.99% | 2.62%–3.42% |
| PR | 2,954 | 87 | 2.95% | 2.39%–3.62% |
| BA | 2,008 | 58 | 2.89% | 2.24%–3.72% |
| PA | 636 | 17 | 2.67% | 1.68%–4.24% |
| PE | 990 | 26 | 2.63% | 1.80%–3.82% |
| SC | 2,270 | 51 | 2.25% | 1.71%–2.94% |
| CE | 841 | 15 | **1.78%** | 1.08%–2.92% |

#### State versus all other reported states

The updated query compares each qualifying state with all remaining states combined, using a Newcombe-Wilson confidence interval for the difference.

| State | Return rate | Difference vs. rest (percentage points) | 95% CI for difference | z-score | Nominal 95% result |
|---|---:|---:|---:|---:|---|
| SP | 3.39% | **+0.40** | +0.11 to +0.70 | 2.694 | Higher than rest |
| SC | 2.25% | **−0.94** | −1.50 to −0.23 | −2.522 | Lower than rest |
| CE | 1.78% | **−1.39** | −2.11 to −0.24 | −2.290 | Lower than rest |

The other 11 state comparisons were not distinguishable from the remaining states at the nominal 95% interval level. **None of the 14 comparisons passed the conservative absolute z-score ≥ 3.10 screen.** The three nominal signals should therefore not be presented as robust after the conservative multiple-comparison screen.

MT has the highest displayed rate (3.55%), but its difference from the remaining states is not distinguishable. SP has the largest customer base and the largest number of observed returners among the displayed states. CE has the lowest displayed rate. These are observational differences, not evidence that geography causes retention. Customers in state groups below the 500-customer threshold are not displayed.

---

### 7. First-Order Value and Retention

Mature customers were divided into four quartiles by first-order gross order value. The quartiles use customer ID as a deterministic tie-breaker.

| Quartile | First-order value range | Customers | Returners | 180-day return rate | Wilson 95% CI |
|---:|---:|---:|---:|---:|---:|
| Q1 (Lowest) | R$10.07–R$61.64 | 14,524 | 489 | **3.37%** | 3.09%–3.67% |
| Q2 | R$61.64–R$104.19 | 14,523 | 474 | 3.26% | 2.99%–3.57% |
| Q3 | R$104.19–R$175.32 | 14,523 | 440 | 3.03% | 2.76%–3.32% |
| Q4 (Highest) | R$175.32–R$13,664.08 | 14,523 | 429 | **2.95%** | 2.69%–3.24% |

The direct Q1-minus-Q4 comparison is **+0.41 percentage points**, with an approximate 95% confidence interval of **+0.01 to +0.82 percentage points** and a z-score of **2.01**.

The interval narrowly excludes zero. This is a small, borderline, unadjusted comparison; it should not be presented as strong evidence or a causal effect. The quartile pattern is descriptive and does not establish that spending less on a first order causes customers to return more often.

![Updated delivery, first-review and first-order-value comparisons with within-group Wilson intervals](images/retention_drivers.svg)

---

### 8. Payment Type and Retention

The primary payment type for the first order is selected as the payment record with the largest payment value, with deterministic tie-breakers. All **58,093 mature customers** are retained through a LEFT JOIN. Payment groups with at least 200 customers are reported normally; smaller groups remain visible with a threshold flag.

| Primary first-order payment group | Customers | Returners | 180-day return rate | Wilson 95% CI | Reporting status |
|---|---:|---:|---:|---:|---|
| Voucher | 1,888 | 71 | **3.76%** | 2.99%–4.72% | Reported |
| Boleto | 12,149 | 381 | 3.14% | 2.84%–3.46% | Reported |
| Credit card | 43,456 | 1,364 | 3.14% | 2.98%–3.31% | Reported |
| Debit card | 599 | 16 | 2.67% | 1.65%–4.29% | Reported |
| No payment record | 1 | 0 | 0.00% | 0.00%–79.35% | Below 200-customer threshold |
| **Total** | **58,093** | **1,832** | **3.15%** | | |

Voucher has the highest observed rate and debit card the lowest, but the sample sizes differ considerably. No pairwise payment-method significance tests were run, so the differences remain descriptive. The single customer with no payment record is retained and is not assigned to a payment type. The output contained no separate NULL payment-type group.

---

### 9. Common 180-Day Customer Value by First-Order Category

This analysis uses mature customers with a complete 180-day follow-up window. It separates first-order gross order value from subsequent gross order value and reports both the any-gap and at-least-24-hour repeat-revenue definitions. Average repeat revenue is averaged across **all customers in the category**, including customers with no repeat revenue.

The output includes **24 categories and 53,672 customers** (categories with at least 300 mature customers).

| First-order category | Customers | Avg. first-order value | Avg. any-gap repeat revenue/customer | Avg. 24h+ repeat revenue/customer | Avg. 180-day value (any-gap) | Avg. 180-day value (24h+) | 24h+ repeat share of value |
|---|---:|---:|---:|---:|---:|---:|---:|
| small_appliances | 383 | R$335.99 | R$10.53 | R$2.48 | R$346.52 | **R$338.47** | 0.7% |
| musical_instruments | 336 | R$336.68 | R$1.02 | R$0.69 | R$337.70 | **R$337.37** | 0.2% |
| office_furniture | 825 | R$262.49 | R$5.82 | R$3.01 | R$268.31 | **R$265.50** | 1.1% |
| watches_gifts | 2,761 | R$247.77 | R$4.36 | R$4.01 | R$252.12 | **R$251.77** | 1.6% |
| cool_stuff | 2,667 | R$195.38 | R$2.17 | R$1.65 | R$197.55 | **R$197.03** | 0.8% |
| fashion_bags_accessories | 1,196 | R$96.92 | R$7.55 | R$5.22 | R$104.47 | R$102.13 | **5.1%** |
| bed_bath_table | 5,562 | R$130.72 | R$8.07 | R$4.37 | R$138.79 | R$135.09 | 3.2% |

![Average first-order and 180-day customer value for selected categories](images/customer_value_180d.svg)

Small appliances has the highest average 180-day value under both definitions in this output: **R$346.52** under any-gap repeat revenue and **R$338.47** under the 24h+ definition. Musical instruments is close behind at R$337.70 and R$337.37, respectively. Both groups are close to the 300-customer reporting threshold, so their averages should be treated as descriptive rather than stable category benchmarks.

Fashion bags & accessories has the highest 24h+ repeat share of 180-day value in this output (**5.1%**) and the highest average 24h+ repeat revenue/customer among the displayed rows (R$5.22), despite a much lower average first-order value than the top-value categories. This illustrates why initial purchase size and repeat-purchase contribution should be examined separately.

---

### 10. Observed Customer Revenue to Date

Step 9B measures each customer's gross order value accumulated over all eligible orders observed in the dataset. It is historical observed revenue, not predictive lifetime value, and is not maturity-adjusted.

The output includes **32 categories and 90,195 customers** (categories with at least 300 customers).

| First-order category | Customers | Avg. customer revenue to date | Avg. first-order value | Avg. orders to date |
|---|---:|---:|---:|---:|
| musical_instruments | 606 | **R$338.37** | R$336.54 | 1.018 |
| small_appliances | 607 | **R$333.57** | R$326.02 | 1.023 |
| office_furniture | 1,243 | **R$276.57** | R$271.17 | 1.022 |
| watches_gifts | 5,425 | **R$238.07** | R$233.39 | 1.024 |
| construction_tools_construction | 711 | **R$229.40** | R$224.24 | 1.023 |
| home_appliances | 688 | R$137.87 | R$128.85 | **1.105** |
| fashion_bags_accessories | 1,727 | R$106.42 | R$98.88 | 1.070 |
| electronics | 2,484 | R$82.66 | R$80.40 | 1.017 |

The first five rows show the highest average observed customer revenue among the reported categories. Home appliances has the highest average observed order count per customer in this output (1.105), while fashion bags & accessories averages 1.070.

Older customers and cohorts have had more time to accumulate purchases. Use the common 180-day output for like-for-like customer-value comparisons; do not call this all-time measure predictive CLV or LTV.

---

### 11. Sensitivity and Illustrative Reactivation Scenario

#### Sensitivity to the repeat definition

| Customer group | Customers | Any-gap 180-day return rate | 24h+ 180-day return rate |
|---|---:|---:|---:|
| Mature 180-day cohort | 58,093 | **3.15%** | **1.95%** |
| First order not late | 52,864 | 3.18% | 1.98% |
| First order late | 4,069 | 2.73% | 1.57% |

The stricter definition lowers the measured rate in every group. The delivery-group difference is similar under both definitions, but this sensitivity table is descriptive and does not add a separate significance test for the 24-hour rates.

#### Illustrative reactivation scenario: At-Risk Big Spenders

The scenario applies hypothetical 1%, 3%, and 5% reactivation rates to the **13,085 mature customers** classified as At-Risk Big Spenders. The main benchmark is **R$161.28**, the average 180-day repeat-order value among all mature customers who returned under the 24-hour definition.

A second benchmark of **R$222.41** is calculated among 24h+ returners whose first-order value falls in the deterministic **Q4 (top) first-order-value quartile**. This is a sensitivity benchmark only; it is not a forecast that At-Risk Big Spenders will behave like that subgroup.

| Assumed reactivation rate | Illustrative incremental returners | Main benchmark per returner | Gross order value: main benchmark | Q4 sensitivity benchmark per returner | Gross order value: Q4 sensitivity |
|---:|---:|---:|---:|---:|---:|
| 1% | 131 | R$161.28 | **R$21,128.25** | R$222.41 | **R$29,135.18** |
| 3% | 393 | R$161.28 | **R$63,384.75** | R$222.41 | **R$87,405.54** |
| 5% | 655 | R$161.28 | **R$105,641.25** | R$222.41 | **R$145,675.90** |

The SQL uses CEIL() to convert scenario percentages into whole illustrative returners. The displayed benchmark values are rounded to two decimals, while scenario totals use the underlying unrounded averages; multiplying the displayed rounded benchmark by the displayed returner count may therefore differ slightly from the scenario total.

These are scenario calculations, not forecasts. They do not account for campaign costs, profit margin, actual treatment response, cannibalisation, or causal campaign effects. They must not be described as profit, ROI, or expected realised revenue.

---

## Overall Business Takeaways

1. **One-time purchasing is the main retention challenge.** Only 3.04% of the full eligible customer population had a later eligible order; the 2.15% 24h+ any-later-order rate remains a sensitivity measure, not the primary KPI.
2. **Second-order timing depends on the observation window.** Across all observed repeat customers, median time to second order was 28.1 days (mean 80.8). In the common 180-day mature cohort, 1,832 customers placed a second order within the window; their median gap was 12.3 days (mean 41.4).
3. **At-Risk Big Spenders merit careful investigation.** They represent 17.25% of customers and 40.55% of GMV, but the high revenue share is partly built into how the segment is defined.
4. **Delivery differences are not conclusive.** The observed 0.45 percentage-point gap has a confidence interval that includes zero.
5. **Review score does not show a simple linear relationship with repeat purchasing.** The 3-star group has the highest observed rate, while the 4-star group has the lowest.
6. **First-order category shows the clearest screened differences in this analysis.** Four categories are flagged higher and one lower than the rest under the conservative exploratory screen. These associations are not causal.
7. **State differences are modest and do not pass the conservative screen.** SP is nominally higher than the remaining states, while SC and CE are nominally lower; none of the 14 state comparisons passed the absolute z-score ≥ 3.10 threshold.
8. **First-order spending is not a simple loyalty proxy.** Q1 has a slightly higher observed return rate than Q4, but the difference is small and borderline.
9. **Customer-value comparisons need a common window.** Fashion bags & accessories has the highest 24h+ repeat share of common-window value among the reported categories (5.1%), while small appliances has the highest average 180-day value.
10. **Scenario sizing is not campaign ROI.** The main and top-value Q4 reactivation scenarios are illustrative gross order-value calculations only.

The practical opportunity is to understand why one-time buyers do not return, then evaluate retention initiatives against measured repeat orders and repeat gross order value.

---

## Methodological Considerations and Limitations

- **Eligible-order population:** the staging model excludes canceled/unavailable or missing-status orders, missing purchase timestamps, orders without line items, and orders without a matched customer. It is not a delivered-orders-only population.
- **Right-censoring:** the 180-day retention-driver, Section 3D-3 second-order timing, and common-window customer-value analyses include only customers whose first eligible order is at least 180 days before the latest purchase timestamp. In Section 3D-3, the average and median gap are conditional on customers who placed a second order within the 180-day window; this is not a survival analysis.
- **Different denominators:** counts vary across tables because review, delivery, payment, state, and category fields may be missing or because minimum reporting thresholds apply. The README states each denominator where the output supports it.
- **Monthly cohort activity:** the cohort measure is activity during a specific calendar month after acquisition, not cumulative retention or a rolling “returned at any time” measure.
- **Repeat definition:** the 24-hour threshold is a sensitivity rule. Timestamps alone cannot establish whether orders placed close together represent split carts or distinct purchase occasions.
- **First-order category:** one category is assigned per order using the highest-priced item. Multi-category orders are therefore simplified.
- **Category screening:** the z ≥ 3.10 rule is an approximate family-wise screen for up to 24 comparisons, not an exact adjusted p-value. Category analyses are univariate and exploratory.
- **State comparisons:** each qualifying state is compared with all remaining states combined using an approximate Newcombe-Wilson interval and z-score. The absolute z-score ≥ 3.10 rule is a conservative approximate family-wise screen; none of the 14 state comparisons passed it. The nominal 95% signals are exploratory.
- **Payment comparisons:** observed rates and Wilson intervals are descriptive. No pairwise adjusted tests were run. The query distinguishes a missing payment record from a payment row with a NULL payment type; only one customer had no payment record in the latest output.
- **First-order value comparison:** the Q1/Q4 difference is an approximate unadjusted test. The confidence interval narrowly excludes zero; this is not strong or causal evidence.
- **Confounding:** category, order value, state, delivery, review score, and cohort timing may be related. A multivariable model would be a natural next step.
- **RFM labels:** rule-based descriptive segments, not a predictive churn model. The “New” label is based on the RFM score rules and does not verify acquisition status.
- **Customer value:** the preferred comparison uses a common 180-day window. Revenue to date is historical and not maturity-adjusted.
- **Gross order value:** item price plus freight is not Olist net revenue, contribution margin, or profit.
- **No acquisition channel:** the core data does not support reliable acquisition-channel analysis or marketing ROI claims.
- **Scenario assumptions:** reactivation percentages are hypothetical and the resulting amounts are gross order-value illustrations, not forecasts or campaign returns. The Q4 sensitivity benchmark is the observed average 24h+ repeat revenue among returners in the top first-order-value quartile; applying it to the At-Risk segment does not establish that segment's expected value.

---

## SQL Concepts Demonstrated

- Multi-table joins and aggregation
- Common Table Expressions (CTEs)
- Window functions: `ROW_NUMBER()`, `LEAD()`, and `NTILE()`
- Customer-level vs. order-level analytical grain
- Conditional aggregation and filtered aggregates
- Date and interval calculations
- Cohort analysis and customer repeat-purchase analysis
- RFM segmentation with deterministic tie-breaking
- Views and materialized views
- Data-quality checks, raw-to-staging reconciliation, and `DO`-block assertions
- Reusable Wilson confidence-interval functions
- Category-versus-rest comparisons and confidence intervals
- Common-window customer-value analysis and scenario sizing

---

## Repository Structure

- `00_setup_schema.sql`: create the raw schema and source tables
- `01_data_quality_checks.sql`: inspect source data quality
- `02_build_clean_layer.sql`: build staging views and materialized views
- `03_cohort_retention.sql`: customer cohorts, repeat purchasing, and time to second order
- `04_rfm_segmentation.sql`: RFM scores, segments, and segment summary
- `05_retention_drivers_and_clv.sql`: 180-day outcomes, retention associations, customer value, and scenario sizing
- `images/`: refreshed SVG charts for RFM, cohort retention, category screening, retention drivers, and common-window customer value
- `README.md`: project documentation and latest executed findings

---

## How to Run

1. Create a PostgreSQL database named `olist_analytics`.
2. Run `00_setup_schema.sql` to create the raw schema and source tables.
3. Import the seven Olist CSV files into their corresponding raw tables.
4. Run `01_data_quality_checks.sql` and inspect the diagnostic outputs before transformation.
5. Run `02_build_clean_layer.sql`.
6. Run `03_cohort_retention.sql`.
7. Run `04_rfm_segmentation.sql`.
8. Run `05_retention_drivers_and_clv.sql`.

**Important execution notes**

- Run the scripts in numerical order; later scripts depend on objects created earlier.
- **Step 02 drops and recreates the entire `stg` schema using CASCADE.** This removes objects inside `stg`, but does not drop the `raw` schema or its source tables. Keep unrelated work out of `stg`.
- Steps 01, 03, 04, and 05 contain multiple SELECT statements. In pgAdmin, the final Data Output grid may show only the last executed SELECT. To export every result used in this README, execute the relevant result query or section separately.
- Step 05 creates the helper functions `stg.wilson_low` and `stg.wilson_high`, then builds `stg.first_order_outcomes` for customers with a complete 180-day follow-up window.
- If the raw tables are already loaded, do not rerun the initial setup/import steps just to refresh the analytical models.

---

## Conclusion

This project demonstrates how PostgreSQL can transform raw marketplace data into reproducible customer-level analysis. It moves beyond total sales and order counts to examine customer identity, data quality, cohort activity, repeat purchasing, RFM segments, first-order experience, and common-window customer value, while documenting uncertainty and avoiding causal or ROI claims that the dataset cannot support.
