CREATE TABLE dbo.products (
    product_id      INT            PRIMARY KEY,
    sku             VARCHAR(30)    NOT NULL UNIQUE,
    product_name    NVARCHAR(200)  NOT NULL,
    category        NVARCHAR(50)   NOT NULL,
    unit_price      DECIMAL(10,2)  NOT NULL,
    unit_cost       DECIMAL(10,2)  NOT NULL,
    reorder_point   INT            NOT NULL,
    lead_time_days  INT            NOT NULL,
    is_active       BIT            NOT NULL DEFAULT 1,
    updated_at      DATETIME2(3)   NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE dbo.inventory (
    product_id  INT           PRIMARY KEY REFERENCES dbo.products(product_id),
    on_hand     INT           NOT NULL,
    inbound     INT           NOT NULL DEFAULT 0,
    updated_at  DATETIME2(3)  NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE dbo.orders (
    order_id          BIGINT IDENTITY(100000,1) PRIMARY KEY,
    amazon_order_ref  VARCHAR(30)    NOT NULL,
    product_id        INT            NOT NULL REFERENCES dbo.products(product_id),
    quantity          INT            NOT NULL,      -- no CHECK on purpose: bad values can get in later
    unit_price        DECIMAL(10,2)  NOT NULL,
    order_status      VARCHAR(20)    NOT NULL,      -- Pending, Shipped, Delivered, Returned
    marketplace       VARCHAR(10)    NOT NULL,      -- US, UK, CA
    order_ts          DATETIME2(3)   NOT NULL,      -- when the customer ordered
    created_at        DATETIME2(3)   NOT NULL DEFAULT SYSUTCDATETIME(),
    updated_at        DATETIME2(3)   NOT NULL DEFAULT SYSUTCDATETIME()
);




-- Seed Data Insert


INSERT INTO dbo.products (product_id, sku, product_name, category, unit_price, unit_cost, reorder_point, lead_time_days) VALUES
(1,  'FA-KIT-100',      'First Aid Kit 100pc',            'Kits',        24.99,  9.50, 40, 21),
(2,  'FA-KIT-250',      'First Aid Kit 250pc',            'Kits',        39.99, 15.20, 50, 21),
(3,  'GZ-PAD-4X4',      'Gauze Pads 4x4 (100ct)',         'Gauze',       12.99,  3.10, 120, 14),
(4,  'GZ-ROLL-3',       'Gauze Rolls 3in (12ct)',         'Gauze',       14.49,  3.80, 100, 14),
(5,  'BD-FAB-100',      'Fabric Bandages (100ct)',        'Bandages',     8.99,  2.10, 150, 14),
(6,  'BD-WP-60',        'Waterproof Bandages (60ct)',     'Bandages',     9.49,  2.40, 120, 14),
(7,  'BD-KNUCKLE-40',   'Knuckle Bandages (40ct)',        'Bandages',     7.99,  1.90, 60, 14),
(8,  'TP-MED-6',        'Medical Tape 1in (6 rolls)',     'Tape',        10.99,  2.60, 90, 14),
(9,  'TP-KT-20',        'Kinesiology Tape (20 strips)',   'Tape',        13.99,  3.30, 60, 21),
(10, 'WR-ELASTIC-4',    'Elastic Bandage Wrap 4in (2pk)', 'Wraps',       11.99,  2.90, 80, 14),
(11, 'CP-COLD-10',      'Instant Cold Packs (10ct)',      'Cold & Heat', 16.99,  5.20, 70, 21),
(12, 'BR-BURN-GEL',     'Burn Gel Dressing (6ct)',        'Burn Care',   15.49,  4.40, 50, 21),
(13, 'AN-WIPE-100',     'Antiseptic Wipes (100ct)',       'Antiseptic',   9.99,  2.20, 150, 14),
(14, 'SC-TRAUMA-7',     'Trauma Shears 7.5in',            'Tools',        8.49,  1.80, 60, 28),
(15, 'TW-SPLINTER',     'Splinter Tweezers Set',          'Tools',        7.49,  1.50, 40, 28),
(16, 'TQ-CAT-1',        'Tourniquet (1ct)',               'Trauma',      29.99, 11.00, 30, 28),
(17, 'FA-KIT-CAR',      'Car First Aid Kit',              'Kits',        19.99,  7.30, 40, 21),
(18, 'FA-KIT-HIKE',     'Hiking First Aid Kit',           'Kits',        22.99,  8.10, 40, 21),
(19, 'GL-NITRILE-100',  'Nitrile Gloves (100ct)',         'Gloves',      12.49,  4.00, 100, 14),
(20, 'BD-BUTTERFLY-50', 'Butterfly Closures (50ct)',      'Bandages',     6.99,  1.40, 60, 14);

INSERT INTO dbo.inventory (product_id, on_hand)
SELECT product_id, reorder_point * (2 + ABS(CHECKSUM(NEWID())) % 4)
FROM dbo.products;





-- 1) Generate 9,000 random orders into a temp table (fixes each random value once)
SELECT
    s.value                                   AS n,
    ABS(CHECKSUM(NEWID())) % 60               AS days_ago,
    ABS(CHECKSUM(NEWID())) % 86400            AS secs,
    1 + ABS(CHECKSUM(NEWID())) % 20           AS product_id,
    1 + ABS(CHECKSUM(NEWID())) % 3            AS quantity,
    ABS(CHECKSUM(NEWID())) % 100              AS r_status,
    ABS(CHECKSUM(NEWID())) % 100              AS r_market,
    ABS(CHECKSUM(NEWID())) % 10000000         AS r_ref
INTO #gen
FROM GENERATE_SERIES(1, 9000) AS s;

-- 2) Turn them into realistic orders
INSERT INTO dbo.orders (amazon_order_ref, product_id, quantity, unit_price, order_status,
                        marketplace, order_ts, created_at, updated_at)
SELECT
    CONCAT('114-', RIGHT(CONCAT('0000000', g.n * 7919 % 10000000), 7), '-',
                   RIGHT(CONCAT('0000000', g.r_ref), 7)),
    g.product_id,
    g.quantity,
    p.unit_price,
    CASE
        WHEN g.days_ago > 10 THEN CASE WHEN g.r_status < 95 THEN 'Delivered' ELSE 'Returned' END
        WHEN g.days_ago > 3  THEN CASE WHEN g.r_status < 70 THEN 'Delivered' ELSE 'Shipped' END
        ELSE                      CASE WHEN g.r_status < 50 THEN 'Shipped'   ELSE 'Pending' END
    END,
    CASE WHEN g.r_market < 70 THEN 'US' WHEN g.r_market < 90 THEN 'UK' ELSE 'CA' END,
    o.order_ts,
    o.order_ts,
    CASE WHEN g.days_ago > 3 THEN DATEADD(DAY, 3, o.order_ts) ELSE o.order_ts END
FROM #gen g
JOIN dbo.products p ON p.product_id = g.product_id
CROSS APPLY (SELECT DATEADD(SECOND, -g.secs, DATEADD(DAY, -g.days_ago, SYSUTCDATETIME())) AS order_ts) o;

DROP TABLE #gen;

-- 3) Check the result
SELECT order_status, marketplace, COUNT(*) AS orders
FROM dbo.orders
GROUP BY order_status, marketplace
ORDER BY order_status, marketplace;