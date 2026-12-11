# JUMAA production release gate

This checklist is a release gate, not evidence that production deployment has happened. Keep the release blocked until every required item is verified against the live project and a signed candidate build.

## Android and Firebase

- [x] Permanent Android application ID selected: `co.jumaa.app`.
- [x] Firebase Android app registered in `jumaa-app-2026`; FlutterFire references updated in the release branch.
- [x] Android release build no longer falls back to the debug signing certificate.
- [ ] Generate and securely back up the upload keystore locally; create ignored `android/key.properties`.
- [ ] Add the upload certificate fingerprints to Firebase if required by the enabled Firebase products.
- [ ] Build and verify signed APK and AAB; test upgrade/install, notifications, deep links, and login on physical devices.
- [ ] Confirm Play Console app listing, Data safety, privacy policy, account deletion URL, content rating, target API, screenshots, and testing track.

## Supabase production database and subscription billing

The production audit found that the owner/property subscription billing rollout is not yet deployed. The production migration history is missing the property subscription billing migration and the owner-account subscription billing migration. Production also lacks the `subscriptions.outstanding_balance` column and owner subscription tables/ledger.

**Do not apply the owner migration alone or assume migration order is safe.** Reconcile the production migration history with the repository and review the full ordered migration plan before any production migration is applied. Take and verify a recoverable backup first.

The production inventory showed 5 properties and 199 unit rows, with no positive monthly rent configured on those units. Do not invent or bulk-assign rent. Each property owner must provide and confirm accurate rent values before billing is calculated.

Before enabling subscription enforcement:
- [ ] Reconcile and review the complete ordered migration plan against production.
- [ ] Confirm backup and restore procedure.
- [ ] Apply approved migrations in order in a controlled maintenance window.
- [ ] Deploy and verify `initialize-owner-subscription-payment` and `subscription-reminders`.
- [ ] Upgrade and verify `paystack-webhook` and `send-jumaa-notification`.
- [ ] Configure and verify the reminder/suspension schedule.
- [ ] Set accurate owner/property/unit rent data and reconcile totals with owners.
- [ ] Run payment, partial payment, overpayment, credit, duplicate webhook, grace-period, suspension, and restoration tests in a non-production environment.
- [ ] Only enable live Paystack after end-to-end reconciliation and explicit release approval.

## Database security

The previous production security review flagged tables with RLS enabled but no policies, functions with mutable search paths, and broad EXECUTE grants on SECURITY DEFINER functions. These are not safe to fix with blanket grants or blanket revokes.

- [ ] Review each affected table and function against intended tenant, landlord, property-owner, and JUMAA Owner access.
- [ ] Add least-privilege policies and function grants with regression tests.
- [ ] Verify tenant isolation, property ownership boundaries, account deletion, and owner/admin workflows using separate test accounts.
- [ ] Re-run Supabase security advisors and investigate every remaining warning.

## Edge Functions, payments, and notifications

- [ ] Confirm every deployed Edge Function version matches the reviewed repository version.
- [ ] Verify all required secrets are configured in the production project without exposing values in logs or Git.
- [ ] Verify webhook signatures, server-side payment verification, KES currency/amount matching, idempotent settlement, and failure recovery.
- [ ] Confirm email sender is verified and delivery failures do not reverse settled payments.
- [ ] Verify FCM delivery for Android and iOS, notification permissions, token refresh, and invalid-token cleanup.
- [ ] Verify rate limits and abuse protections for authentication, phone login, password reset, and email sending.

## Final release sign-off

- [ ] Full Flutter analyze and test suite passes on the release commit.
- [ ] Edge Function type checks and security tests pass.
- [ ] Signed AAB is verified and tested on real devices.
- [ ] Role-based end-to-end tests pass for tenant, landlord, property owner, and JUMAA Owner.
- [ ] Privacy policy, terms, support contact, account/data deletion, and incident contact are published.
- [ ] Production database, payment, notification, and rollback owners sign off.
- [ ] Release candidate and rollback artifacts are stored securely.

Never treat a successful Flutter build as proof that the production backend, payments, or database are ready.
