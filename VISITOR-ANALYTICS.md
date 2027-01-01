# Mandiiverse — visitor analytics and legacy order archive

## Installation

1. Apply `supabase-store-analytics.sql` and then `supabase-store-analytics-rpc-hardening.sql` (already applied to project `ayuxqavpjcratehdycjp` on 2027-01-01).
2. Publish the updated `index.html` via the existing GitHub Pages workflow.
3. Open Seller Studio → Analytics, choose 7, 30, or 90 days, and refresh.

Only the live Mandiiverse GitHub Pages origin records analytics; local previews and other hosts do not send activity. Existing orders, inventory, payment proof verification, customer tracking, and notifications are not changed.

## Metrics

- **Daily unique browser visits:** one random daily browser identifier, India Standard Time. Date-range total sums day-level counts, not unique individuals across the range.
- **Product views:** one per browser/product/day when a product image is at least half visible for 800 ms or its card is clicked.
- **Checkout openings:** browser/day opening a nonempty bag or initiating checkout.
- **Unfinished checkout visits:** checkout openings on a prior date with no order-created signal that day. Same-day sessions are not yet considered unfinished. This is a browser-day approximation, not individually identified carts.
- **Unpaid orders over 24 hours:** actual nonlegacy pending/cancelled orders created since tracking began, at least 24 hours old, without confirmed payment, screenshot, or reference.
- **Order-to-payment conversion:** confirmed paid orders divided by created orders in the selected creation-date cohort, including later payment confirmation.
- **Paid orders per 100 visits:** paid order count / daily browser visits × 100. This is an aggregate estimate and not individual visitor conversion; it can exceed 100 for repeat purchasers.
- Before the first tracked visit, no history is fabricated. Analytics are approximate; browser resets, opt-outs, blocked requests and automated traffic may affect them.

The analytics database stores daily rotating random UUIDs, product IDs/names, and boolean checkout flags, without recording customer identity, order identifier, IP address, or payment details in the analytics tables. Public functions are invoker wrappers for narrow routines in a non-exposed schema. Anonymous users can insert validated anonymous analytics events but cannot read records. Only the authenticated seller can read aggregate reports. Visitors can opt out in the Privacy section; Global Privacy Control and Do Not Track are honored.

## Legacy cleanup

The order history has a read-only Legacy archive for cancelled or over-24-hour pending orders with `inventory_items IS NULL` and no payment evidence. No rows are removed or status/inventory changed. A legacy order receiving proof or payment is no longer classified into the archive. Paid/active orders with payment evidence remain visible. All orders remain available in CSV export and existing customer tracking.

## Checks

- Database: deduplication, invalid product rejection, checkout flags, authenticated seller guard and summary aggregation verified using rolled-back synthetic events. No synthetic analytics remain.
- Verified grants, private table access blocked, no analytics findings in Supabase security advisor.
- Node: `node tests/store-analytics.cjs` and existing `node tests/payment-proof.cjs`.
- Visual end-to-end browser test was attempted but Chromium executable was unavailable in the execution environment. Verify layout on desktop and mobile after deployment.
