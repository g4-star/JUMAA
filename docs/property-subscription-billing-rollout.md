# JUMAA owner-level subscription billing rollout

This implementation is prepared on `feature/owner-level-subscription-access`. It is **not deployed** to the live Supabase project by this branch.

## Approved billing model

- One property-owner account has one subscription covering all properties owned by that account.
- The system sums the monthly rent of every rentable unit across all of the owner's properties. Vacant units count; tenant occupancy and actual rent collection do not affect the subscription calculation.
- The owner is charged KSh 200 for every started KSh 20,000 of combined monthly rental value:
  `200 * ceil(total_monthly_rental_value / 20000)`.
- Examples: KSh 50,000 rental value = KSh 600; KSh 100,000 = KSh 1,000; KSh 200,000 = KSh 2,000; KSh 300,000 = KSh 3,000. A zero-value portfolio has no fee.
- Each unit stores its own positive `monthly_rent`. Registration forms ask for a default per-unit rent and apply it to the initial units; owners can edit units individually later.
- An owner-level account has one monthly billing date. Rent/property changes recalculate the upcoming price, not the already-paid period. The new price applies at the next renewal.
- Existing account credit is applied automatically when a renewal becomes due. Partial credit reduces the amount payable; verified overpayments remain as owner-level credit and fund future months automatically.
- A payment can cover multiple months. The ledger records the payment, the fee allocation, the credit left and the next due date. Webhook settlement is idempotent.

## Rent-data completeness

A live schema audit found **199 existing units with no positive monthly rent recorded**. The migration does not assume or invent rent amounts.

- Existing owners see a rent-setup warning and a page to enter the monthly rent for each unit.
- Until every unit has a positive rent, JUMAA preserves the last complete subscription price and does not calculate a new price from incomplete data.
- Existing owners with a legacy subscription keep their latest existing trial/paid-through date. When rent setup is completed, an already-expired due date restarts the 24-hour payment grace window.
- New owners who have not previously completed rent setup begin their 30-day trial when all their unit rents are first recorded.
- New property registration and unit creation require a positive monthly rent, preventing new incomplete rent records through the updated app.
- The bulk rent update RPC verifies that every submitted unit belongs to the signed-in owner and updates all submitted units in one database transaction.

## Billing and payment allocation

- Subscription billing is monthly.
- Owners may pay the amount due or a larger amount.
- Example: KSh 2,000 due, KSh 3,000 paid: KSh 2,000 funds the month and KSh 1,000 remains as credit.
- Next month: KSh 2,000 fee less KSh 1,000 credit = KSh 1,000 payable.
- If the owner pays KSh 1,500, the month is funded and KSh 500 remains as credit. The following KSh 2,000 renewal then requires KSh 1,500.
- Partial payments do not extend a billing month. They remain in the account balance until a full month is funded.
- Only a verified successful Paystack webhook can settle a payment. Failed, pending or reversed transactions do not restore access or create credit.
- The new owner-level ledger is separate from the old property-level payment history. Legacy subscription rows and receipts remain preserved for audit.

## Legacy subscriptions and historical credit

- The migration stops the old property-scoped trigger from creating additional subscriptions for every new property.
- Existing property-scoped subscriptions and payments are preserved as historical records. The owner-level account carries forward the latest legacy paid-through/trial-through date across the owner's existing property subscriptions.
- Previously administrator-approved legacy credit is transferred once into the owner wallet and zeroed in the old property rows to prevent double spending. Unreviewed legacy credit remains quarantined for the new owner-level administrator review.
- If an already-created legacy Paystack checkout completes after cutover, the webhook transfers that verified payment into the owner-level wallet and marks the old payment row as settled; it does not extend a second property-scoped subscription.
- Historical legacy credit is not automatically treated as verified owner credit. It remains pending review because the previous property payment flow could record a payment as both a paid period and credit.
- The JUMAA administrator can review the combined pending legacy credit for an owner, approve an amount (including zero), enter an audit reason, and transfer only the approved amount into the owner wallet. The review is recorded in an adjustment table and ledger.
- Do not delete or rewrite legacy payment rows during this cutover.

## Suspension, messaging and temporary access

- A subscription is due at its scheduled monthly renewal date.
- The owner receives a 24-hour payment grace period after the due time. If the amount remains unpaid after that period, the database access-mode function and scheduled maintenance worker restrict the account.
- A restricted property owner can access **Subscriptions, Messages and Settings**.
- Landlords and tenants connected to that owner can access **Messages and Settings** while the owner's subscription is restricted.
- The restriction does not delete tenant, rent, payment, receipt, conversation or audit history.
- A verified payment that funds the outstanding month automatically restores the owner, landlord and tenant access. The app refreshes the server access mode every 30 seconds while the dashboard is open.
- The owner continues to use the existing **Contact JUMAA Owner** page in Settings to send an Account Suspension Request and explain the payment difficulty.
- The JUMAA platform owner can grant temporary access from the request details screen or the owner subscription administration screen. The administrator enters 1–365 days and a reason. The approval, administrator, start and expiry are recorded.
- Temporary access does not erase debt or count as payment. If the expiry is reached without a verified payment, the account is restricted again. A verified payment before expiry clears the extension and restores normal billing access.

## Notifications and Pay Now

- A pricing/rental-value change creates one owner notification when the upcoming billing information changes. The current paid period is not repriced.
- Reminder milestones: 7 days before renewal, 3 days before, 1 day before, on the due date, 24 hours overdue/suspension, and 24 hours before a temporary extension expires.
- Reminder delivery uses the owner notification centre, phone push and email.
- Reminder email and push include a secure Paystack checkout link for the amount currently due. The in-app reminder opens the same payment link. The owner can also open Subscriptions and choose a different amount to prepay.
- A unique reminder event key prevents duplicate in-app reminder records. Obsolete reminders are cancelled when payment advances the billing period or an extension changes.
- A reminder is not considered delivered until the in-app, push and email steps have completed; failed deliveries remain retryable.

## Important implementation and deployment order

1. Review the migration history and confirm `20261123150000_property_subscription_billing.sql` is applied before `20261210120000_owner_level_subscription_billing_and_access.sql`. The new migration relies on the legacy-credit audit columns introduced by the earlier migration.
2. Apply both migrations to a staging project first. The new migration creates owner-level tables, policies, triggers, access RPCs, credit-review RPCs and the minute-level maintenance job when `pg_cron` is available.
3. Deploy these Edge Functions after the migrations:
   - `initialize-owner-subscription-payment`
   - retired `initialize-subscription-payment` (returns HTTP 410 so old clients cannot start a property-scoped charge)
   - updated `paystack-webhook`
   - updated `subscription-reminders`
   - existing `send-jumaa-notification` (retain the configured notification webhook)
4. Confirm Edge Function secrets are present:
   - `PAYSTACK_SECRET_KEY`
   - `SUBSCRIPTION_REMINDER_CRON_SECRET`
   - `BREVO_API_KEY` and `EMAIL_FROM`
   - `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`
   - standard Supabase URL, anon key and service-role key
5. Schedule the updated `subscription-reminders` Edge Function every 5 minutes. One secure `pg_cron`/Vault approach is:
   - Store the project URL, service-role key and the same random reminder secret in Supabase Vault. Do not put any of these secret values in Git.
   - Set the Edge Function secret `SUBSCRIPTION_REMINDER_CRON_SECRET` to that same random reminder secret.
   - Schedule a `net.http_post` call to `<project-url>/functions/v1/subscription-reminders` every 5 minutes with `Authorization: Bearer <service-role-key>`, `x-subscription-cron-secret: <same-secret>`, and body `{}`.
   - Confirm the job runs and that successful/failed reminder events update their delivery timestamps.
6. Configure Paystack's `charge.success` webhook to call the deployed `paystack-webhook` Edge Function.
7. Build and distribute the updated app only after the migration and functions are ready. Older app versions still use the legacy property subscription screens; avoid collecting new subscriptions through those screens after cutover.
8. Do not run production billing or suspension tests using real owners. Use staging test accounts and test payment references.

## Required staging test matrix

- One owner registers Greenview (10 × KSh 10,000) and Betterly (5 × KSh 20,000): combined rental value KSh 200,000 and one KSh 2,000 subscription.
- Add a third property: combined rental value and upcoming fee update once; current paid period remains unchanged; owner receives one notification.
- Add/remove units and edit rents; verify one owner-level total across all properties.
- Confirm vacant units count and tenant deletion does not reduce rental value.
- Confirm missing rent units are shown, do not lower the last complete price, and must be completed before a new price is calculated.
- Confirm rent setup starts a 30-day trial for a new owner, while existing owners keep legacy paid/trial dates.
- Test pricing boundaries: KSh 20,000 → KSh 200; KSh 20,001 → KSh 400; KSh 40,000 → KSh 400; KSh 40,001 → KSh 600.
- Test KSh 2,000 due and KSh 3,000 paid: KSh 1,000 credit. Next month, KSh 1,000 credit plus KSh 1,500 payment funds one KSh 2,000 month and leaves KSh 500 credit.
- Test partial payment, multiple prepaid months, credit-only renewal, failed payment, reversed payment and replayed webhook.
- Verify reminder delivery at 7, 3, 1 and 0 days, after 24 hours overdue, and before extension expiry. Verify each channel and duplicate retry behaviour.
- Verify Pay Now opens Paystack from email, push and in-app notification.
- Verify suspension occurs only after the due time plus 24 hours; owner retains Subscriptions/Messages/Settings; landlord and tenant retain Messages/Settings.
- Verify an administrator can grant temporary access, the expiry re-suspends an unpaid account, and successful payment restores access automatically.
- Verify historical legacy credits remain pending until reviewed and only the approved amount enters the owner wallet.
- Verify legacy rent/payment/receipt/conversation/audit records remain unchanged.

## Deployment status

No production migration, Edge Function deployment, Paystack configuration or scheduled reminder delivery has been performed by this branch. The live project currently has 199 units without positive monthly rent recorded, so rent setup and staging validation are mandatory before enabling owner-level billing.
