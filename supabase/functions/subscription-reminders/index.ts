import { corsHeaders } from "../_shared/cors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const CRON_SECRET = Deno.env.get("SUBSCRIPTION_REMINDER_CRON_SECRET");
const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY");
const EMAIL_FROM = Deno.env.get("EMAIL_FROM") ?? "no-reply@jumaa.app";
const PAYSTACK_SECRET_KEY = Deno.env.get("PAYSTACK_SECRET_KEY");
const FIREBASE_PROJECT_ID = Deno.env.get("FIREBASE_PROJECT_ID");
const FIREBASE_CLIENT_EMAIL = Deno.env.get("FIREBASE_CLIENT_EMAIL");
const FIREBASE_PRIVATE_KEY = Deno.env.get("FIREBASE_PRIVATE_KEY");

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
function headers() {
  return {
    apikey: SERVICE_KEY!,
    Authorization: `Bearer ${SERVICE_KEY}`,
    "Content-Type": "application/json",
  };
}
async function db(path: string, options: RequestInit = {}) {
  return fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...options,
    headers: { ...headers(), ...(options.headers ?? {}) },
  });
}
function escapeHtml(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[c]!);
}
function b64url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}
function pemBuffer(pem: string): ArrayBuffer {
  const raw = atob(pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, ""));
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes.buffer;
}
async function fcmAccessToken(): Promise<string> {
  if (!FIREBASE_CLIENT_EMAIL || !FIREBASE_PRIVATE_KEY) throw new Error("Firebase service account is not configured.");
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(new TextEncoder().encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const payload = b64url(new TextEncoder().encode(JSON.stringify({
    iss: FIREBASE_CLIENT_EMAIL,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  })));
  const unsigned = `${header}.${payload}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemBuffer(FIREBASE_PRIVATE_KEY.replace(/\\n/g, "\n")),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const assertion = `${unsigned}.${b64url(new Uint8Array(signature))}`;
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${encodeURIComponent(assertion)}`,
  });
  const result = await response.json();
  if (!response.ok || !result.access_token) throw new Error("Could not obtain Firebase access token.");
  return result.access_token;
}
async function sendPush(token: string, title: string, message: string, data: Record<string, string>) {
  if (!FIREBASE_PROJECT_ID) throw new Error("FIREBASE_PROJECT_ID is not configured.");
  const accessToken = await fcmAccessToken();
  const response = await fetch(`https://fcm.googleapis.com/v1/projects/${FIREBASE_PROJECT_ID}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${accessToken}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        token,
        notification: { title, body: message },
        data,
        android: { priority: "high", notification: { channel_id: "jumaa_alerts", sound: "default" } },
        apns: { payload: { aps: { sound: "default" } } },
      },
    }),
  });
  if (!response.ok) throw new Error(`FCM delivery failed: ${response.status}`);
}

async function processOwnerSubscriptionReminders() {
  const maintenanceResponse = await db("rpc/run_jumaa_owner_subscription_maintenance", {
    method: "POST",
    body: "{}",
  });
  if (!maintenanceResponse.ok) {
    throw new Error("Could not schedule owner subscription reminders or enforce overdue suspensions.");
  }

  const eventsResponse = await db(
    "owner_subscription_reminder_events?status=in.(pending,failed,processing)&select=*&order=created_at.asc&limit=100",
  );
  if (!eventsResponse.ok) throw new Error("Could not load owner subscription reminders.");
  const events = await eventsResponse.json();
  const results: Array<Record<string, unknown>> = [];

  for (const event of events) {
    const claimResponse = await db("rpc/claim_jumaa_owner_subscription_reminder", {
      method: "POST",
      body: JSON.stringify({ p_event_id: event.id }),
    });
    if (!claimResponse.ok || await claimResponse.json() !== true) continue;

    try {
      const [profileResponse, accountResponse] = await Promise.all([
        db(`profiles?id=eq.${encodeURIComponent(event.owner_id)}&select=id,full_name,email`),
        db(`owner_subscription_accounts?owner_id=eq.${encodeURIComponent(event.owner_id)}&select=owner_id,next_monthly_fee,credit_balance,next_payment_at,status,extension_until,missing_rent_unit_count`),
      ]);
      if (!profileResponse.ok || !accountResponse.ok) {
        throw new Error("Could not load the subscription owner or account.");
      }
      const profile = (await profileResponse.json())[0];
      const account = (await accountResponse.json())[0];
      if (!profile || !account) throw new Error("The subscription owner or account no longer exists.");
      if (!profile.email) throw new Error("The owner profile needs an email address before subscription reminders can be delivered.");

      const eventDueAt = new Date(event.due_at).getTime();
      const accountDueAt = new Date(account.next_payment_at).getTime();
      const extensionExpiry = account.extension_until
        ? new Date(account.extension_until).getTime()
        : null;
      const isObsolete =
        Number(account.missing_rent_unit_count ?? 0) > 0 ||
        String(account.status) === "cancelled" ||
        (String(event.event_type) === "extension_ending"
          ? extensionExpiry === null || extensionExpiry !== eventDueAt || extensionExpiry <= Date.now()
          : accountDueAt > eventDueAt);
      if (isObsolete) {
        await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
          method: "PATCH",
          headers: { Prefer: "return=minimal" },
          body: JSON.stringify({ status: "cancelled", locked_at: null }),
        });
        results.push({ id: event.id, status: "cancelled", reason: "The billing period or access extension has changed." });
        continue;
      }

      const fee = Number(account.next_monthly_fee ?? 0);
      const credit = Number(account.credit_balance ?? 0);
      const amountDue = Math.max(Math.ceil(fee - credit), 0);
      const dueDate = new Date(event.due_at);
      const dueLabel = dueDate.toLocaleString("en-KE", {
        timeZone: "Africa/Nairobi",
        day: "numeric",
        month: "long",
        year: "numeric",
        hour: "numeric",
        minute: "2-digit",
      });

      const copy: Record<string, { title: string; message: string }> = {
        seven_days: {
          title: "JUMAA subscription due in 7 days",
          message: `Hello ${profile.full_name ?? "Property Owner"}, your combined JUMAA monthly subscription of KSh ${amountDue.toLocaleString("en-KE")} is due on ${dueLabel}. You can pay early or add extra credit for future months.`,
        },
        three_days: {
          title: "JUMAA subscription due in 3 days",
          message: `Your JUMAA monthly subscription of KSh ${amountDue.toLocaleString("en-KE")} is due on ${dueLabel}. Pay now to avoid interruption to your property management access.`,
        },
        one_day: {
          title: "JUMAA subscription due tomorrow",
          message: `Your JUMAA subscription of KSh ${amountDue.toLocaleString("en-KE")} is due tomorrow (${dueLabel}). Please pay or check your available subscription credit.`,
        },
        due_now: {
          title: "Your JUMAA subscription is due today",
          message: `Your JUMAA monthly subscription of KSh ${amountDue.toLocaleString("en-KE")} is due today. Please pay now to keep your account active.`,
        },
        extension_ending: {
          title: "Your temporary JUMAA access is ending",
          message: `Your temporary account access ends on ${dueLabel}. Please pay the outstanding subscription amount of KSh ${amountDue.toLocaleString("en-KE")} before then to avoid automatic restriction.`,
        },
        overdue_24h: {
          title: "Your JUMAA account is suspended",
          message: `Your subscription remained unpaid 24 hours after its due date. Your account is now restricted to Subscriptions, Messages and Settings. Pay KSh ${amountDue.toLocaleString("en-KE")} to restore full access automatically.`,
        },
      };
      const content = copy[String(event.event_type)] ?? {
        title: "JUMAA subscription reminder",
        message: `Your upcoming JUMAA subscription payment is KSh ${amountDue.toLocaleString("en-KE")}.`,
      };

      let paymentUrl = event.payment_url as string | null;
      let paymentReference = event.payment_reference as string | null;
      let paymentId = event.payment_id as string | null;

      if (!paymentUrl && amountDue > 0) {
        if (!PAYSTACK_SECRET_KEY) throw new Error("PAYSTACK_SECRET_KEY is required to create the reminder Pay Now link.");
        if (!profile.email) throw new Error("The owner account needs an email address for secure Paystack checkout.");

        paymentReference = paymentReference ?? `JUMAA-REMINDER-${event.id}`;
        const paymentInsert = await db("owner_subscription_payments?on_conflict=reference", {
          method: "POST",
          headers: { Prefer: "resolution=ignore-duplicates,return=representation" },
          body: JSON.stringify({
            owner_id: event.owner_id,
            amount: amountDue,
            payment_method: "paystack",
            reference: paymentReference,
            status: "pending",
          }),
        });
        if (!paymentInsert.ok) throw new Error("Could not create the reminder payment record.");

        const paymentLookup = await db(
          `owner_subscription_payments?reference=eq.${encodeURIComponent(paymentReference)}&select=id,amount,status`,
        );
        if (!paymentLookup.ok) throw new Error("Could not verify the reminder payment record.");
        const paymentRows = await paymentLookup.json();
        const payment = paymentRows[0];
        if (!payment) throw new Error("The reminder payment record was not found.");
        paymentId = String(payment.id);

        if (String(payment.status) !== "successful") {
          const checkoutResponse = await fetch("https://api.paystack.co/transaction/initialize", {
            method: "POST",
            headers: {
              Authorization: `Bearer ${PAYSTACK_SECRET_KEY}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({
              email: profile.email,
              amount: Math.round(Number(payment.amount) * 100),
              currency: "KES",
              reference: paymentReference,
              metadata: {
                payment_type: "jumaa_owner_subscription",
                owner_subscription_payment_id: paymentId,
                owner_id: event.owner_id,
                reminder_event_id: event.id,
              },
            }),
          });
          const checkout = await checkoutResponse.json();
          if (!checkoutResponse.ok || checkout?.status !== true || !checkout?.data?.authorization_url) {
            throw new Error(checkout?.message ?? "Paystack could not create the reminder checkout link.");
          }
          paymentUrl = String(checkout.data.authorization_url);
        }

        const saveLink = await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
          method: "PATCH",
          headers: { Prefer: "return=minimal" },
          body: JSON.stringify({
            payment_id: paymentId,
            payment_reference: paymentReference,
            payment_url: paymentUrl,
          }),
        });
        if (!saveLink.ok) throw new Error("Could not save the reminder payment link.");
      }

      let inAppSentAt = event.in_app_sent_at;
      let pushSentAt = event.push_sent_at;
      let emailSentAt = event.email_sent_at;
      const saveDeliveryState = async (values: Record<string, unknown>) => {
        const response = await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
          method: "PATCH",
          headers: { Prefer: "return=minimal" },
          body: JSON.stringify(values),
        });
        if (!response.ok) throw new Error("Could not save subscription reminder delivery state.");
      };

      if (!inAppSentAt) {
        const notificationResponse = await db("owner_notifications?on_conflict=billing_event_id", {
          method: "POST",
          headers: { Prefer: "resolution=ignore-duplicates,return=minimal" },
          body: JSON.stringify({
            owner_id: event.owner_id,
            title: content.title,
            message: content.message,
            notification_type: `subscription_${event.event_type}`,
            is_read: false,
            billing_event_id: event.id,
            action_url: paymentUrl,
          }),
        });
        if (!notificationResponse.ok) throw new Error("Could not create the in-app subscription reminder.");
        inAppSentAt = new Date().toISOString();
        await saveDeliveryState({ in_app_sent_at: inAppSentAt });
      }

      if (!pushSentAt) {
        const tokenResponse = await db(
          `push_tokens?user_id=eq.${encodeURIComponent(event.owner_id)}&select=id,token`,
        );
        if (!tokenResponse.ok) throw new Error("Could not load owner push tokens.");
        const tokens = await tokenResponse.json();
        for (const token of tokens) {
          await sendPush(token.token, content.title, content.message, {
            type: "subscription_reminder",
            action_route: "subscription",
            pay_now_url: paymentUrl ?? "",
            reminder_event_id: String(event.id),
          });
        }
        pushSentAt = new Date().toISOString();
        await saveDeliveryState({ push_sent_at: pushSentAt });
      }

      if (!emailSentAt) {
        if (profile.email && !BREVO_API_KEY) {
          throw new Error("BREVO_API_KEY is required to deliver subscription reminder emails.");
        }
        if (profile.email && BREVO_API_KEY) {
          const payNow = paymentUrl
            ? `<p style="margin:24px 0"><a href="${escapeHtml(paymentUrl)}" style="background:#0B6B4B;color:#ffffff;padding:13px 22px;border-radius:8px;text-decoration:none;font-weight:bold">Pay Now</a></p>`
            : "<p>Open JUMAA and visit Subscriptions to review your balance and payment options.</p>";
          const emailResponse = await fetch("https://api.brevo.com/v3/smtp/email", {
            method: "POST",
            headers: { "api-key": BREVO_API_KEY, "Content-Type": "application/json" },
            body: JSON.stringify({
              sender: { name: "JUMAA", email: EMAIL_FROM },
              to: [{ email: profile.email }],
              subject: content.title,
              htmlContent: `<div style="font-family:Arial,sans-serif;line-height:1.65"><h2>${escapeHtml(content.title)}</h2><p>Hello ${escapeHtml(profile.full_name ?? "Property Owner")},</p><p>${escapeHtml(content.message)}</p><p><strong>Monthly fee:</strong> KSh ${fee.toLocaleString("en-KE")}<br><strong>Available credit:</strong> KSh ${credit.toLocaleString("en-KE")}<br><strong>Amount to pay:</strong> KSh ${amountDue.toLocaleString("en-KE")}</p>${payNow}<p>Any extra verified payment remains as JUMAA subscription credit and is automatically used for future months.</p></div>`,
            }),
          });
          if (!emailResponse.ok) throw new Error(`Brevo reminder email failed: ${emailResponse.status}`);
        }
        emailSentAt = new Date().toISOString();
        await saveDeliveryState({ email_sent_at: emailSentAt });
      }

      const complete = Boolean(inAppSentAt && pushSentAt && emailSentAt);
      const update = await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
        method: "PATCH",
        headers: { Prefer: "return=minimal" },
        body: JSON.stringify({
          in_app_sent_at: inAppSentAt,
          push_sent_at: pushSentAt,
          email_sent_at: emailSentAt,
          status: complete ? "sent" : "failed",
          sent_at: complete ? new Date().toISOString() : null,
          locked_at: null,
          last_error: null,
        }),
      });
      if (!update.ok) throw new Error("Could not update owner subscription reminder delivery state.");
      results.push({ id: event.id, status: complete ? "sent" : "partial", payment_url_created: Boolean(paymentUrl) });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Owner subscription reminder failed.";
      await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
        method: "PATCH",
        headers: { Prefer: "return=minimal" },
        body: JSON.stringify({ status: "failed", locked_at: null, last_error: message }),
      });
      results.push({ id: event.id, status: "failed", error: message });
    }
  }

  return { queued: events.length, processed: results.length, results };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ success: false, error: "Method not allowed." }, 405);
  if (!SUPABASE_URL || !SERVICE_KEY || !CRON_SECRET) {
    return json({ success: false, error: "Reminder worker is not configured." }, 503);
  }
  if (req.headers.get("x-subscription-cron-secret") !== CRON_SECRET) {
    return json({ success: false, error: "Unauthorized." }, 401);
  }

  try {
    const ownerSubscriptionReminders = await processOwnerSubscriptionReminders();

    return json({
      success: true,
      owner_subscription_reminders: ownerSubscriptionReminders,
    });
  } catch (error) {
    console.error("SUBSCRIPTION REMINDER WORKER ERROR:", error);
    return json({ success: false, error: error instanceof Error ? error.message : "Reminder worker failed." }, 500);
  }
});
