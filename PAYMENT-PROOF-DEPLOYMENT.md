# Screenshot-first UPI payment verification

Customers pay through the existing UPI app/QR, then upload a screenshot. No
customer UTR field remains. Only the seller can retrieve the private screenshot,
check funds in the bank account and approve or reject. The actual bank reference
is recorded by the seller at approval to preserve existing duplicate-credit
protection.

## Safe deployment

1. Inspect the current database schema, existing status transitions, verified UTR
   unique index, order privileges, seller-only authorization, and notification
   queue. The `seller_notification_events` migration must already be deployed.
2. Apply `supabase-payment-proofs.sql`. The migration adds a nullable timestamp
   and private RLS-protected receipt table; it does not rewrite existing orders,
   change inventory, change seller status transition rules or create a financial
   transaction. Existing legacy references remain valid. The only changes to
   existing RPCs are proof-aware guards/display flags and avoidance of duplicate
   proof notifications on seller verification. A new notification is queued for
   each screenshot resubmission after rejection.
3. Deploy the separate `store-payment-proof` Edge Function, retaining JWT
   verification and the existing Turnstile hostname/action checks. Do not redeploy
   the existing `store-verify` function, which handles checkout, reviews and
   custom enquiries. Its checked-in source records the already-live review fix.
4. Verify schema, grants, trigger configuration, and isolated function deployment;
   only then deploy the frontend. Test on staging or with clearly labelled
   synthetic data before accepting payments. Do not create a real order or send
   any payment merely for testing.
5. Verify on a subsequent legitimate checkout: seller receives proof-submission
   email and views screenshot in Seller Studio; customer receives proof-received
   acknowledgement (not a paid confirmation). Seller checks actual bank credit
   and enters unique bank reference, then marks Paid. Rejected proof can be
   uploaded again and generates a new email.

## Privacy

Receipts are compressed, privately stored outside the exposed API schema, and
never sent as email attachments or published in a storage bucket. The email
contains order metadata only. Only the authorized seller's RPC may retrieve
the image. Existing customer review notifications continue via the previously
deployed review trigger. Keep a receipt retention policy before scaling up.

## Local tests (no live transactions)

```sh
node tests/payment-proof.cjs
node tests/payment-proof-edge.cjs
```

Mocks verify the UI and isolated endpoint. They do not make a real payment,
store a real screenshot, verify bank credit, or test production CAPTCHA.
