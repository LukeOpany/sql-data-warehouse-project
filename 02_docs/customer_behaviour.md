# Customer behaviour in the Gold sales data

**Repeat buyers accounted for 37.14% of buyers and 77.02% of recorded sales.** They placed more orders and spent more per order. The data supports testing ways to encourage a second purchase, but it cannot tell us whether a campaign would cause higher spending.

Run [customer_behaviour.sql](../03_scripts/analysis/customer_behaviour.sql) as one script after Gold validation. The analysis counts one purchase per order number. It checks order ownership and reconciles buyers, orders, lines, units and recorded sales to Gold before reporting. Amounts use source units because the currency is unspecified.

## Purchase frequency and spending

| Observed orders | Buyers | Orders | Recorded sales | Sales per buyer | Average order value |
| --- | ---: | ---: | ---: | ---: | ---: |
| One | 11,619 | 11,619 | 6,746,719 | 580.66 | 580.66 |
| Two or more | 6,865 | 16,040 | 22,608,783 | 3,293.34 | 1,409.53 |
| All | 18,484 | 27,659 | 29,355,502 | 1,588.16 | 1,061.34 |

All 18,484 Gold customers placed an order. They averaged 1.50 orders each. Of the repeat buyers, 5,454 placed exactly two orders. The highest-spending quarter of buyers (4,621 customers) accounted for 22,181,189 or 75.56% of recorded sales. Equal spending can straddle quartiles because customer key breaks ties. These are observed totals, not lifetime value.

## Markets and baskets

| Customer country | Buyers | Repeat buyer share | Orders per buyer | Average order value | Bike orders including accessories |
| --- | ---: | ---: | ---: | ---: | ---: |
| United States | 7,482 | 23.23% | 1.23 | 992.63 | 49.82% |
| Australia | 3,591 | 71.87% | 1.87 | 1,348.61 | 40.05% |
| United Kingdom | 1,913 | 45.06% | 1.58 | 1,118.88 | 52.48% |
| Germany | 1,780 | 28.15% | 1.40 | 1,165.06 | 51.50% |
| France | 1,810 | 25.30% | 1.37 | 1,064.32 | 51.87% |
| Canada | 1,571 | 46.15% | 2.15 | 585.96 | 47.19% |
| Unknown | 337 | 0.00% | 1.00 | 673.06 | 66.67% |

Australia generated 9,059,991 in recorded sales from fewer than half as many buyers as the US, which generated 9,161,974. Australian buyers ordered more frequently and spent more per order. Canada led on orders per buyer but had the lowest average order value among known countries.

Of 15,205 bike orders, 7,247 also included accessories (47.66%) and 3,281 included clothing (21.58%). One order can count in both groups. The Australian accessory rate was 9.77 percentage points below the US rate. Test an accessory recommendation on Australian bike orders against a control group. Track accessory inclusion, order value and bike checkout completion. Check product availability and local assortments before attributing the gap to customer preference.

## When buyers returned

The first and last observed order dates were 29 December 2010 and 28 January 2014. A first observed order can belong to a customer who purchased before this extract. Timing measures exclude all 15 buyers with an incompletely dated order. Among 6,861 remaining repeat buyers, the median wait to a second order was 369 days and the mean was 397.5 days. Eight buyers placed two distinct orders on the same day.

With at least 90 days of follow-up, 889 of 15,653 eligible buyers (5.68%) placed a second order within 90 calendar days, including day zero. The full-period repeat share gives early buyers longer to return. Use the fixed window for comparisons of early repeat behaviour.

| First observed order year | Eligible buyers | Second order within 90 days | Rate |
| --- | ---: | ---: | ---: |
| 2010 | 14 | 0 | 0.00% |
| 2011 | 2,215 | 0 | 0.00% |
| 2012 | 3,224 | 47 | 1.46% |
| 2013 | 10,200 | 842 | 8.25% |

For eligible 2013 entrants, Canada led at 28.29% (292/1,032), followed by Australia at 19.72% (282/1,430). The US rate was 3.55% (157/4,424). Investigate changes in product mix and extract coverage before interpreting the annual increase as improved retention. The 2010 cohort covers only three days and late 2013 entrants lack sufficient follow-up.

As of 28 January 2014, 4,929 buyers last purchased 0–90 days earlier, 4,954 last purchased 91–180 days earlier and 8,586 last purchased over 180 days earlier. Given the long observed repeat interval, avoid labelling buyers as lost solely on a 90-day cutoff.

## Measurement notes and checks

- Queries 1–4 cover overall measures, frequency segments, order counts and spending quartiles. Divide recorded sales by orders for average order value and by buyers for spend per buyer.
- Query 5 uses current customer country. Queries 6–8 cover repeat intervals, fixed-window cohorts and recency. Query 9 measures category combinations within the same order using current product labels. Query 10 tests sensitivity to flagged lines. Query 11 splits eligible cohorts by country.
- All-period measures retain the 19 undated lines worth 4,922. This explains the difference from [monthly sales](monthly_sales_analysis.md). Eight missing amounts contribute no recorded sales, but their orders remain in the denominator.
- The 35 flagged financial lines affect 31 orders. Excluding those orders leaves 27,628 orders and changes average order value from 1,061.34 to 1,061.60. This sensitivity check does not correct the source data.
- In grouped outputs, NULL means the overall total and n/a means unknown country. No customer names or contact details are exported.
