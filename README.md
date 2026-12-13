# Amazon Seller Ops Analytics on Microsoft Fabric

An end-to-end data platform for an Amazon seller, built in Microsoft Fabric. It answers three business questions every hour without anyone clicking anything:

1. **What is selling, and where?** (US / UK / CA)
2. **What is about to run out of stock?**
3. **Are ads and returns eating the profit?**

![Sales & Stock dashboard](screenshots/powerbi%20dashboard%20sales%20and%20stock.png)

> All data is **simulated**: a stored procedure plays the business (orders, shipping, returns, cancellations, restocks, price changes, and deliberately bad rows), and a notebook generates messy Amazon-style ad reports. No real company data is used.

---

## Architecture

```mermaid
flowchart LR
    SIM["Simulator<br/>stored procedure<br/>(hourly, :50)"] --> SRC[("sellerops_db<br/>SQL database")]
    SRC -->|"Copy job<br/>incremental, watermark"| BRZ["Bronze<br/>Lakehouse<br/>every version kept"]
    BRZ -->|"Spark notebook"| SLV["Silver<br/>latest version,<br/>deletes removed,<br/>bad rows quarantined"]
    ADS["Ad report CSVs<br/>(messy files)"] -->|"Dataflow Gen2"| SLV
    SLV -->|"T-SQL procedure"| GLD["Gold<br/>Warehouse<br/>star schema"]
    GLD -->|"Direct Lake"| PBI["Power BI<br/>dashboard"]
```

One pipeline (`pl_orchestrate_hourly`, runs at :10) chains **Bronze copy → Silver → Ad reports → Dataflow → Gold**. Each step only starts if the previous one succeeded. If anything fails, an email is sent. A separate watchdog pipeline emails if Gold has not loaded for 2 hours.

![Orchestration pipeline](screenshots/pl_orchestrate_workflow_ss.png)

---

## What each layer does

| Layer | Fabric tool | What it does |
|---|---|---|
| **Source** | SQL database | The seller's operational system: `products`, `inventory`, `orders`. A simulator procedure adds new orders, moves statuses, cancels, restocks and injects bad data every hour. |
| **Bronze** | Copy job → Lakehouse (Delta) | Copies only what changed since the last run (watermark on `updated_at`). Appends every version, so Bronze is the full change history. |
| **Silver (orders)** | Spark notebook (PySpark) | Keeps the latest version per order, removes cancelled orders using a delete log, and moves rows that break quality rules into a quarantine table with a reason. Rebuilt every run (idempotent). Logs counts to `ops.silver_runs`. |
| **Silver (ads)** | Dataflow Gen2 (Power Query) | Combines ~190 messy CSV files into one clean table and converts everything to USD. |
| **Gold** | Warehouse (T-SQL procedure) | Star schema: `fact_orders`, `fact_ad_daily`, `dim_date`, `dim_product` (price history, SCD Type 2), `dim_marketplace`, plus `stock_risk`. Loaded in one transaction, so Power BI never sees half-loaded tables. Logs to `ops.gold_runs`. |
| **Report** | Semantic model (Direct Lake on OneLake) + Power BI | Two pages: Sales & Stock, Ads & Profit. Updates automatically when Gold reloads. |

![Star schema updated](screenshots/star%20schema%20updated.png)


---

## Problems solved

| Problem | Where | Solution |
|---|---|---|
| Copy only what changed, every hour | Bronze | Copy job incremental mode with a watermark on `updated_at` |
| **CDC is not supported** on SQL database in Fabric (error 22607) | Bronze | Watermark copy + a delete-log ("tombstone") table filled by a trigger |
| A watermark **cannot see deleted rows** | Bronze → Silver | Trigger writes every deleted order to `order_deletes`; Silver removes them with an anti-join |
| Stock changes could be missed if `updated_at` isn't set | Source | Trigger that always stamps `inventory.updated_at` |
| Same order appears many times (Pending → Shipped → Delivered) | Silver | Keep the latest version per `order_id` |
| Bad rows (negative quantity, order date in the future, unknown product) | Silver | Quarantine table with a `dq_reason`, never silently deleted |
| UK dates are day-first, US dates are month-first | Dataflow | Marketplace taken from the file name, date parsed with that country's format (verified: 0 mismatches) |
| Money stored as text (`£1,234.50`), messy SKUs, "Total" rows, duplicate re-exports | Dataflow | Cleaned step by step, converted to USD, deduplicated on date + country + SKU |
| An October order must use October's product version | Gold | SCD Type 2 `dim_product` with `valid_from` / `valid_to`, point-in-time join |
| One spike day distorted the stock-out forecast | Gold | Median of the last 14 full days instead of the average |
| Steps must run in order, and failures must be loud | Orchestration | Pipeline with on-success links, email on fail **or skip** of the last step |
| A pipeline that never runs never fails | Orchestration | Freshness watchdog: emails if Gold is older than 2 hours |

![Incremental load proof](screenshots/copy%20job%20-%20Incremental%20Load.png)

---

## Real incidents during the build

**1. The procedure that called itself.** The test line `EXEC dbo.usp_simulate_batch;` was saved *inside* the procedure, so every run called itself until SQL Server stopped it at 32 levels. It produced 161 extra batches and 1,117 extra orders in 25 minutes. The data was kept on purpose: it shows up as a spike on 9 Dec and later distorted the stock-risk metric, which led to the median fix.

**2. The schedule that never started.** The simulator pipeline was "scheduled" but no schedule was applied, so no data was produced for 22 hours, and no error was raised. That is why the freshness watchdog exists.

**3. CDC not available.** The original plan (CDC in Copy job) failed on SQL database in Fabric. The design switched to a watermark plus a delete log.

---

## Numbers from one Silver run

| Step | Rows |
|---|---|
| Bronze order rows (all versions) | 11,465 |
| Unique orders (latest version) | 10,257 |
| Cancelled orders removed | 10 |
| Quarantined (14 negative quantity, 7 future dates) | 21 |
| **Clean orders in Silver** | **10,226** (matched the source exactly) |

![Ads & Profit dashboard](screenshots/powerbi%20dashboard%20ads%20and%20profit.png)

---

## Repository structure

```
sql/
  01_source_tables.sql        source tables + seed data
  02_simulator.sql            sim_log + usp_simulate_batch
  03_delete_log_triggers.sql  delete log table + 2 triggers
  04_gold_warehouse.sql       gold schema, calendar, usp_load_gold
notebooks/
  nb_silver_sellerops.ipynb   Bronze -> Silver
  nb_generate_ad_reports.ipynb  messy ad report CSVs
dataflow/
  ad_performance.m            Dataflow Gen2 (Power Query M)
pipelines/                    pipeline JSON definitions
powerbi/
  measures.dax                9 DAX measures
screenshots/
```

## Schedule

| Time (every hour) | What runs |
|---|---|
| :10 | `pl_orchestrate_hourly`: Bronze → Silver → Ads → Dataflow → Gold |
| :40 | `pl_freshness_watchdog` |
| :50 | `pl_simulator_hourly` (the business) |

![Scheduled runs](screenshots/scheduled%20runs%20check%20in%20monitoring%20hub.png)

---

## Known limitations

- Exchange rates are fixed numbers, not a daily rate table.
- Ad sales and order revenue are simulated separately, so they don't reconcile the way a real Amazon account would.
- Product price history starts when Bronze started (10 Dec); earlier orders use the earliest known version.
- Gold reads Silver through the Lakehouse SQL endpoint, which can lag a minute or two behind the notebook.
- The simulator restocks slower than it sells, so many products show as at risk. That is the simulated business, not a bug.

## Tools

Microsoft Fabric: SQL database, Copy job, Lakehouse (Delta), Spark notebooks (PySpark), Dataflow Gen2, Warehouse (T-SQL), Data pipelines, semantic model (Direct Lake), Power BI.

---

**Author:** Zohaib, writing about Microsoft Fabric at [orbitlake.substack.com](https://orbitlake.substack.com)
