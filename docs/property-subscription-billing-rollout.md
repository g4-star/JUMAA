# JUMAA owner-account subscription billing rollout

This rollout replaces separate property subscriptions with **one monthly subscription per property-owner account**. It is prepared on `feature/owner-account-subscription-lifecycle`. It has not been applied to the live Supabase database and no Edge Functions have been deployed from this branch.

## Agreed pricing policy

- Every owner has one subscription covering all properties registered to that owner account.
- The rental-value base is the sum of the monthly rent of every unit across all of the owner's properties.
- Occupied and vacant rentable units both count.
- Each unit stores its own monthly rent; units in one apartment do not have to share a rent amount.
- The monthly subscription is KSh 200 for every KSh 20,000 band:
  - KSh 1–20,000: KSh 200
  - KSh 20,001–40,000: KSh 400
  - KSh 40,001–60,000: KSh 600
  - and so on, without a cap.
- Zero rental value produces no subscription charge.
- The amount is calculated as `200 * ceil(total_monthly_rent / 20000)`.
- Changes to properties, units or unit rent are recorded immediately but affect the subscription fee at the next renewal. The owner is notified when the upcoming rental value or fee changes.
- Existing property-scoped subscription and payment rows are retained as historical records. The new owner-level subscription is the canonical billing account.

## Billing, wallet and payment allocation

- A new owner account starts with one 30-day account-level trial. Existing owners keep the furthest existing property subscription/trial end date, with at least a 30-day transition from rollout.
- Owners can pay the exact amount due, make a partial payment or pay more than the monthly fee.
- A verified payment first reduces the current outstanding monthly charge. Any amount left over is stored as advance subscription credit.
- At renewal, available credit is automatically applied to the new monthly fee. Unused credit remains in the wallet.
- Example: KSh 2,000 fee, KSh 3,000 payment: KSh 2,000 is applied and KSh 1,000 remains as credit. At the next KSh 2,000 renewal, the owner owes KSh 1,000.
- If the owner then pays KSh 1,500, the remaining KSh 1,000 is settled and KSh 500 becomes credit. The following KSh 2,000 renewal then requires KSh 1,500.
- Every charge, payment, credit creation, credit application, adjustment and suspension is recorded in the owner subscription ledger.
- Paystack webhook settlement verifies the successful KES charge and is idempotent. Failed or abandoned checkout attempts never create credit or restore access. Refund/reversal event handling is not included in this first billing rollout and must be implemented before subscription refunds are offered.
- Historical credit from the old property subscription system is quarantined as `legacy_credit_amount`; it is not automatically spendable. The JUMAA platform owner can approve a reviewed amount with a reason, which is added to the new wallet and audit ledger. Previous property payment records remain visible to owners.

## Reminders, suspension and restoration

The reminder worker must run every five minutes so the 24-hour suspension deadline is not delayed by a daily schedule.

- 7 days before renewal: early reminder.
- 3 days before renewal: reminder.
- 1 day before renewal: reminder.
- On the renewal date: payment due reminder.
- 12 hours after the due time: overdue warning.
- 24 hours after the due time: suspend the subscription if the outstanding balance remains and no temporary access extension is active.
- In-app notifications, phone push notifications and email are used. Subscription notifications include a Pay Now action that opens the owner subscription page in JUMAA.
- A verified payment that clears the full outstanding balance automatically restores normal account access.
- Partial payment reduces the balance but does not restore a suspended account until the outstanding amount is fully cleared.
- Existing financial records, receipts and historical information are never deleted by subscription suspension.
- Database write guards reject owner, landlord and tenant writes against suspended properties (except messaging, notifications and the existing account-support request path). Restrictive RLS policies also block reads/writes on the property-linked booking, maintenance, rent collection and operational financial tables. The existing RLS rules for property/unit/tenant context, conversations and notifications remain in place so subscription breakdowns and messaging can still work.

## Suspended account access

A subscription suspension is separate from a manual platform-administrator suspension.

- Property owner: Messages, Subscriptions and Settings remain available.
- Landlord: Messages and Settings remain available.
- Tenant: Messages and Settings remain available.
- During a temporary administrator-approved extension, normal access is restored until the selected expiry date.
- If the extension expires with an unpaid balance, the account automatically returns to restricted mode.
- The existing **Contact JUMAA Owner** Settings flow is reused. Owners can select **Request temporary account access** and explain why they cannot currently pay.
- The JUMAA platform owner receives an administrator notification and reviews the request from Owner Subscriptions.
- Approval requires an expiry date and an administrator reason. The outstanding subscription balance is not erased or moved.
- The owner receives an approval/decline notification. Extension decisions are audited.

## Property registration

- Both first-time apartment registration and adding another property to an existing owner account ask for a separate monthly rent for every unit before saving.
- The property and all units are inserted through one database RPC transaction. A failed unit insert cannot leave a half-created property.
- New unit inserts and rent edits reject a zero or negative monthly rent.
- Existing zero-rent units are not deleted or silently assigned an invented rent; owners must enter the real rent when updating those units.

## Database and Edge Function files

- `supabase/migrations/20261123150000_property_subscription_billing.sql`: legacy property billing structures retained for historical transition and existing pending webhook settlement.
- `supabase/migrations/20261210100000_owner_account_subscription_billing.sql`: owner-level subscription, pricing, credit ledger, access extension, access-state RPC, property registration RPC and reminder-event schema.
- `supabase/functions/initialize-owner-subscription-payment/index.ts`: authenticated owner-only Paystack checkout for any positive payment amount.
- `supabase/functions/initialize-subscription-payment/index.ts`: old property-scoped checkout returns HTTP 410 to prevent new legacy charges.
- `supabase/functions/paystack-webhook/index.ts`: settles owner-level payments atomically and retains the legacy webhook path for old pending payments.
- `supabase/functions/subscription-reminders/index.ts`: owner-level reminders and 24-hour suspension worker.
- `supabase/functions/send-jumaa-notification/index.ts`: Pay Now / review-request routes in push and email notifications.

## Flutter files

- `lib/services/owner_subscription_pricing.dart` and its tests: pricing formula.
- `lib/screens/owner/owner_subscription_page.dart`: one owner wallet, combined property breakdown, Paystack payment and old/new payment history.
- `lib/screens/owner/contact_jumaa_owner_page.dart`: adds the temporary subscription access request to the existing Contact JUMAA Owner flow.
- `lib/screens/jumaa_owner/jumaa_owner_subscriptions_page.dart`: owner-level subscription administration and legacy credit review.
- `lib/screens/jumaa_owner/jumaa_owner_subscription_requests_page.dart`: approve/decline temporary access requests with an expiry date.
- `lib/screens/landlord/landlord_dashboard.dart` and `lib/main.dart`: subscription-restricted navigation for owner, landlord and tenant roles.
- `lib/services/notification_service.dart`, owner notifications and platform URL configuration: route push, local and email Pay Now actions to the subscription screen.

## Required secrets and schedule

Before deploying the reminder worker, confirm these secrets exist in the target Supabase project:

- `PAYSTACK_SECRET_KEY`
- `SUPABASE_ANON_KEY`
- `BREVO_API_KEY`
- `EMAIL_FROM` (a verified sender address)
- `FIREBASE_PROJECT_ID`
- `FIREBASE_CLIENT_EMAIL`
- `FIREBASE_PRIVATE_KEY`
- `SUBSCRIPTION_REMINDER_CRON_SECRET`

Schedule `subscription-reminders` every **5 minutes** using Supabase Cron or an external scheduler. The request must include the service-role JWT in the Authorization header and `x-subscription-cron-secret: <SUBSCRIPTION_REMINDER_CRON_SECRET>`, with JSON body `{}`.

Configure Paystack's `charge.success` webhook to the deployed `paystack-webhook` function.

## Deployment order and safety

1. Confirm the target Supabase project and compare the complete local and remote migration histories.
2. The production history currently has a later migration recorded while `20261123150000_property_subscription_billing.sql` is still pending. Resolve this out-of-order migration deliberately; do not run a blind `supabase db push`. The new owner-account migration depends on the legacy subscription table created/extended by the earlier property billing migration.
3. Review and apply both migrations to a staging project first, in version order.
4. Verify owner backfill, current paid-through dates, 30-day transition, and quarantined legacy credit before enabling the new payment flow.
5. Deploy `initialize-owner-subscription-payment`, `initialize-subscription-payment` (retirement response), `paystack-webhook`, `send-jumaa-notification` and `subscription-reminders`.
6. Configure the five-minute reminder schedule and Paystack webhook.
7. Run the staging matrix below. Only then plan production rollout and APK release.

## Production preflight findings (read-only audit, 2026-12-10)

The following live-project checks were read-only. No production data, migration history, Edge Function, or Cron job was changed.

- The remote migration history does not contain `20261123150000_property_subscription_billing`. The live `subscriptions` table does not yet have the `outstanding_balance` column expected by that migration and the owner-account migration. Do not apply the owner-account migration by itself or run a blind `supabase db push`.
- The live project currently has 5 properties and 199 unit rows; all 199 have no positive value in either `monthly_rent` or `rent`. Do not invent or bulk-assign rent. Owners must enter each unit's actual monthly rent using Manage Units > Edit Unit before subscription amounts can be trusted. The owner subscription screen warns when rents are missing.
- The live Cron schedule currently contains only the existing message-cleanup job. There is no five-minute subscription reminder/suspension schedule.
- The new `initialize-owner-subscription-payment` and `subscription-reminders` functions are not deployed. The deployed `paystack-webhook` and `send-jumaa-notification` functions are still on their previous production versions.
- Therefore, the new subscription system is not active in production. The required staging migration, Edge Function deployment, secrets, Paystack webhook update and Cron schedule must be completed in the documented order before owners are moved to this billing model.

## Required staging tests

- Owner A: Greenview, 10 units × KSh 10,000; Betterly, 5 units × KSh 20,000. Verify combined monthly rent KSh 200,000 and one KSh 2,000 subscription.
- Add a third property and confirm the upcoming amount changes immediately in the account summary, while the current paid amount remains unchanged until renewal.
- Change one unit's rent and verify the upcoming rental value/fee and owner notifications update.
- Register a new apartment and verify a separate positive monthly rent is required for every unit; attempt blank, zero, negative and invalid values.
- Verify a failed property/unit transaction leaves no partially created property.
- Verify vacant and occupied units both count and deleting a tenant does not remove the unit's rental value.
- Verify KSh 3,000 against a KSh 2,000 due amount leaves KSh 1,000 credit.
- At the next KSh 2,000 renewal, verify KSh 1,000 credit leaves KSh 1,000 due.
- Pay KSh 1,500, verify KSh 1,000 is applied and KSh 500 remains as credit; next KSh 2,000 renewal should require KSh 1,500.
- Verify partial payments, overpayments, duplicate webhooks and failed/abandoned checkout attempts. Do not enable refunds until refund/reversal settlement is implemented and tested.
- Verify early reminders at 7, 3 and 1 days, due-date reminder, 12-hour overdue warning and suspension at 24 hours.
- Verify owner suspension leaves Messages, Subscriptions and Settings; landlord/tenant suspension leaves Messages and Settings.
- Verify payment of the full outstanding balance restores access automatically.
- Submit a request through the existing Contact JUMAA Owner screen; verify the JUMAA platform owner is notified, can approve a chosen expiry date or decline with a reason, and the owner receives the result.
- Verify temporary access restores full access only until the approved expiry; unpaid accounts return to restricted mode after expiry.
- Verify old subscription payment history remains visible and historical credit cannot be used until an administrator reviews and approves it.
- Verify subscription push/email Pay Now actions open the correct app route for owners and request-review actions open the administrator request screen.

## Not deployed

No production migration has been applied, no production data has been changed, and no Edge Function has been deployed from this branch.
