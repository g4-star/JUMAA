import { createHmac } from "node:crypto";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const PAYSTACK_SECRET_KEY = Deno.env.get("PAYSTACK_SECRET_KEY");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-paystack-signature",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function supabaseFetch(path: string, options: RequestInit = {}) {
  return fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...options,
    headers: {
      apikey: SUPABASE_SERVICE_ROLE_KEY!,
      Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      "Content-Type": "application/json",
      ...(options.headers ?? {}),
    },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return jsonResponse({ success: false, error: "Method not allowed." }, 405);

  try {
    if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !PAYSTACK_SECRET_KEY) {
      throw new Error("Required Supabase or Paystack secrets are not configured.");
    }

    const rawBody = await req.text();
    const signature = req.headers.get("x-paystack-signature");
    if (!signature) return jsonResponse({ success: false, error: "Missing Paystack signature." }, 401);

    const expected = createHmac("sha512", PAYSTACK_SECRET_KEY).update(rawBody).digest("hex");
    let signatureMismatch = expected.length ^ signature.length;
    for (let i = 0; i < Math.max(expected.length, signature.length); i++) {
      signatureMismatch |= (expected.charCodeAt(i) || 0) ^ (signature.charCodeAt(i) || 0);
    }
    if (signatureMismatch !== 0) {
      return jsonResponse({ success: false, error: "Invalid Paystack signature." }, 401);
    }

    const event = JSON.parse(rawBody);
    if (event?.event !== "charge.success") {
      return jsonResponse({ success: true, received: true, processed: false, event: event?.event ?? null });
    }

    const reference = String(event?.data?.reference ?? "");
    if (!reference) throw new Error("Paystack transaction reference is missing.");

    const verifyResponse = await fetch(
      `https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`,
      { headers: { Authorization: `Bearer ${PAYSTACK_SECRET_KEY}` } },
    );
    const verifyResult = await verifyResponse.json();
    if (!verifyResponse.ok || !verifyResult?.status || verifyResult?.data?.status !== "success") {
      throw new Error("Paystack transaction verification failed.");
    }
    const verified = verifyResult.data;
    if (String(verified.currency ?? "").toUpperCase() !== "KES") {
      throw new Error("Subscription payment currency must be KES.");
    }

    // Owner-level subscriptions use a separate ledger from the legacy
    // property-scoped subscription tables. Check this first, then retain the
    // existing property payment path for older clients during rollout.
    const ownerPaymentResponse = await supabaseFetch(
      `owner_subscription_payments?reference=eq.${encodeURIComponent(reference)}&select=id,amount,status,owner_id,settled_at,legacy_payment_id`,
    );
    if (!ownerPaymentResponse.ok) {
      throw new Error("Could not look up the owner subscription payment.");
    }
    const ownerPayments = await ownerPaymentResponse.json();
    if (Array.isArray(ownerPayments) && ownerPayments.length === 1) {
      const ownerPayment = ownerPayments[0];
      if (Math.round(Number(ownerPayment.amount) * 100) !== Number(verified.amount)) {
        throw new Error("Verified Paystack amount does not match the owner subscription payment.");
      }

      const markSuccessful = await supabaseFetch(
        `owner_subscription_payments?id=eq.${encodeURIComponent(ownerPayment.id)}&status=eq.pending`,
        {
          method: "PATCH",
          headers: { Prefer: "return=minimal" },
          body: JSON.stringify({ status: "successful", paid_at: verified.paid_at ?? new Date().toISOString() }),
        },
      );
      if (!markSuccessful.ok) {
        throw new Error("Could not mark the verified owner subscription payment as successful.");
      }

      const settlementResponse = await supabaseFetch("rpc/settle_jumaa_owner_subscription_payment", {
        method: "POST",
        body: JSON.stringify({ p_payment_id: ownerPayment.id }),
      });
      if (!settlementResponse.ok) {
        throw new Error(`Owner subscription settlement failed: ${await settlementResponse.text()}`);
      }
      const settlement = await settlementResponse.json();
      if (ownerPayment.legacy_payment_id) {
        const legacyUpdate = await supabaseFetch(
          `subscription_payments?id=eq.${encodeURIComponent(ownerPayment.legacy_payment_id)}`,
          {
            method: "PATCH",
            headers: { Prefer: "return=minimal" },
            body: JSON.stringify({
              status: "success",
              paid_at: verified.paid_at ?? new Date().toISOString(),
            }),
          },
        );
        if (!legacyUpdate.ok) {
          throw new Error("Owner payment settled, but its legacy payment audit row could not be updated.");
        }
      }
      return jsonResponse({
        success: true,
        received: true,
        processed: !settlement?.already_processed,
        reference,
        ...settlement,
      });
    }

    const paymentResponse = await supabaseFetch(
      `subscription_payments?reference=eq.${encodeURIComponent(reference)}&select=id,amount,status,owner_id,property_id,subscription_id`,
    );
    if (!paymentResponse.ok) throw new Error("Could not load the local subscription payment.");
    const payments = await paymentResponse.json();
    if (!Array.isArray(payments) || payments.length !== 1) {
      return jsonResponse({ success: true, received: true, processed: false, reason: "payment_not_found", reference });
    }
    const payment = payments[0];

    const expectedAmount = Math.round(Number(payment.amount) * 100);
    if (expectedAmount !== Number(verified.amount)) {
      throw new Error("Verified Paystack amount does not match the recorded payment.");
    }

    // A checkout created by an older app version may complete after the
    // owner-level cutover. Route that verified money into the new owner wallet
    // instead of extending a property-scoped subscription a second time.
    if (payment.status === "pending" || payment.status === "processing") {
      const accountResponse = await supabaseFetch(
        `owner_subscription_accounts?owner_id=eq.${encodeURIComponent(payment.owner_id)}&select=owner_id,status`,
      );
      if (!accountResponse.ok) throw new Error("Could not check the owner's new subscription account.");
      const accounts = await accountResponse.json();
      if (Array.isArray(accounts) && accounts.length === 1 && accounts[0].status !== "cancelled") {
        const createOwnerPayment = await supabaseFetch("owner_subscription_payments", {
          method: "POST",
          headers: { Prefer: "return=representation" },
          body: JSON.stringify({
            owner_id: payment.owner_id,
            legacy_payment_id: payment.id,
            amount: Number(payment.amount),
            payment_method: "paystack",
            reference,
            status: "successful",
            paid_at: verified.paid_at ?? new Date().toISOString(),
          }),
        });
        if (!createOwnerPayment.ok) {
          throw new Error("Could not transfer the verified legacy checkout into the owner subscription wallet.");
        }
        const transferredRows = await createOwnerPayment.json();
        const transferredPayment = transferredRows?.[0];
        if (!transferredPayment?.id) {
          throw new Error("The transferred owner subscription payment record was not returned.");
        }
        const transferredSettlement = await supabaseFetch("rpc/settle_jumaa_owner_subscription_payment", {
          method: "POST",
          body: JSON.stringify({ p_payment_id: transferredPayment.id }),
        });
        if (!transferredSettlement.ok) {
          throw new Error(`Owner-level settlement of the legacy checkout failed: ${await transferredSettlement.text()}`);
        }
        const settlement = await transferredSettlement.json();
        const legacyUpdate = await supabaseFetch(
          `subscription_payments?id=eq.${encodeURIComponent(payment.id)}`,
          {
            method: "PATCH",
            headers: { Prefer: "return=minimal" },
            body: JSON.stringify({
              status: "success",
              paid_at: verified.paid_at ?? new Date().toISOString(),
            }),
          },
        );
        if (!legacyUpdate.ok) {
          throw new Error("Owner payment settled, but its legacy payment audit row could not be updated.");
        }
        return jsonResponse({
          success: true,
          received: true,
          processed: !settlement?.already_processed,
          migrated_legacy_checkout: true,
          reference,
          ...settlement,
        });
      }
    }

    const settlementResponse = await supabaseFetch("rpc/process_jumaa_subscription_payment", {
      method: "POST",
      body: JSON.stringify({ p_payment_id: payment.id }),
    });
    if (!settlementResponse.ok) {
      throw new Error(`Atomic subscription settlement failed: ${await settlementResponse.text()}`);
    }
    const settlement = await settlementResponse.json();

    if (settlement?.already_processed) {
      return jsonResponse({ success: true, received: true, processed: false, reason: "already_processed", reference });
    }

    const profileResponse = await supabaseFetch(
      `profiles?id=eq.${encodeURIComponent(payment.owner_id)}&select=id,full_name,email`,
    );
    const profiles = profileResponse.ok ? await profileResponse.json() : [];
    const owner = profiles?.[0];

    const propertyResponse = await supabaseFetch(
      `properties?id=eq.${encodeURIComponent(payment.property_id)}&select=id,name`,
    );
    const properties = propertyResponse.ok ? await propertyResponse.json() : [];
    const propertyName = properties?.[0]?.name ?? "your property";

    const notificationTitle = settlement.months_covered > 0
      ? "JUMAA subscription payment received"
      : "JUMAA subscription credit received";
    const notificationMessage = settlement.months_covered > 0
      ? `We received KES ${Number(payment.amount).toLocaleString("en-KE")} for ${propertyName}. Your subscription is funded through ${settlement.period_end}. Available credit: KES ${Number(settlement.credit_balance).toLocaleString("en-KE")}.`
      : `We received KES ${Number(payment.amount).toLocaleString("en-KE")} for ${propertyName}. This partial amount has been saved as property credit. Remaining amount due: KES ${Number(settlement.outstanding_balance).toLocaleString("en-KE")}.`;

    const notificationResponse = await supabaseFetch("owner_notifications", {
      method: "POST",
      headers: { Prefer: "return=representation" },
      body: JSON.stringify({
        owner_id: payment.owner_id,
        title: notificationTitle,
        message: notificationMessage,
        notification_type: "subscription_payment",
        is_read: false,
      }),
    });
    let notificationId: string | null = null;
    if (!notificationResponse.ok) {
      console.error("Subscription payment notification could not be stored:", await notificationResponse.text());
    } else {
      const notificationRows = await notificationResponse.json();
      notificationId = notificationRows?.[0]?.id ?? null;
    }

    // Best-effort push and email delivery. Payment settlement is already
    // committed atomically and is never rolled back by a notification outage.
    if (notificationId) {
      try {
        const webhookSecretResponse = await fetch(
          `${SUPABASE_URL}/rest/v1/rpc/get_jumaa_notification_webhook_secret`,
          {
            method: "POST",
            headers: {
              apikey: SUPABASE_SERVICE_ROLE_KEY,
              Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
              "Content-Type": "application/json",
            },
            body: "{}",
          },
        );
        if (!webhookSecretResponse.ok) {
          throw new Error("Could not load the notification webhook credential.");
        }
        const webhookSecret = await webhookSecretResponse.json();
        if (typeof webhookSecret !== "string" || webhookSecret.length < 32) {
          throw new Error("The notification webhook credential is not configured.");
        }

        const deliveryResponse = await fetch(
          `${SUPABASE_URL}/functions/v1/send-jumaa-notification`,
          {
            method: "POST",
            headers: {
              apikey: SUPABASE_SERVICE_ROLE_KEY,
              Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
              "x-jumaa-notification-secret": webhookSecret,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({ owner_notification_id: notificationId }),
          },
        );
        if (!deliveryResponse.ok) {
          console.error("Subscription payment push/email delivery failed:", await deliveryResponse.text());
        }
      } catch (error) {
        console.error("Subscription payment notification dispatch failed:", error);
      }
    }

    return jsonResponse({
      success: true,
      received: true,
      processed: true,
      reference,
      ...settlement,
      notification_saved: notificationResponse.ok,
      notification_dispatched: Boolean(notificationId),
    });
  } catch (error) {
    console.error("PAYSTACK SUBSCRIPTION WEBHOOK ERROR:", error);
    return jsonResponse({ success: false, error: error instanceof Error ? error.message : "Webhook processing failed." }, 500);
  }
});
