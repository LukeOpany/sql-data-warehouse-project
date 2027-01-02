# Advanced sales trends, 2011–2013

Recorded sales fell 17.43% in 2012 and rose 179.76% in 2013. More orders drove the recovery. The average order value fell in both years, and a change in the mix of orders helps explain the 2013 decline.

Run [sales_trends.sql](../03_scripts/analysis/sales_trends.sql) in one session after Gold validation. Amounts are in source units. The analysis uses order dates, current product categories and customer countries.

## Annual performance

| Year | Distinct orders | Buyers | Units | Recorded sales | Sales change | Average order value |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2011 | 2,216 | 2,216 | 2,216 | 7,075,088 | — | 3,192.73 |
| 2012 | 3,269 | 3,255 | 3,397 | 5,842,231 | −17.43% | 1,787.16 |
| 2013 | 21,287 | 17,427 | 52,807 | 16,344,200 | +179.76% | 767.80 |

Orders increased 47.52% in 2012, but average order value fell 44.02%. In 2013 orders grew 551.18%, enough to outweigh a 57.04% fall in average order value. Query 7 splits each change into two arithmetic effects. First apply last year's average value to the change in order count. Then apply the change in average value to this year's orders. The split is descriptive and depends on this ordering.

### Why the average fell

Every dated order in 2011 and 2012 contained a bike. In 2013, orders without a bike accounted for 54.41% of orders. Their average value was 50.58, compared with 1,623.90 for orders containing bikes. The latter also declined from 1,787.16 in 2012.

| 2013 order type | Orders | Recorded sales | Missing amounts |
| --- | ---: | ---: | ---: |
| Includes a bike | 9,704 | 15,758,316 | 2 |
| No bike on dated lines | 11,583 | 585,884 | 6 |

Track order value separately for these groups. Confirm whether the source began capturing standalone accessories and clothing orders in 2013 before interpreting the change as a shift in customer preferences. Basket revenue includes every dated item in a bike order. Category revenue counts only the items in that category.

## Where growth came from

Of the 10,501,969 increase in 2013, bikes contributed 9,514,264 (90.60%), accessories 665,106 and clothing 322,599. The largest country increases were the US (+3,810,022), Australia (+2,210,329) and the UK (+1,408,670). Unknown country contributed 214,353 of the increase. Category and country are two views of the same sales and must not be added together.

## Momentum and recurring patterns

- December 2013 was the highest recorded month at 1,874,128, up 5.25% from November and 200.12% from December 2012. The trailing three-month average was 1,775,881.67. October in that window had four missing amounts.
- Q4 led all three years at 2,038,066 in 2011, 1,697,497 in 2012 and 5,327,645 in 2013. Q4 2013 includes four missing amounts.
- December averaged 126.47 on an index where 100 is each year's monthly average. June averaged 119.93 and March 78.69. June and December were above average in each year. The monthly peak was June in 2011 and December in both subsequent years.
- Use June and Q4 as planning hypotheses. Only three years are available, and growth within a year can lift late-year indices even without seasonal demand. Check additional years and product availability before making inventory commitments.

## Coverage and reconciliation

| Period | Lines | Recorded sales |
| --- | ---: | ---: |
| January 2011 through December 2013 | 58,395 | 29,261,519 |
| Partial December 2010 and January 2014 | 1,984 | 89,061 |
| Undated | 19 | 4,922 |
| **Gold total** | **60,398** | **29,355,502** |

The 36 interior months cover complete calendar boundaries. Observed sales days do not establish source completeness. The calendar preserves gaps, and no missing sales amount is imputed. July and October 2013 each have four missing amounts. Monthly and quarterly growth rates are suppressed when either period has missing amounts. Annual changes and moving windows use recorded sums with missing counts shown. Excluding the 34 flagged interior lines changes 2013 growth from 179.76% to 179.71%. One additional flagged line is undated.

## Query guide

| Query | Use |
| --- | --- |
| 1 | Reconcile Gold joins and separate partial and undated lines. |
| 2 | Compare each month with the prior month and the same month a year earlier. |
| 3 | Track cumulative sales and the running total since January. |
| 4 | Smooth monthly volatility with a trailing three-month average and rolling twelve-month sum. |
| 5 | Compare adjacent quarters with three observed months. |
| 6 | Compare years with twelve observed months. Count distinct buyers and orders within each year. |
| 7 | Separate the effects of order count and average order value. |
| 8 | Compare months relative to each year's average, weighting years equally. |
| 9 | Measure category and country shares and changes from the previous year. Absent groups have no prior comparison. |
| 10 | Identify annual peak and trough months, retaining ties. |
| 11 | Recalculate growth after excluding lines with missing, nonpositive or inconsistent financial values. |
| 12 | Compare the share and value of orders with and without bikes. |
