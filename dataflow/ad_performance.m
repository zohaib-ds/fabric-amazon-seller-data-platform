let
    Source     = AzureStorage.DataLake("https://onelake.dfs.fabric.microsoft.com/amz-seller-analytics/lh_sellerops.Lakehouse/Files/landing/ads"),
    CsvFiles   = Table.SelectRows(Source, each [Extension] = ".csv"),

    // Problem 6: marketplace is only in the file name (ads_UK_20261203.csv)
    AddMarket  = Table.AddColumn(CsvFiles, "marketplace", each Text.Split([Name], "_"){1}, type text),

    // Open each file and stack them all into one table
    AddData    = Table.AddColumn(AddMarket, "Data", each Table.PromoteHeaders(
                    Csv.Document([Content], [Delimiter = ",", Encoding = 65001, QuoteStyle = QuoteStyle.Csv]),
                    [PromoteAllScalars = true])),
    KeepCols   = Table.SelectColumns(AddData, {"Name", "marketplace", "Data"}),
    Stacked    = Table.ExpandTableColumn(KeepCols, "Data",
                    {"Date", "Campaign Name", "Advertised SKU", "Impressions", "Clicks",
                     "Spend", "7 Day Total Sales", "7 Day Total Orders (#)"}),

    // Problem 4: remove the Total rows
    NoTotals   = Table.SelectRows(Stacked, each [Date] <> "Total"),

    // Problem 2: read the date using each country's format
    AddDate    = Table.AddColumn(NoTotals, "ad_date", each
                    if [marketplace] = "US" then Date.FromText([Date], [Format = "MM/dd/yyyy"])
                    else if [marketplace] = "UK" then Date.FromText([Date], [Format = "dd/MM/yyyy"])
                    else Date.FromText([Date], [Format = "yyyy-MM-dd"]), type date),

    // Problem 1: turn "£1,234.50" into the number 1234.5
    ToNumber   = (t as text) as number => Number.FromText(Text.Remove(t, {"$", "£", "C", ","}), "en-US"),
    AddSpend   = Table.AddColumn(AddDate,  "spend_local", each ToNumber([Spend]), type number),
    AddSales   = Table.AddColumn(AddSpend, "sales_local", each ToNumber([#"7 Day Total Sales"]), type number),

    // Convert everything back to US dollars
    AddFx      = Table.AddColumn(AddSales, "fx_to_usd", each
                    if [marketplace] = "UK" then 1 / 0.79
                    else if [marketplace] = "CA" then 1 / 1.37 else 1, type number),
    AddUsd     = Table.AddColumn(AddFx,  "spend_usd", each Number.Round([spend_local] * [fx_to_usd], 2), type number),
    AddUsd2    = Table.AddColumn(AddUsd, "sales_usd", each Number.Round([sales_local] * [fx_to_usd], 2), type number),

    // Problem 3: clean SKUs (" fa-kit-100 " -> "FA-KIT-100")
    CleanSku   = Table.TransformColumns(AddUsd2, {{"Advertised SKU", each Text.Upper(Text.Trim(_)), type text}}),

    Typed      = Table.TransformColumnTypes(CleanSku, {{"Impressions", Int64.Type}, {"Clicks", Int64.Type},
                    {"7 Day Total Orders (#)", Int64.Type}}),
    Renamed    = Table.RenameColumns(Typed, {{"Advertised SKU", "sku"}, {"Campaign Name", "campaign_name"},
                    {"Impressions", "impressions"}, {"Clicks", "clicks"},
                    {"7 Day Total Orders (#)", "ad_orders"}, {"Name", "source_file"}}),
    Final      = Table.SelectColumns(Renamed, {"ad_date", "marketplace", "sku", "campaign_name", "impressions",
                    "clicks", "spend_local", "sales_local", "fx_to_usd", "spend_usd", "sales_usd",
                    "ad_orders", "source_file"}),

    // Problem 5: remove duplicate re-exports (same day + country + product = same row)
    NoDupes    = Table.Distinct(Final, {"ad_date", "marketplace", "sku"})
in
    NoDupes