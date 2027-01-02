# CRM sales cleaning rules for Silver

Run the entire [sales profile](../04_tests/profile_bronze_crm_sales_details.sql) in one session. It uses temporary tables and leaves Bronze unchanged. Results below describe this extract. Proposed adjustments are previews until the business rules are confirmed.

## Preserve the order line

Queries 1–4 found 60,398 lines across 27,659 orders, 18,484 customers and 130 products. All identifiers are populated. Each order and product pair occurs once. Keep all lines. Investigate future repeats with the source owner because the extract has no line number. No order has conflicting customer IDs or multiple valid order dates.

## Dates and monthly reporting

Queries 5–7 require eight digits and a valid calendar date using TRY_CONVERT with style 112. Preserve the raw integers in Bronze. Replace invalid dates with NULL in Silver and flag future order dates. Review orders placed after shipment or after their due date. Track late shipments separately. All shipment and due dates parsed and the sequence checks returned zero exceptions among comparable dates.

There are 19 invalid order dates across 15 orders, including 17 zeros, 32154 and 5489. The earlier product profile counted 5489 as a date in year 5489. Strict parsing catches all 19. The draft loader's CAST can fail on impossible eight-digit calendar dates. Use TRY_CONVERT instead.

Queries 14–15 compare two reporting choices.

- Baseline: retain 19 undated lines with proposed sales of 4,992 in a separate bucket. The dated subtotal is 29,351,258. Do not assign a month from shipment or due dates.
- Optional recovery: if the source confirms that order date applies to every line, use the sole valid date for the same order and customer when it passes chronology checks. Record the inference. This would recover 16 lines worth 4,958. Keep three lines on SO64339 and SO65340 undated, worth 34. Do not apply this rule silently.

## Amounts and reconciliation

Queries 8–11 found positive quantities from 1 to 10. Of the 60,398 lines, 60,363 pass the amount checks. Review the other 35 before publishing adjusted revenue.

| Exception | Lines | Proposed treatment |
| --- | ---: | --- |
| Missing or negative unit price | 7 missing, 5 negative | Derive from reliable positive sales divided by quantity. Use decimal arithmetic and check rounding. |
| Missing or nonpositive sales | 8 missing, 2 zero, 3 negative | Recalculate from reliable quantity and unit price only after ruling out returns and free items. |
| Positive sales differ from quantity times price | 10 | Check discounts and confirm which field is authoritative. |

The draft procedure assumes quantity times absolute unit price takes precedence when amounts disagree. It uses integer division to derive prices. The preview reconciles arithmetically for this extract, but cannot establish intent. The raw sum excludes NULL amounts. It rises from 29,355,502 to 29,356,250 under the draft rules, a change of +748. Retain source evidence and flag unresolved exceptions rather than overwriting them automatically.

## Reporting joins

Queries 12–13 use the latest CRM records and normalized ERP keys. All sales lines match exactly one customer and product. No ERP lookup is missing or ambiguous for these lines. Location records exist for 871 lines with blank or NULL country. Preserve the sales and group those lines under an explicit unknown country label.

After loading, verify line counts and sales totals before and after dimension joins. Monthly totals plus the undated bucket must equal the approved all-period total. Record any changes to the draft calculation or recovery policy.
