
/* =====================================================================
   03_delete_log_triggers.sql
   Database: sellerops_db (SQL database in Fabric)
 
   Why this file exists:
   - CDC (change data capture) is not supported on SQL database in Fabric
     (error 22607), so the Copy job uses a watermark on updated_at.
   - A watermark cannot see DELETED rows (a deleted row has no updated_at).
   - Fix: a trigger writes every deleted order into a "tombstone" table
     (dbo.order_deletes). The Copy job copies that table too, and the
     Silver notebook removes those orders.
   - A second trigger guarantees inventory.updated_at changes on every
     update, so the watermark never misses a stock change.
 
   Run each block SEPARATELY (highlight the block, then Run).
   ===================================================================== */
 
 
/* ---------- Block A: delete log (tombstone) table ---------- */
CREATE TABLE dbo.order_deletes (
    order_id     BIGINT        NOT NULL,
    product_id   INT           NULL,
    quantity     INT           NULL,
    order_status NVARCHAR(50)  NULL,
    deleted_at   DATETIME2     NOT NULL DEFAULT SYSUTCDATETIME()
);
 
 
/* ---------- Block B: log every deleted order ---------- */
CREATE OR ALTER TRIGGER dbo.trg_orders_delete
ON dbo.orders
AFTER DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.order_deletes (order_id, product_id, quantity, order_status)
    SELECT order_id, product_id, quantity, order_status
    FROM deleted;
END;
 
 
/* ---------- Block C: always stamp inventory.updated_at ---------- */
CREATE OR ALTER TRIGGER dbo.trg_inventory_touch
ON dbo.inventory
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE i
    SET updated_at = SYSUTCDATETIME()
    FROM dbo.inventory i
    JOIN inserted x ON i.product_id = x.product_id;
END;
 
 
/* ---------- Block D: tests (optional) ---------- */
-- Delete log works: should return 1 new row
-- DELETE TOP (1) FROM dbo.orders WHERE order_status = 'Pending';
-- SELECT * FROM dbo.order_deletes ORDER BY deleted_at DESC;
 
-- Inventory stamp works: top row should show the current UTC time
-- UPDATE dbo.inventory SET on_hand = on_hand WHERE product_id = (SELECT MIN(product_id) FROM dbo.inventory);
-- SELECT TOP 3 product_id, on_hand, updated_at FROM dbo.inventory ORDER BY updated_at DESC;