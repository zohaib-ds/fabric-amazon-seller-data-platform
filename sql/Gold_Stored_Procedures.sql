CREATE OR ALTER PROCEDURE gold.usp_load_gold
AS
BEGIN
BEGIN TRY
    BEGIN TRANSACTION;

    -- 1) Product price history (SCD Type 2)
    DELETE FROM gold.dim_product;
    WITH versions AS (
        SELECT DISTINCT product_id, sku, product_name, category, unit_price, unit_cost, updated_at
        FROM lh_sellerops.dbo.bronze_products
    ), flagged AS (
        SELECT *, LAG(unit_price) OVER (PARTITION BY product_id ORDER BY updated_at) AS prev_price,
                  LAG(unit_cost)  OVER (PARTITION BY product_id ORDER BY updated_at) AS prev_cost
        FROM versions
    ), changes AS (
        SELECT * FROM flagged
        WHERE prev_price IS NULL OR unit_price <> prev_price OR unit_cost <> prev_cost
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY product_id ORDER BY updated_at) AS version_no,
                  LEAD(updated_at) OVER (PARTITION BY product_id ORDER BY updated_at) AS next_from
        FROM changes
    )
    INSERT INTO gold.dim_product
    SELECT product_id * 1000 + version_no, product_id, sku, product_name, category, unit_price, unit_cost,
           CASE WHEN version_no = 1 THEN '1900-01-01' ELSE updated_at END,
           COALESCE(next_from, '9999-12-31'),
           CASE WHEN next_from IS NULL THEN 1 ELSE 0 END,
           version_no
    FROM ranked;

    -- 2) Orders
    DELETE FROM gold.fact_orders;
    INSERT INTO gold.fact_orders
    SELECT o.order_id, CONVERT(INT, CONVERT(CHAR(8), o.order_ts, 112)), p.product_key, o.product_id,
           o.marketplace, o.order_status, o.quantity, o.unit_price,
           o.quantity * o.unit_price,
           CASE WHEN o.order_status = 'Returned' THEN 0 ELSE o.quantity * o.unit_price END,
           p.unit_cost,
           CASE WHEN o.order_status = 'Returned' THEN 0 ELSE o.quantity * (o.unit_price - p.unit_cost) END,
           CASE WHEN o.order_status = 'Returned' THEN 1 ELSE 0 END,
           o.order_ts
    FROM lh_sellerops.silver.orders o
    LEFT JOIN gold.dim_product p
           ON p.product_id = o.product_id AND o.order_ts >= p.valid_from AND o.order_ts < p.valid_to;

    -- 3) Daily ad performance
    DELETE FROM gold.fact_ad_daily;
    INSERT INTO gold.fact_ad_daily
    SELECT CONVERT(INT, CONVERT(CHAR(8), a.ad_date, 112)), p.product_key, p.product_id, a.marketplace,
           a.impressions, a.clicks, a.spend_usd, a.sales_usd, a.ad_orders
    FROM lh_sellerops.silver.silver_ad_performance a
    LEFT JOIN gold.dim_product p
           ON p.sku = a.sku AND CAST(a.ad_date AS DATETIME2(6)) >= p.valid_from
                            AND CAST(a.ad_date AS DATETIME2(6)) <  p.valid_to;

    -- 4) Stock risk (CHANGED: median of the last 14 FULL days, so one spike can't distort it)
    DELETE FROM gold.stock_risk;
    WITH days AS (
        SELECT full_date FROM gold.dim_date
        WHERE full_date >= CAST(DATEADD(DAY, -14, SYSUTCDATETIME()) AS DATE)
          AND full_date <  CAST(SYSUTCDATETIME() AS DATE)
    ), daily AS (
        SELECT p.product_id, d.full_date, COALESCE(SUM(o.quantity), 0) AS units
        FROM lh_sellerops.silver.products p
        CROSS JOIN days d
        LEFT JOIN lh_sellerops.silver.orders o
               ON o.product_id = p.product_id
              AND CAST(o.order_ts AS DATE) = d.full_date
              AND o.order_status <> 'Returned'
        GROUP BY p.product_id, d.full_date
    ), med AS (
        SELECT DISTINCT product_id,
               PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY units) OVER (PARTITION BY product_id) AS median_units,
               SUM(units) OVER (PARTITION BY product_id) AS units_14d
        FROM daily
    )
    INSERT INTO gold.stock_risk
    SELECT p.product_id, p.sku, p.product_name, i.on_hand, i.inbound, p.reorder_point, p.lead_time_days,
           m.units_14d,
           m.median_units,
           CASE WHEN m.median_units = 0 THEN NULL ELSE i.on_hand / m.median_units END,
           CASE WHEN i.on_hand = 0 THEN 'Out of stock'
                WHEN m.median_units = 0 THEN 'No recent sales'
                WHEN i.on_hand / m.median_units < p.lead_time_days       THEN 'High'
                WHEN i.on_hand / m.median_units < p.lead_time_days * 1.5 THEN 'Medium'
                ELSE 'OK' END,
           SYSUTCDATETIME()
    FROM lh_sellerops.silver.products p
    JOIN lh_sellerops.silver.inventory i ON i.product_id = p.product_id
    JOIN med m ON m.product_id = p.product_id;

    -- 5) Log the run
    INSERT INTO ops.gold_runs
    SELECT SYSUTCDATETIME(),
           (SELECT COUNT(*) FROM gold.fact_orders),
           (SELECT COUNT(*) FROM gold.fact_ad_daily),
           (SELECT COUNT(*) FROM gold.dim_product),
           (SELECT COUNT(*) FROM gold.fact_orders WHERE product_key IS NULL),
           (SELECT COUNT(*) FROM gold.stock_risk WHERE risk IN ('High','Out of stock'));

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH
END;