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

async function adminFetch(path: string, options: RequestInit = {}) {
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

    const authorization = req.headers.get("Authorization");
    if (!authorization?.startsWith("Bearer ")) {
      return json({ success: false, error: "Sign in before paying your subscription." }, 401);
    }

    const authResponse = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: authorization },
    });
    if (!authResponse.ok) return json({ success: false, error: "Your session is invalid. Sign in again." }, 401);
    const authUser = await authResponse.json();
    const ownerId = String(authUser.id ?? "");
    if (!ownerId) return json({ success: false, error: "Could not verify the signed-in account." }, 401);

    const profileResponse = await adminFetch(
      `profiles?id=eq.${encodeURIComponent(ownerId)}&select=id,role,email`,
    );
    if (!profileResponse.ok) throw new Error("Could not verify the account profile.");
    const profiles = await profileResponse.json();
    const profile = profiles[0];
    if (!profile || String(profile.role).toLowerCase() !== "owner") {
      return json({ success: false, error: "Only property-owner accounts can pay this subscription." }, 403);
    }

    const body = await req.json();
    const amount = Number(body.amount);
    if (!Number.isSafeInteger(amount) || amount < 1 || amount > 100000000) {
      return json({ success: false, error: "Enter a valid whole-KSh payment amount." }, 400);
    }

    const accountResponse = await adminFetch(
      `owner_subscription_accounts?owner_id=eq.${encodeURIComponent(ownerId)}&select=owner_id,next_monthly_fee,credit_balance,status,next_payment_at,missing_rent_unit_count`,
    );
    if (!accountResponse.ok) throw new Error("Could not load the subscription account.");
    const accounts = await accountResponse.json();
    if (accounts.length !== 1) return json({ success: false, error: "Your owner subscription account is not ready. Contact JUMAA support." }, 409);
    const account = accounts[0];
    if (String(account.status) === "cancelled") return json({ success: false, error: "This subscription account is cancelled." }, 409);
    if (Number(account.missing_rent_unit_count ?? 0) > 0) {
      return json({ success: false, error: "Complete the monthly rent details for every unit before making a subscription payment." }, 409);
    }
    if (Number(account.next_monthly_fee ?? 0) <= 0) {
      return json({ success: false, error: "There is no subscription fee due because your registered monthly rental value is currently zero." }, 409);
    }
    const payerEmail = profile.email ?? authUser.email;
    if (!payerEmail) return json({ success: false, error: "Add a valid email address to your owner profile before paying." }, 409);

    const reference = `JUMAA-OWNER-${crypto.randomUUID()}`;
    const insertResponse = await adminFetch("owner_subscription_payments", {
      method: "POST",
      headers: { Prefer: "return=representation" },
      body: JSON.stringify({
        owner_id: ownerId,
        amount,
        payment_method: "paystack",
        reference,
        status: "pending",
      }),
    });
    if (!insertResponse.ok) throw new Error("Could not create the subscription payment record.");
    const inserted = await insertResponse.json();
    const payment = inserted[0];
    if (!payment?.id) throw new Error("The subscription payment record was not returned.");

    const paystackResponse = await fetch("https://api.paystack.co/transaction/initialize", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${PAYSTACK_SECRET_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        email: payerEmail,
        amount: Math.round(amount * 100),
        currency: "KES",
        reference,
        metadata: {
          payment_type: "jumaa_owner_subscription",
          owner_subscription_payment_id: payment.id,
          owner_id: ownerId,
        },
      }),
    });
    const paystack = await paystackResponse.json();
    if (!paystackResponse.ok || paystack?.status !== true || !paystack?.data?.authorization_url) {
      await adminFetch(`owner_subscription_payments?id=eq.${encodeURIComponent(payment.id)}`, {
        method: "PATCH",
        body: JSON.stringify({ status: "failed" }),
      });
      return json({ success: false, error: paystack?.message ?? "Paystack could not initialize checkout." }, 502);
    }

    return json({
      success: true,
      payment_id: payment.id,
      reference,
      authorization_url: paystack.data.authorization_url,
      amount,
      amount_due_before_payment: Math.max(Number(account.next_monthly_fee) - Number(account.credit_balance), 0),
      next_payment_at: account.next_payment_at,
    });
  } catch (error) {
    console.error("OWNER SUBSCRIPTION INITIALIZATION ERROR:", error);
    return json({ success: false, error: error instanceof Error ? error.message : "Could not initialize payment." }, 500);
  }
});
