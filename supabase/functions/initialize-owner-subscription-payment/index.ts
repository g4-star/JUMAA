import { corsHeaders } from "../_shared/cors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const PAYSTACK_SECRET_KEY = Deno.env.get("PAYSTACK_SECRET_KEY");

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function db(path: string, options: RequestInit = {}) {
  return fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...options,
    headers: {
      apikey: SERVICE_KEY!,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
      ...(options.headers ?? {}),
    },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ success: false, error: "Method not allowed." }, 405);

  try {
    if (!SUPABASE_URL || !SUPABASE_ANON_KEY || !SERVICE_KEY || !PAYSTACK_SECRET_KEY) {
      return json({ success: false, error: "Subscription payment service is not configured." }, 503);
    }

    const authorization = req.headers.get("Authorization") ?? "";
    if (!authorization.startsWith("Bearer ")) {
      return json({ success: false, error: "Sign in before making a subscription payment." }, 401);
    }

    const authResponse = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: authorization },
    });
    if (!authResponse.ok) return json({ success: false, error: "Your session is invalid or expired." }, 401);

    const authUser = await authResponse.json();
    const ownerId = String(authUser.id ?? "");
    if (!ownerId) return json({ success: false, error: "Could not identify the signed-in account." }, 401);

    const profileResponse = await db(`profiles?id=eq.${encodeURIComponent(ownerId)}&select=id,role,email,full_name`);
    if (!profileResponse.ok) throw new Error("Could not verify the owner account.");
    const profiles = await profileResponse.json();
    const profile = profiles?.[0];
    if (!profile || String(profile.role).toLowerCase() !== "owner") {
      return json({ success: false, error: "Only property-owner accounts can pay this subscription." }, 403);
    }

    const renewalResponse = await db("rpc/process_jumaa_owner_subscription_renewals", {
      method: "POST",
      body: "{}",
    });
    if (!renewalResponse.ok) throw new Error("Could not refresh the subscription billing status.");

    const subscriptionResponse = await db(
      `owner_subscriptions?owner_id=eq.${encodeURIComponent(ownerId)}&select=*`,
    );
    if (!subscriptionResponse.ok) throw new Error("Could not load your owner subscription.");
    const subscriptions = await subscriptionResponse.json();
    if (!Array.isArray(subscriptions) || subscriptions.length !== 1) {
      return json({ success: false, error: "Your owner subscription is not ready. Please contact JUMAA support." }, 409);
    }

    const subscription = subscriptions[0];
    if (subscription.status === "cancelled") {
      return json({ success: false, error: "This subscription is cancelled. Contact JUMAA support." }, 409);
    }

    const credit = Math.max(Number(subscription.credit_balance ?? 0), 0);
    const outstanding = Math.max(Number(subscription.outstanding_balance ?? 0), 0);
    const monthlyFee = Math.max(Number(subscription.current_monthly_fee ?? 0), 0);
    const upcomingMonthlyFee = Math.max(
      Number(subscription.upcoming_monthly_fee ?? monthlyFee),
      0,
    );
    const isPastDue = ["past_due", "suspended"].includes(String(subscription.status));
    const expectedFee = isPastDue ? monthlyFee : upcomingMonthlyFee;
    const defaultAmount = outstanding > 0
      ? outstanding
      : Math.max(expectedFee - credit, 0);

    const body = await req.json().catch(() => ({}));
    const amount = Number(body?.amount ?? defaultAmount);
    const amountInMinorUnits = Math.round(amount * 100);
    if (
      !Number.isFinite(amount) ||
      amount <= 0 ||
      Math.abs(amount * 100 - amountInMinorUnits) > 1e-7
    ) {
      return json({
        success: false,
        error: "Enter a valid payment amount greater than zero, with no more than two decimal places.",
        suggested_amount: defaultAmount,
      }, 400);
    }
    if (amount > 10000000) {
      return json({ success: false, error: "The payment amount exceeds the permitted limit. Contact JUMAA support." }, 400);
    }

    const recentPendingSince = new Date(Date.now() - 15 * 60 * 1000).toISOString();
    const pendingResponse = await db(
      `owner_subscription_payments?owner_subscription_id=eq.${encodeURIComponent(subscription.id)}&status=in.(pending,processing)&created_at=gte.${encodeURIComponent(recentPendingSince)}&select=id&limit=1`,
    );
    if (!pendingResponse.ok) throw new Error("Could not check existing payment attempts.");
    if ((await pendingResponse.json()).length > 0) {
      return json({ success: false, error: "A subscription payment is already pending. Complete it or wait for its status to update." }, 409);
    }

    const email = String(authUser.email ?? profile.email ?? "").trim();
    if (!email) return json({ success: false, error: "Your JUMAA account needs a valid email address for Paystack." }, 400);

    const reference = `JUMAA-OWNER-${crypto.randomUUID().replaceAll("-", "")}`;
    const insertResponse = await db("owner_subscription_payments", {
      method: "POST",
      headers: { Prefer: "return=representation" },
      body: JSON.stringify({
        owner_subscription_id: subscription.id,
        owner_id: ownerId,
        amount,
        provider: "paystack",
        reference,
        status: "pending",
        metadata: {
          current_monthly_fee: monthlyFee,
          upcoming_monthly_fee: Number(subscription.upcoming_monthly_fee ?? monthlyFee),
          credit_balance: credit,
          outstanding_balance: outstanding,
        },
      }),
    });
    if (!insertResponse.ok) {
      console.error("Could not record pending owner subscription payment:", await insertResponse.text());
      return json({ success: false, error: "The payment could not be safely recorded. Please try again." }, 500);
    }

    const paystackResponse = await fetch("https://api.paystack.co/transaction/initialize", {
      method: "POST",
      headers: { Authorization: `Bearer ${PAYSTACK_SECRET_KEY}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        email,
        amount: amountInMinorUnits,
        currency: "KES",
        reference,
        channels: ["mobile_money", "card", "bank"],
        metadata: {
          payment_type: "jumaa_owner_subscription",
          owner_id: ownerId,
          owner_subscription_id: subscription.id,
          owner_name: profile.full_name ?? "Property Owner",
          amount,
          monthly_fee: monthlyFee,
          outstanding_balance: outstanding,
          credit_balance: credit,
        },
      }),
    });
    const paystack = await paystackResponse.json();
    if (!paystackResponse.ok || !paystack?.status || !paystack?.data?.authorization_url) {
      await db(`owner_subscription_payments?reference=eq.${encodeURIComponent(reference)}`, {
        method: "PATCH",
        headers: { Prefer: "return=minimal" },
        body: JSON.stringify({ status: "failed" }),
      });
      return json({ success: false, error: paystack?.message ?? "Could not start Paystack checkout." }, 400);
    }

    const checkoutUpdate = await db(`owner_subscription_payments?reference=eq.${encodeURIComponent(reference)}`, {
      method: "PATCH",
      headers: { Prefer: "return=minimal" },
      body: JSON.stringify({
        authorization_url: paystack.data.authorization_url,
        access_code: paystack.data.access_code,
      }),
    });
    if (!checkoutUpdate.ok) throw new Error("Paystack was initialized but checkout details could not be saved. Contact JUMAA support before retrying.");

    return json({
      success: true,
      reference,
      authorization_url: paystack.data.authorization_url,
      access_code: paystack.data.access_code,
      owner_subscription_id: subscription.id,
      amount,
      current_monthly_fee: monthlyFee,
      upcoming_monthly_fee: Number(subscription.upcoming_monthly_fee ?? monthlyFee),
      credit_balance: credit,
      outstanding_balance: outstanding,
      next_payment_at: subscription.next_payment_at,
    });
  } catch (error) {
    console.error("OWNER SUBSCRIPTION PAYMENT INITIALIZATION ERROR:", error);
    return json({ success: false, error: error instanceof Error ? error.message : "Payment initialization failed." }, 500);
  }
});
