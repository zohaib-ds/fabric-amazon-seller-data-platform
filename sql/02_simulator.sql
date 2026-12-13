CREATE TABLE dbo.sim_log (
    batch_id    INT IDENTITY(1,1) PRIMARY KEY,
    run_at      DATETIME2(3)   NOT NULL,
    new_orders  INT            NOT NULL,
    shipped     INT            NOT NULL,
    delivered   INT            NOT NULL,
    returned    INT            NOT NULL,
    cancelled   INT            NOT NULL,
    events      NVARCHAR(400)  NULL
);
