
-- ============================================================
-- OLIST E-COMMERCE ANALYTICS PROJECT
-- Database: olist_analytics
-- Schema: raw
-- PostgreSQL 14+
-- ============================================================

-- Create raw schema
CREATE SCHEMA IF NOT EXISTS raw;

-- 1. CUSTOMERS
CREATE TABLE raw.customers (
    customer_id TEXT PRIMARY KEY,
    customer_unique_id TEXT NOT NULL,
    customer_zip_code_prefix TEXT,
    customer_city TEXT,
    customer_state TEXT
);

-- 2. ORDERS
CREATE TABLE raw.orders (
    order_id TEXT PRIMARY KEY,
    customer_id TEXT NOT NULL,
    order_status TEXT,
    order_purchase_timestamp TIMESTAMP,
    order_approved_at TIMESTAMP,
    order_delivered_carrier_date TIMESTAMP,
    order_delivered_customer_date TIMESTAMP,
    order_estimated_delivery_date TIMESTAMP
);

-- 3. ORDER ITEMS
CREATE TABLE raw.order_items (
    order_id TEXT,
    order_item_id INT,
    product_id TEXT,
    seller_id TEXT,
    shipping_limit_date TIMESTAMP,
    price NUMERIC(10,2),
    freight_value NUMERIC(10,2),
    PRIMARY KEY (order_id, order_item_id)
);

-- 4. ORDER PAYMENTS
CREATE TABLE raw.order_payments (
    order_id TEXT,
    payment_sequential INT,
    payment_type TEXT,
    payment_installments INT,
    payment_value NUMERIC(10,2),
    PRIMARY KEY (order_id, payment_sequential)
);

-- 5. ORDER REVIEWS
CREATE TABLE raw.order_reviews (
    review_id TEXT,
    order_id TEXT,
    review_score INT,
    review_comment_title TEXT,
    review_comment_message TEXT,
    review_creation_date TIMESTAMP,
    review_answer_timestamp TIMESTAMP
);

-- 6. PRODUCTS
CREATE TABLE raw.products (
    product_id TEXT PRIMARY KEY,
    product_category_name TEXT,
    product_name_lenght INT,
    product_description_lenght INT,
    product_photos_qty INT,
    product_weight_g INT,
    product_length_cm INT,
    product_height_cm INT,
    product_width_cm INT
);

-- 7. CATEGORY TRANSLATION
CREATE TABLE raw.category_translation (
    product_category_name TEXT PRIMARY KEY,
    product_category_name_english TEXT
);

-- INDEXES
CREATE INDEX idx_orders_customer
ON raw.orders(customer_id);

CREATE INDEX idx_customers_unique
ON raw.customers(customer_unique_id);

CREATE INDEX idx_items_product
ON raw.order_items(product_id);

CREATE INDEX idx_reviews_order
ON raw.order_reviews(order_id);

-- VERIFY TABLE CREATION
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'raw'
ORDER BY table_name;
