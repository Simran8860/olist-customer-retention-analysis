# Olist E-Commerce Analytics - SQL, Customer Intelligence & Power BI

An end-to-end analytics portfolio project using the Olist Brazilian E-Commerce Public Dataset. This repository brings together two complementary workstreams: PostgreSQL customer/retention analytics and a Power BI business performance dashboard.

## Project at a glance

| Workstream | Focus | Tools |
|---|---|---|
| [01 - Customer analytics (SQL)](#01--customer-analytics--postgresql) | Data quality, clean analytical layer, cohorts, repeat purchase, RFM, customer value and retention drivers | PostgreSQL 16, SQL |
| [02 - Business performance dashboard (Power BI)](#02--business-performance-dashboard--power-bi) | Revenue, sales composition, freight economics, delivery reliability and review performance | Power BI, Power Query, DAX |

## Business context

Olist is a Brazilian online marketplace. Its public dataset contains separate records for orders, customers, order items, payments, reviews, products and sellers. The two workstreams use the same underlying marketplace dataset to answer different business questions: how the marketplace performs operationally, and what customer purchasing/retention patterns can be observed.

**Dataset:** [Olist Brazilian E-Commerce Public Dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce). Raw source CSVs are not committed here; obtain them from Kaggle and follow the instructions in the relevant workstream.

## 01 - Customer analytics | PostgreSQL

The SQL workstream builds a reproducible customer-level analytical layer and investigates repeat purchasing, cohort activity, RFM segments, first-order associations and observed 180-day customer value.

**Start with these scripts, in order:**

1. [00_setup_schema.sql](00_setup_schema.sql) - raw schema and source-table structure.
2. [01_data_quality_checks.sql](01_data_quality_checks.sql) - profiling, integrity checks and reconciliation.
3. [02_build_clean_layer.sql](02_build_clean_layer.sql) - staging views/materialized views and analytical grain.
4. [03_cohort_retention.sql](03_cohort_retention.sql) - monthly cohorts, repeat purchase and time to second order.
5. [04_rfm_segmentation.sql](04_rfm_segmentation.sql) - recency, frequency, monetary scoring and segments.
6. [05_retention_drivers_and_clv.sql](05_retention_drivers_and_clv.sql) - 180-day outcomes, driver comparisons and scenario sizing.

### Selected customer analytics results

- **2,887 of 94,983 customers (3.04%)** placed a later eligible order under the primary any-gap repeat definition.
- **1,832 of 58,093 mature customers (3.15%)** returned within 180 days.
- Raw orders reconciled to the staged population with a reconciliation difference of **zero**.
- RFM analysis identified an At-Risk Big Spenders segment; its revenue share is partly by construction because the segment uses a high monetary score.

These are observational results. Customer value is observed gross order value, not predictive lifetime value; scenario sizing is not a forecast or ROI claim.

### SQL visual outputs

- [Cohort retention heatmap](images/cohort_retention_heatmap.svg)
- [RFM segments](images/rfm_segments.svg)
- [Retention drivers](images/retention_drivers.svg)
- [Category return rates](images/category_return_rate.svg)
- [180-day customer value](images/customer_value_180d.svg)

## 02 - Business performance dashboard | Power BI

The Power BI workstream transforms nine relational source files into a star-schema-oriented semantic model with four fact tables, four dimensions, a delivery-status lookup and a dedicated measure table. The report includes an introduction page and three analytical pages.

**Dashboard sections:**
- Executive overview - revenue, orders, average order value, reviews, payment mix and state/category contribution.
- Sales and performance - installment distribution, freight cost and category economics.
- Delivery performance - on-time/late delivery, geographic and category risk, delay and review comparisons.

### Dashboard preview

| Introduction | Executive overview |
|---|---|
| ![Introduction](PowerBI_Dashboard/introduction.png) | ![Executive overview](PowerBI_Dashboard/executive-overview.png) |

| Sales and performance | Delivery performance |
|---|---|
| ![Sales performance](PowerBI_Dashboard/sales-performance.png) | ![Delivery performance](PowerBI_Dashboard/delivery-performance.png) |

[Read the Power BI model, transformations, DAX measures and dashboard documentation](PowerBI_Dashboard/README.md).

The original PBIX is not included because it exceeds GitHub's standard file-size limit. Dashboard screenshots and the published interactive report link are documented in the Power BI README. Access to the live report may depend on Power BI/Fabric permissions.

## Repository structure

```text
olist-ecommerce-analytics/
├── README.md
├── 00_setup_schema.sql
├── 01_data_quality_checks.sql
├── 02_build_clean_layer.sql
├── 03_cohort_retention.sql
├── 04_rfm_segmentation.sql
├── 05_retention_drivers_and_clv.sql
├── images/
│   ├── category_return_rate.svg
│   ├── cohort_retention_heatmap.svg
│   ├── customer_value_180d.svg
│   ├── retention_drivers.svg
│   └── rfm_segments.svg
└── PowerBI_Dashboard/
    ├── README.md
    ├── introduction.png
    ├── executive-overview.png
    ├── sales-performance.png
    └── delivery-performance.png
```

## Methodological notes

- The SQL and Power BI workstreams retain their distinct analytical grains; order-level, order-item-level, payment and review data should not be flattened indiscriminately.
- The Power BI dashboard reports sales/revenue metrics from item-level data and uses distinct order counts where appropriate.
- The SQL retention analysis uses `customer_unique_id` as customer identity and documents its order eligibility rules.
- Retention-driver comparisons are associations, not causal effects. No acquisition-channel attribution or marketing ROI is claimed because the dataset does not provide reliable channel data.

## Tech stack

PostgreSQL 16 · SQL · CTEs · Window Functions · Views/Materialized Views · Power BI · Power Query (M) · DAX · Data Modelling

## About

Built to demonstrate the full analytics workflow: understanding source data, validating quality, defining the right grain, modelling data, writing analytical SQL, creating business-facing measures and communicating findings through dashboards.

**Connect:** [LinkedIn](https://www.linkedin.com/in/simran-tyagi19/) · [Portfolio](https://simrantyagi19.github.io/)
