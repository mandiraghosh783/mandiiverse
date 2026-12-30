# Screenshot-first UPI payment verification

This branch keeps direct UPI and replaces the customer's mandatory UTR field with
a payment screenshot upload. It does not add a payment gateway or change the
recipient, order total, shipping, stock reservations, or existing orders.

## Deployment sequence (do not merge frontend first)

1. Inspect the actual Supabase production schema and definitions of
   `resume_store_payment`, `submit_store_payment`, `manage_store_order`,
   `is_store_seller`, `list_stale_store_orders`, and the notification queue.
   Check that the existing production table privileges still restrict direct
   order updates to the seller's permitted columns. Back up the affected
   definitions and test the migration against a staging database before
   applying to production.
2. Apply `supabase-payment-proofs.sql` as a migration. It adds a nullable
   timestamp and a private image table, preserves the existing UTR RPC for
   older clients, and does not rewrite historical orders. It never marks an
   order Paid during upload.
3. Deploy the updated `supabase/functions/store-verify/index.ts` preserving
   all existing function configuration and secrets. Check the deployed
   function for any changes not reflected in GitHub before replacing it.
   The existing Turnstile verification is reused for `payment_proof` uploads.
4. Verify in a staging environment with synthetic orders/screenshots:
   - valid screenshot -> Pending Payment, one notification queue entry,
     no public image URL, and a successful response;
   - duplicate upload -> idempotent response, no second notification;
   - wrong order/email, malformed JPEG, large body, paid/cancelled order,
     and anonymous screenshot reads -> rejected;
   - authenticated non-seller screenshot read/verify/reject -> rejected;
   - seller screenshot viewing; seller reject allows customer to re-upload;
   - seller explicit bank-credit verification with actual unique 12-digit UTR
     -> Paid, normal paid notification, paid_at and dispatch estimates;
   - an already verified bank UTR cannot confirm another order;
   - legacy UTR checkout, checkout CAPTCHA, custom enquiries, review uploads,
     shipping, gift notes, stock and navigation still work.
5. Only after successful tests, merge the frontend and verify the live site.

## Privacy and operational notes

Screenshots are resized/re-encoded in the browser, not placed in a public bucket,
and never included in email/WhatsApp notifications. The private table has no
direct customer/seller access; the seller-only RPC returns a single matched
image. Only a seller with a matching bank credit can mark the order Paid, and
the actual bank UTR is entered by the seller (not the customer) to preserve the
existing duplicate-credit protection.

An order's first proof submission uses the existing `payment_submitted`
notification event. Repeat uploads after rejection are shown in Seller Studio;
the existing notification queue deduplicates this event per order. Confirm the
existing notification script's wording with a test. Receipts remain private
until the order is deleted or a pending screenshot is rejected. Define a
retention schedule before scaling up. Never use a real customer's receipt as
test data.

## Local UI checks

Run `node tests/payment-proof.cjs`. Tests mock Supabase and DOM elements; they
do not verify the real database, CAPTCHA, notification delivery or a bank payment.
