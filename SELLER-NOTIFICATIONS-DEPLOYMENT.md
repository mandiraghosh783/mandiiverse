# Seller notification setup

The storefront uses the existing Google Apps Script email web app and Supabase notification queue. This update does not change the checkout, inventory, payment rules, customer order data, or existing screen layout.

## Deploy in this order

1. In the **existing** Apps Script project, replace the source with the full contents of `apps-script-notifications.gs`.
2. In Project Settings → Script properties, confirm **SELLER_EMAIL** is the seller's designated inbox. Keep **NOTIFICATION_SECRET** unchanged. Keep STORE_NAME as Mandiiverse.
3. Save, then Deploy → Manage deployments → Edit the existing web app → New version → Deploy. Do not create a different web app URL or edit the secret.
4. Once the web app is deployed, apply `supabase-seller-notification-events.sql` to the intended Supabase project. It adds event triggers and recognizes application-level notification failures for new events. No historical events are backfilled. Do not apply the SQL while the old Apps Script version is in use.
5. Verify the trigger definitions and queue. For a real future order, verify seller and customer mail reach their intended inboxes; do not create a real order or payment merely for testing.

## Notifications

- Seller: valid checkout/reservation, submitted payment proof, payment proof rejection and resubmission, verified payment, making, packed, shipped, delivered, cancellation/expiry, custom enquiry, new review, review invitation.
- Customer: keep existing paid/fulfilment/cancellation/review invitation updates, plus payment proof received or rejection. Unpaid checkout/cancellation and incoming custom enquiries/reviews are seller-only.
- Direct UPI bank transactions cannot be detected by this storefront. Payment submitted is **not** payment confirmed.
- Current live payment submission uses the existing payment reference. If the separately staged screenshot-payment migration is deployed later, review and coordinate its payment-proof queue logic so it also uses these event keys without sending duplicate alerts.
- Each event and recipient role has an independent deduplication key; retries can deliver the remaining recipient if the first send succeeds. Apps Script mail quotas and network/service failures may delay delivery.

## Local test

`node tests/seller-notifications.cjs` runs a mock of the Apps Script API. It sends no real email. SQL deployment and live delivery still need verification.
