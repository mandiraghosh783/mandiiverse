# Mandiiverse private notification service

The private Google Apps Script scheduled worker became the live sender on 1 January 2027, after the owner confirmed receipt of the two migration test emails. All new store notification events use this worker.

- Account, sender, seller inbox and reply-to: `mandiiverse@gmail.com`.
- Deployed code: `apps-script-private-notifications.gs`. The Google Apps Script project is owned by the business Gmail account. Do not deploy it as a public web app.
- Applied database migration: `supabase-private-mail-polling.sql`. It is an already-applied, one-time migration, not an installer that should be rerun on production.
- Scheduling: time-driven `pollMandiiverseNotifications` trigger every five minutes, installed by `installMandiiversePolling`.
- Credentials: the random private `POLL_TOKEN` lives only in Apps Script properties; its SHA-256 verifier lives in a restricted database table. Never copy either credential into this repository, logs or client code. The Supabase publishable key in the source is not a worker credential.
- Queue: new events are leased and acknowledged privately, with a bounded retry schedule and per-recipient deduplication. A Gmail-accepted email does not guarantee its placement in a recipient's inbox.
- Payment screenshots remain private in Seller Studio. The email alerts the seller to inspect the proof and confirm the bank payment manually.

## Operations

Seller Studio's notification list shows queue state and delivery attempts. A five-minute delay is normal; failures may retry after 15 minutes. Review the Apps Script execution log and the timestamp in `mandiiverse_private.mail_worker_config.last_poll_at` when troubleshooting. Test without customer data by enqueueing one `test_only=true` row in `mandiiverse_private.mail_poll_jobs` from the authorized database administration interface. The worker sends two test messages solely to the business inbox.

The legacy webhook is retained only as an inactive rollback resource; its automatic retries are disabled while the private worker is enabled. Older notifications with unknown historic delivery status must not be automatically resent, to avoid duplicate customer emails. Do not blindly disable or rerun the migration: a rollback must preserve private queued jobs and prevent duplicates.

The Seller Studio sign-in account and infrastructure ownership are separate from the notification sender. Changing those requires an independent account migration with normal email confirmation.
