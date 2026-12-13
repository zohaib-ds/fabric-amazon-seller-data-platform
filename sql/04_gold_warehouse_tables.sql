CREATE TABLE gold.dim_date (
    date_key INT, full_date DATE, [year] INT, month_no INT, month_name VARCHAR(10),
    day_of_month INT, day_name VARCHAR(10), is_weekend BIT);

CREATE TABLE gold.dim_product (
    product_key BIGINT, product_id INT, sku VARCHAR(50), product_name VARCHAR(200), category VARCHAR(100),
    list_price DECIMAL(10,2), unit_cost DECIMAL(10,2),
    valid_from DATETIME2(6), valid_to DATETIME2(6), is_current BIT, version_no INT);

CREATE TABLE gold.fact_orders (
    order_id BIGINT, date_key INT, product_key BIGINT, product_id INT, marketplace VARCHAR(10),
    order_status VARCHAR(20), quantity INT, unit_price DECIMAL(10,2), gross_revenue DECIMAL(12,2),
    net_revenue DECIMAL(12,2), unit_cost DECIMAL(10,2), gross_profit DECIMAL(12,2),
    is_returned BIT, order_ts DATETIME2(6));

CREATE TABLE gold.fact_ad_daily (
    date_key INT, product_key BIGINT, product_id INT, marketplace VARCHAR(10),
    impressions INT, clicks INT, spend_usd DECIMAL(12,2), ad_sales_usd DECIMAL(12,2), ad_orders INT);

CREATE TABLE gold.stock_risk (
    product_id INT, sku VARCHAR(50), product_name VARCHAR(200), on_hand INT, inbound INT,
    reorder_point INT, lead_time_days INT, units_last_14d INT,
    avg_daily_units DECIMAL(10,2), days_of_cover DECIMAL(10,1), risk VARCHAR(20),
    calculated_at DATETIME2(6));

CREATE TABLE ops.gold_runs (
    run_at DATETIME2(6), fact_orders INT, fact_ad_daily INT, dim_product INT,
    orders_missing_product INT, at_risk_products INT);



WITH d AS (SELECT n FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) v(n)),
nums AS (SELECT a.n + b.n*10 + c.n*100 AS n FROM d a CROSS JOIN d b CROSS JOIN d c),
dates AS (SELECT DATEADD(DAY, n, CAST('2026-01-01' AS DATE)) AS dt FROM nums)
INSERT INTO gold.dim_date
SELECT CONVERT(INT, CONVERT(CHAR(8), dt, 112)), dt, YEAR(dt), MONTH(dt), DATENAME(MONTH, dt),
       DAY(dt), DATENAME(WEEKDAY, dt),
       CASE WHEN DATENAME(WEEKDAY, dt) IN ('Saturday','Sunday') THEN 1 ELSE 0 END
FROM dates;




CREATE TABLE gold.dim_marketplace (marketplace VARCHAR(10), country VARCHAR(30), currency VARCHAR(5));