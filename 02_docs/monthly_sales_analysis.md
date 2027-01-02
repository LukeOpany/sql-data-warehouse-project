# How do monthly sales vary by product category and customer country?

Bikes accounted for 96.46% of dated recorded sales. December 2013 was the strongest month at 1,874,128, up 93,440 (5.25%) from November. Bikes contributed 90,271 of the increase, clothing added 4,650 and accessories fell by 1,481.

The national trends differed. Australian and UK bike sales together increased by 99,006, more than offsetting the US decline of 54,071. The US still had the highest December bike sales.

| Bike sales by customer country | November 2013 | December 2013 | Change |
| --- | ---: | ---: | ---: |
| United States | 633,737 | 579,666 | −8.53% |
| Australia | 391,656 | 442,741 | +13.04% |
| United Kingdom | 191,355 | 239,276 | +25.04% |
| Germany | 187,685 | 195,249 | +4.03% |
| France | 146,294 | 182,345 | +24.64% |
| Canada | 122,363 | 113,636 | −7.13% |
| Unknown | 10,284 | 20,732 | +101.59% |

Both months have orders on every calendar day and no flagged financial lines. This comparison alone cannot establish seasonality.

## What drove the difference between the two largest markets?

Across all dated lines, Australia led US bike sales by 64,032. The US lead in accessories and clothing more than offset that difference, putting the US ahead by 101,978 in recorded sales overall.

| Customer country | Bikes | Accessories | Clothing | Recorded sales |
| --- | ---: | ---: | ---: | ---: |
| United States | 8,787,397 | 248,356 | 126,189 | 9,161,942 |
| Australia | 8,851,429 | 138,491 | 70,044 | 9,059,964 |
| United Kingdom | 3,280,329 | 76,512 | 32,157 | 3,388,998 |
| Germany | 2,808,337 | 62,133 | 23,537 | 2,894,007 |
| France | 2,551,103 | 63,168 | 26,962 | 2,641,233 |
| Canada | 1,821,196 | 103,321 | 53,099 | 1,977,616 |
| Unknown | 211,866 | 7,749 | 7,205 | 226,820 |
| **Total** | **28,311,657** | **699,730** | **339,193** | **29,350,580** |

Unknown-country sales exceed the US lead. Investigate those 871 lines before treating the country ranking as definitive. Components has no recorded lines, so it is absent from the sales-driven breakdown.

## Measure definitions

Run [monthly_sales.sql](../03_scripts/analysis/monthly_sales.sql) as one script after Gold validation. Each source row represents a sales line. Use the latest product category and customer country, not historical attributes or shipping destination.

| Measure | Calculation and interpretation |
| --- | --- |
| Recorded sales | Sum Gold sales_amount in source units. No currency is assumed. NULL amounts are excluded and counted separately. Preserve disputed values pending review. |
| Sales lines and units | Count rows and sum quantity. An order can contain multiple lines. |
| Orders and customers | Count distinct order numbers and customer keys within each group. Recalculate for subtotals because groups can overlap. |
| Monthly change | 100 × (current / prior − 1) for the same category and country in consecutive calendar months. Suppress if the prior group is absent or zero, either group has missing amounts, or either month extends beyond the extract. |
| Financial exceptions | Count lines with missing or nonpositive quantity, price or amount, or amount different from quantity × price. This count includes missing amounts. |

## Reading the five result sets

1. Reconcile all 60,398 lines. The 60,379 dated lines total 29,350,580. Another 19 lines worth 4,922 have no usable order date. Together they reconcile to 29,355,502.
2. Inspect 38 calendar months. Orders span 29 December 2010 to 28 January 2014. Treat the first and last months as partial. Observed days indicate activity, not proof of complete ingestion.
3. Compare 431 observed month/category/country groups. Missing combinations are not imputed as zero. The Gold quality check also counts eight undated groups.
4. Read dated category and country totals. NULL grouping labels indicate subtotals, while n/a means unknown.
5. Inspect monthly category and country subtotals separately. Adding the two breakdowns together would double-count sales.

Eight amounts are missing, four each in July and October 2013. Of 35 financial exceptions, 34 have dates. Revisit affected comparisons when source corrections become available.
