# Product performance

Six Mountain-200 variants held the top six revenue positions. Together they generated 7,929,227, or 27.01% of recorded sales. Yet road bikes led at the subcategory level, generating 14,519,438 across 38 selling variants. The distinction matters when choosing between a model-specific promotion and a broader category investment.

Run [product_performance.sql](../03_scripts/analysis/product_performance.sql) in one session after Gold validation. Each product number represents a distinct variant. The latest catalogue contains 295 products. Of these, 130 (44.07%) have recorded sales and 165 have no sales lines. The script reconciles 60,398 lines, 60,423 units and 29,355,502 in recorded sales with the Gold fact view.

## Revenue and volume answer different questions

| Product | Product number | Units | Recorded sales | Revenue rank |
| --- | --- | ---: | ---: | ---: |
| Mountain-200 Black, size 46 | BK-M68B-46 | 620 | 1,373,454 | 1 |
| Mountain-200 Black, size 42 | BK-M68B-42 | 614 | 1,363,128 | 2 |
| Mountain-200 Silver, size 38 | BK-M68S-38 | 596 | 1,339,394 | 3 |
| Water Bottle, 30 oz | WB-H098 | 4,249 | 21,245 | 112 |
| Patch Kit, 8 patches | PK-7098 | 3,191 | 6,418 | 128 |
| Mountain Tire Tube | TT-M928 | 3,096 | 15,475 | 117 |

The water bottle reached 4,073 distinct buyers. The red Sport-100 helmet led accessory revenue at 78,050 from 2,230 units. Compare both products in a bike checkout experiment, measuring added revenue per bike order and checkout completion. Historical volume alone does not establish incremental demand.

## Catalogue coverage

| Current category | Listed | Sold | No sales lines | Units | Recorded sales |
| --- | ---: | ---: | ---: | ---: | ---: |
| Bikes | 97 | 88 | 9 | 15,205 | 28,316,272 |
| Accessories | 29 | 22 | 7 | 36,112 | 700,013 |
| Clothing | 35 | 20 | 15 | 9,106 | 339,217 |
| Components | 127 | 0 | 127 | 0 | 0 |
| Unmapped | 7 | 0 | 7 | 0 | 0 |

Accessories represented 59.77% of units and 2.38% of recorded sales. Bikes contributed 96.46% of sales. Within clothing, large women's mountain shorts led with 25,410. Large racing socks recorded the smallest positive product total, 2,430 across 270 orders.

Of the 165 products without sales, 127 are Components and seven are the unresolved CO_PE pedals. Check whether the feed covers component sales and whether these items were stocked or sold separately before recommending removals. The warehouse has no inventory or availability history. Keep the seven pedals separate until the proposed CO_PD mapping is confirmed.

## Concentration, geography and time

- The top 10 variants contributed 42.49% of sales. The top 20 contributed 63.05%. It took 35 variants to reach 80% (80.84%). Monitor availability of these variants alongside revenue concentration.
- Mountain-200 Black size 46 led in the US and France. Black size 42 led in the UK and Canada, and Silver size 46 led in Germany. Australia differed: Road-150 Red size 62 led with 397,158 from 111 units.
- At least one Mountain-200 variant led or tied for monthly revenue in each of the 18 months from July 2012 through December 2013. December 2013's leader was Mountain-200 Silver size 38 at 139,200. Monthly results use 36 interior calendar months and retain ties.

## Reading the queries

| Query | Interpretation |
| --- | --- |
| 1 | Reconcile product coverage, units, sales and exception counts. |
| 2 | Compare the share of listed products with sales and the share of total revenue by category. |
| 3–4 | Rank products separately by recorded sales and units. Orders and buyers are distinct within each product. |
| 5–6 | Identify category leaders and compare subcategories, including groups with no sales. |
| 7 | Find cumulative sales shares. Exact top-N counts break ties by product number. |
| 8–9 | Separate low positive sales from products with no transactions. |
| 10 | Identify each country's revenue leader using current customer country. |
| 11 | Compare monthly leaders. The first and last months are partial. |
| 12 | Recalculate both rankings and sales per unit after removing financially flagged lines. |

## Limits and sensitivity

All-period results include 19 undated lines worth 4,922, which the monthly ranking excludes. Eight missing amounts are excluded from sums. Excluding all 35 financially flagged lines left both top-ten rankings unchanged. For example, the water bottle's sales fell from 21,245 to 21,210 while its unit rank remained first.

Amounts use source units. The extract does not specify a currency. Current product costs cannot establish historical margins, so the analysis ranks revenue and units without estimating profit.
