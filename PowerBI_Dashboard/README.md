# Olist E-Commerce Performance Dashboard - Power BI

### Overview

An end-to-end Power BI reporting solution built on the Olist Brazilian E-Commerce dataset, covering data modelling, ETL, DAX measure design, and a four-page report consisting of an introduction page and three analytical pages focused on revenue, sales performance, and delivery reliability.

Nine relational source files were transformed into a structured analytical model with four fact tables, four dimension tables, a delivery-status lookup, and a dedicated measure table for DAX organization.

---

## Business Problem

Olist operates as a multi-seller marketplace connecting small businesses across Brazil to major e-commerce channels. Order, payment, delivery, and review data are captured across separate operational datasets, making it difficult to evaluate revenue, logistics performance, and customer satisfaction from a single analytical view.

This project builds a structured semantic model and interactive Power BI report that brings these areas together - from overall revenue performance to delivery reliability by state and product category.

---

## Objectives

- Consolidate order, customer, product, seller, payment, and review data into a single analytical model
- Track revenue performance by month, state, and product category
- Quantify freight cost as a share of revenue by category
- Measure on-time delivery performance and delivery delays
- Analyze the relationship between delivery performance and review scores
- Identify states and categories with higher delivery risk

---

## Dataset

The [Olist Brazilian E-Commerce Public Dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) is a real, anonymized dataset covering orders placed on the Olist Store from **September 2016 to October 2018**.

All monetary values in the source dataset are recorded in **Brazilian Real (BRL)**.

| Attribute | Detail |
|---|---|
| Source | Kaggle - Olist Brazilian E-Commerce Public Dataset |
| Raw source files | 9 relational CSV files |
| Time period | Sep 2016 – Oct 2018 |
| Currency | BRL (R$) |
| Report grain | Order item |
| Geography | Brazil - state and city level |

### Model Tables

| Table | Type | Row Count | Description |
|---|---|---:|---|
| `fact_orders` | Fact | 99,441 | Order status, purchase/delivery dates, estimated delivery date, delivery days, and late-delivery flag |
| `fact_order_items` | Fact | 112,650 | Product, seller, price, freight cost, and total sales at order-item level |
| `fact_payments` | Fact | 103,886 | Payment type, installment count, and payment value |
| `fact_reviews` | Fact | 99,224 | Review score and review date |
| `dim_customers` | Dimension | 99,441 | Customer ID, unique customer ID, city, and state |
| `dim_products` | Dimension | 32,951 | Product ID and product category |
| `dim_sellers` | Dimension | 3,095 | Seller ID, city, and state |
| `dim_date` | Dimension | 714 | Generated calendar table |
| `Delivery Status` | Lookup | - | Disconnected table used for On-Time / Late analysis |
| `Measure` | Measure Table | - | Disconnected table used to organize DAX measures |

---

## Data Model

A **star-schema-oriented analytical model** was created instead of directly analysing the normalized source structure. The transactional datasets were retained at their appropriate grain to avoid unnecessary duplication and aggregation issues.

`fact_orders` acts as the central order-level table. It connects to `fact_order_items`, `fact_payments`, and `fact_reviews` through `Order ID`.

`dim_date` and `dim_customers` provide order-level filtering, while `dim_products` and `dim_sellers` connect through `fact_order_items`.

A dedicated disconnected `Measure` table is used to organize the report's DAX measures.

### Relationship Design

The model uses **single-direction, one-to-many relationships** to maintain predictable filter propagation and avoid ambiguous relationship paths.

| From | To | Key |
|---|---|---|
| `dim_customers` | `fact_orders` | Customer ID |
| `dim_date` | `fact_orders` | Date / Purchase Date |
| `fact_orders` | `fact_order_items` | Order ID |
| `fact_orders` | `fact_payments` | Order ID |
| `fact_orders` | `fact_reviews` | Order ID |
| `dim_products` | `fact_order_items` | Product ID |
| `dim_sellers` | `fact_order_items` | Seller ID |

No bidirectional or many-to-many relationships are used in the analytical model.

### Model Structure

```text
                       dim_customers
                             │
                             │ Customer ID
                             ▼
                         fact_orders
                             │
              ┌──────────────┼──────────────┐
              │              │              │
           Order ID       Order ID        Order ID
              │              │              │
              ▼              ▼              ▼
     fact_order_items  fact_payments   fact_reviews
              │
        ┌─────┴─────┐
        │           │
        ▼           ▼
 dim_products   dim_sellers

        dim_date
           │
           │ Date
           ▼
      fact_orders
```

### Supporting Tables

```text
Delivery Status
      │
      └── Disconnected lookup used for delivery-status analysis

Measure
      │
      └── Disconnected table used to organize DAX measures
```

---

## ETL Process

### Data Cleaning

- Removed records with missing or unusable key fields where required for the analytical model
- Preserved meaningful nulls in delivery and review fields rather than replacing them with artificial values
- Retained original order statuses so business-level filtering could be handled in the report layer
- Standardized data types for dates, numeric fields, and monetary values

### Power Query Transformations

- Loaded the nine source CSV files
- Separated transactional data into appropriate fact tables
- Selected only required columns for analytical dimensions
- Derived delivery-related fields including `Delivery Days` and `Late Delivery`
- Translated product category names using the supplied category translation dataset
- Applied explicit data types before loading the model

### Data Modelling

- Built a structured analytical model using fact and dimension tables
- Created relationships based on business keys
- Used single-direction filtering
- Added a dedicated date table
- Added a disconnected `Delivery Status` table for delivery-status analysis
- Added a disconnected `Measure` table to organize DAX measures

### Date Table

The report uses a dedicated `dim_date` table generated in DAX:

```dax
dim_date =
CALENDAR (
    MIN ( fact_orders[Purchase Date] ),
    MAX ( fact_orders[Purchase Date] )
)
```

The date table supports month, year, and other time-based analysis throughout the report.

---

## Dashboard Pages

The report contains an **Introduction page** followed by three analytical pages.

### 1. Introduction

| | |
|---|---|
| **Purpose** | Provide context and navigation for the analytical sections |
| **Focus** | Revenue, sales performance, and delivery performance |
| **Content** | Overview of the purpose of each report section |

### 2. Executive Overview

| | |
|---|---|
| **Purpose** | Provide a high-level view of overall e-commerce performance |
| **Business questions** | How is revenue performing? Which states and categories contribute most? What payment methods are used? |
| **KPIs** | Total Revenue, Total Orders, Avg Order Value, Avg Review Score, On-Time Delivery % |
| **Visuals** | KPI cards, monthly revenue trend, payment-type donut chart, Top 10 States by Revenue, Top 10 Categories by Revenue |

### 3. Sales and Performance

| | |
|---|---|
| **Purpose** | Analyze sales composition and freight economics |
| **Business questions** | How are installments distributed? Which categories have higher freight costs relative to revenue? What categories contribute the most revenue and items sold? |
| **KPIs** | Freight % of Revenue, Avg Installments, Total Freight Cost, Total Items Sold |
| **Visuals** | Orders by Number of Installments, Top 10 Categories by Freight % of Revenue, Category Performance table |

### 4. Delivery Performance

| | |
|---|---|
| **Purpose** | Evaluate fulfillment reliability and delivery risk |
| **Business questions** | What percentage of orders are delivered late? Which categories and states have higher late-delivery rates? How do review scores differ by delivery status? |
| **KPIs** | Late Delivery %, On-Time Delivery %, Avg Delay Days, Average Rating |
| **Visuals** | Categories with Highest Late Delivery Rate, States with Highest Late Delivery Rate, Late Delivery Rate Trend, Monthly Late Orders Count, Average Rating by Delivery Status |

---

## DAX Measures

Core measures are stored in the disconnected `Measure` table. The report uses explicit DAX measures to control aggregation, filter context, ratios, and business-specific calculations.

### Total Revenue

```dax
Total Revenue =
SUM ( fact_order_items[Total Sales] )
```

Calculates total sales revenue from the order-item fact table.

### Total Orders

```dax
Total Orders =
DISTINCTCOUNT ( fact_orders[Order ID] )
```

Counts unique orders rather than order-item rows, preventing multi-item orders from being counted multiple times.

### Average Order Value

```dax
Avg Order Value =
DIVIDE ( [Total Revenue], [Total Orders], 0 )
```

Calculates average revenue generated per order while safely handling a zero-order context.

### On-Time Delivery %

```dax
On-Time Delivery % =
DIVIDE (
    CALCULATE (
        [Total Orders],
        fact_orders[Late Delivery] = FALSE
    ),
    [Total Orders]
)
```

Calculates the proportion of orders that were not flagged as late.

### Average Delay Days

```dax
Avg Delay Days (Late) =
CALCULATE (
    AVERAGE ( fact_orders[Delivery Days] ),
    fact_orders[Late Delivery] = TRUE
)
```

Calculates average delivery days for orders classified as late.

### Freight % of Revenue

```dax
Freight % of Revenue =
DIVIDE (
    SUM ( fact_order_items[Freight Cost] ),
    [Total Revenue]
)
```

Measures freight cost relative to revenue, allowing comparison across product categories.

### Credit Card Payment Share

```dax
% Paid via Credit Card =
DIVIDE (
    CALCULATE (
        [Total Orders],
        fact_payments[Payment Type] = "credit_card"
    ),
    [Total Orders]
)
```

Calculates the share of orders associated with credit-card payments.

---

## Key Insights

- **São Paulo is the leading revenue-generating state**, contributing approximately R$5.8M compared with R$2.1M from Rio de Janeiro.
- **Credit cards dominate the payment mix**, accounting for approximately 75% of orders in the Executive Overview.
- **Delivery performance is associated with customer satisfaction** - the dashboard shows a substantially higher average rating for on-time orders than late orders.
- **Late-delivery risk varies considerably by geography**, with several states showing materially higher late-delivery rates than the overall report KPI.
- **Freight burden varies significantly across product categories**, with some categories having freight costs that represent a substantial share of revenue.
- **Overall delivery reliability remains relatively high**, with the report showing approximately 91.9% on-time delivery and 8.1% late delivery.

---

## Dashboard Preview

### Introduction

![Introduction](introduction.png)

### Executive Overview

![Executive Overview](executive-overview.png)

### Sales and Performance

![Sales and Performance](sales-performance.png)

### Delivery Performance

![Delivery Performance](delivery-performance.png)

---

## Interactive Dashboard

The report is published to Microsoft Fabric for interactive exploration.

[**→ View Interactive Dashboard**](https://app.fabric.microsoft.com/links/HCJUN1DF41?ctid=6328b26a-3356-4fb6-b7db-4391fb64bbbb&pbi_source=linkShare&bookmarkGuid=ca3edf8e-3917-403c-8e55-4c7b98617726)

> **Note:** Access to the interactive report may depend on Microsoft Fabric / Power BI permissions. Dashboard screenshots are provided above for users who cannot access the live report.

---

## Tech Stack

| Technology | Purpose |
|---|---|
| **Power BI** | Dashboard development and visualization |
| **Power Query (M)** | Data extraction, cleaning, and transformation |
| **DAX** | Measures, calculations, and analytical logic |
| **Data Modelling** | Star-schema-oriented semantic model |
| **Excel / CSV** | Source data and staging |

---

## Repository Structure

```text
olist-ecommerce-powerbi-dashboard/
│
├── README.md
├── introduction.png
├── executive-overview.png
├── sales-performance.png
└── delivery-performance.png
```

The raw Olist dataset is not duplicated in this repository. It is available through the original Kaggle source referenced in the Dataset section.

The `.pbix` file is also not included because the report file exceeds GitHub's standard file-size limit.

---

## What I Learned

- **Star Schema Design** - structuring transactional data into appropriate fact and dimension tables rather than relying on a single flattened dataset.
- **Data Modelling** - understanding how relationship cardinality and filter direction affect analytical results.
- **Filter Context** - learning how slicers and visual interactions propagate through the semantic model.
- **DAX** - building explicit measures using functions such as `CALCULATE`, `DIVIDE`, `DISTINCTCOUNT`, and aggregation functions.
- **Dashboard UX** - moving from simply displaying metrics to structuring information around business questions and decision-making.
- **Executive Reporting** - reducing a complex transactional dataset into focused KPIs and visuals that communicate performance clearly.

---

## Future Improvements

- Perform deeper performance analysis using DAX Studio
- Introduce Row-Level Security for seller-specific reporting scenarios
- Configure scheduled refresh after deployment to Power BI Service
- Add sentiment analysis to customer review comments
- Build a detailed operational exception report for late deliveries

---

## About

Built as an end-to-end Power BI analytics project with a focus on data modelling, analytical reasoning, DAX, and business-focused dashboard design.

The project reflects a shift from simply reproducing dashboard tutorials toward independently designing, modelling, analysing, and communicating insights from raw transactional data.

**Connect:** [LinkedIn](https://www.linkedin.com/in/simran-tyagi19/) · [Portfolio](https://simrantyagi19.github.io/)
