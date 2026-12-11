import { corsHeaders } from "../_shared/cors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const CRON_SECRET = Deno.env.get("SUBSCRIPTION_REMINDER_CRON_SECRET");
const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY");
const EMAIL_FROM = Deno.env.get("EMAIL_FROM") ?? "no-reply@jumaa.app";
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
  if (!FIREBASE_CLIENT_EMAIL || !FIREBASE_PRIVATE_KEY) {
    throw new Error("Firebase service account is not configured.");
  }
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

async function sendPush(token: string, title: string, message: string, ownerSubscriptionId: string) {
  if (!FIREBASE_PROJECT_ID) throw new Error("FIREBASE_PROJECT_ID is not configured.");
  const accessToken = await fcmAccessToken();
  const response = await fetch(`https://fcm.googleapis.com/v1/projects/${FIREBASE_PROJECT_ID}/messages:send`, {
    method: "POST",
    headers: { Authorization: `Bearer ${accessToken}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      message: {
        token,
        notification: { title, body: message },
        data: {
          type: "subscription_reminder",
          screen: "owner-subscription",
          owner_subscription_id: ownerSubscriptionId,
          action: "pay_now",
        },
        android: { priority: "high", notification: { channel_id: "jumaa_alerts", sound: "default" } },
        apns: { payload: { aps: { sound: "default" } } },
      },
    }),
  });
  if (!response.ok) throw new Error(`FCM delivery failed: ${response.status}`);
}

// Persist each channel as soon as it succeeds so a later channel failure does
// not cause already-delivered in-app, push, or email reminders to be repeated.
async function checkpointReminderEvent(eventId: string, values: Record<string, unknown>) {
  const response = await db(
    `owner_subscription_reminder_events?id=eq.${encodeURIComponent(eventId)}`,
    {
      method: "PATCH",
      headers: { Prefer: "return=minimal" },
      body: JSON.stringify(values),
    },
  );
  if (!response.ok) {
    throw new Error("Could not save subscription reminder delivery progress.");
  }
}

function dateKey(value: Date) {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: "Africa/Nairobi",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(value);
}

function daysBetween(due: Date, now: Date) {
  const dueUtc = new Date(`${dateKey(due)}T00:00:00Z`).getTime();
  const nowUtc = new Date(`${dateKey(now)}T00:00:00Z`).getTime();
  return Math.round((dueUtc - nowUtc) / 86400000);
}

function eventCopy(key: string, ownerName: string, dueLabel: string, amountDue: number, extensionUntil?: string) {
  const amount = `KES ${amountDue.toLocaleString("en-KE", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
  switch (key) {
    case "7d":
      return {
        title: "JUMAA subscription is due in 7 days",
        message: `Hello ${ownerName}, your JUMAA monthly subscription is due on ${dueLabel}. The expected amount is ${amount}. You can open JUMAA and pay early to avoid interruption.`,
      };
    case "3d":
      return {
        title: "JUMAA subscription is due in 3 days",
        message: `Hello ${ownerName}, your JUMAA subscription is due on ${dueLabel}. Your expected payment is ${amount}. Please review your subscription and pay when ready.`,
      };
    case "1d":
      return {
        title: "JUMAA subscription is due tomorrow",
        message: `Hello ${ownerName}, your JUMAA subscription is due tomorrow (${dueLabel}). The expected amount is ${amount}. Pay now to keep your account uninterrupted.`,
      };
    case "due":
      return {
        title: "Your JUMAA subscription is due today",
        message: `Hello ${ownerName}, your JUMAA monthly subscription is due today. The amount currently due is ${amount}. Please pay now.`,
      };
    case "overdue_12h":
      return {
        title: "JUMAA subscription payment is overdue",
        message: `Hello ${ownerName}, your JUMAA subscription is still unpaid. Please clear the outstanding ${amount} within the remaining 12 hours to avoid account suspension.`,
      };
    case "suspended":
      return {
        title: "JUMAA subscription account suspended",
        message: `Hello ${ownerName}, your subscription remained unpaid 24 hours after its due date. Your account is now restricted. You can still access Messages, Settings and Subscriptions to pay or request temporary access.`,
      };
    case "extension_24h":
      return {
        title: "Your temporary JUMAA access expires soon",
        message: `Hello ${ownerName}, your temporary access expires on ${extensionUntil}. Please pay the outstanding ${amount} before then to avoid automatic account restriction.`,
      };
    default:
      return {
        title: "Your temporary JUMAA access has expired",
        message: `Hello ${ownerName}, your approved temporary access has expired and the subscription remains unpaid. Your account is now restricted. You can still access Messages, Settings and Subscriptions.`,
      };
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ success: false, error: "Method not allowed." }, 405);
  if (!SUPABASE_URL || !SERVICE_KEY || !CRON_SECRET) {
    return json({ success: false, error: "Subscription reminder worker is not configured." }, 503);
  }
  if (req.headers.get("x-subscription-cron-secret") !== CRON_SECRET) {
    return json({ success: false, error: "Unauthorized." }, 401);
  }

  try {
    const renewalResponse = await db("rpc/process_jumaa_owner_subscription_renewals", {
      method: "POST",
      body: "{}",
    });
    if (!renewalResponse.ok) throw new Error("Could not process subscription renewals and 24-hour suspensions.");
    const renewalResult = await renewalResponse.json();

    const subscriptionsResponse = await db(
      "owner_subscriptions?status=neq.cancelled&next_payment_at=not.is.null&select=id,owner_id,next_payment_at,status,current_monthly_fee,upcoming_monthly_fee,credit_balance,outstanding_balance,temporary_access_until",
    );
    if (!subscriptionsResponse.ok) throw new Error("Could not load owner subscriptions.");
    const subscriptions = await subscriptionsResponse.json();
    const now = new Date();
    const queued: string[] = [];

    for (const sub of subscriptions) {
      const due = new Date(sub.next_payment_at);
      if (Number.isNaN(due.getTime())) continue;
      const days = daysBetween(due, now);
      const keys: string[] = [];

      if ([7, 3, 1, 0].includes(days)) keys.push(({ 7: "7d", 3: "3d", 1: "1d", 0: "due" } as Record<number, string>)[days]);
      if (sub.status === "past_due" && now.getTime() >= due.getTime() + 12 * 60 * 60 * 1000) keys.push("overdue_12h");
      if (sub.status === "suspended") keys.push("suspended");

      if (sub.temporary_access_until) {
        const extensionExpiry = new Date(sub.temporary_access_until);
        const remaining = extensionExpiry.getTime() - now.getTime();
        if (remaining > 0 && remaining <= 24 * 60 * 60 * 1000 && Number(sub.outstanding_balance ?? 0) > 0) {
          keys.push("extension_24h");
        } else if (remaining <= 0 && sub.status === "suspended") {
          keys.push("extension_expired");
        }
      }

      for (const key of [...new Set(keys)]) {
        const eventDueAt = key.startsWith("extension_")
          ? sub.temporary_access_until
          : sub.next_payment_at;
        const insertResponse = await db("owner_subscription_reminder_events?on_conflict=owner_subscription_id,due_at,reminder_key", {
          method: "POST",
          headers: { Prefer: "resolution=ignore-duplicates,return=minimal" },
          body: JSON.stringify({
            owner_subscription_id: sub.id,
            owner_id: sub.owner_id,
            due_at: eventDueAt,
            reminder_key: key,
            status: "pending",
          }),
        });
        if (!insertResponse.ok) {
          console.error("Could not enqueue owner subscription reminder:", await insertResponse.text());
        } else {
          queued.push(`${sub.id}:${key}`);
        }
      }
    }

    const eventsResponse = await db(
      "owner_subscription_reminder_events?status=in.(pending,failed,processing)&select=*&order=created_at.asc&limit=100",
    );
    if (!eventsResponse.ok) throw new Error("Could not load pending owner subscription reminders.");
    const events = await eventsResponse.json();
    const results = [];

    for (const event of events) {
      const claimResponse = await db("rpc/claim_jumaa_owner_subscription_reminder", {
        method: "POST",
        body: JSON.stringify({ p_event_id: event.id }),
      });
      if (!claimResponse.ok || await claimResponse.json() !== true) continue;

      try {
        const [profileResponse, subscriptionResponse] = await Promise.all([
          db(`profiles?id=eq.${encodeURIComponent(event.owner_id)}&select=id,full_name,email`),
          db(`owner_subscriptions?id=eq.${encodeURIComponent(event.owner_subscription_id)}&select=id,current_monthly_fee,upcoming_monthly_fee,credit_balance,outstanding_balance,next_payment_at,temporary_access_until,status`),
        ]);
        if (!profileResponse.ok || !subscriptionResponse.ok) throw new Error("Could not load reminder recipient or subscription.");
        const profile = (await profileResponse.json())[0];
        const subscription = (await subscriptionResponse.json())[0];
        if (!profile || !subscription) throw new Error("Owner or subscription no longer exists.");

        const eventDueTime = new Date(event.due_at).getTime();
        const subscriptionDueTime = new Date(subscription.next_payment_at).getTime();
        const extensionDueTime = subscription.temporary_access_until
          ? new Date(subscription.temporary_access_until).getTime()
          : Number.NaN;
        const isExtensionEvent = String(event.reminder_key).startsWith("extension_");
        const staleDueEvent = isExtensionEvent
          ? !Number.isFinite(extensionDueTime) || extensionDueTime !== eventDueTime
          : !Number.isFinite(subscriptionDueTime) || subscriptionDueTime !== eventDueTime;
        const extensionStillActive = Number.isFinite(extensionDueTime) && extensionDueTime > now.getTime();
        const staleStatusEvent =
          (event.reminder_key === "suspended" &&
            (subscription.status !== "suspended" || extensionStillActive)) ||
          (event.reminder_key === "overdue_12h" &&
            (!["past_due", "suspended"].includes(String(subscription.status)) || extensionStillActive)) ||
          (event.reminder_key === "extension_24h" &&
            (!extensionStillActive || Number(subscription.outstanding_balance ?? 0) <= 0)) ||
          (event.reminder_key === "extension_expired" &&
            (subscription.status !== "suspended" || extensionStillActive));
        if (staleDueEvent || staleStatusEvent) {
          await checkpointReminderEvent(event.id, {
            status: "cancelled",
            locked_at: null,
            last_error: null,
          });
          results.push({ id: event.id, status: "cancelled", reason: "stale_subscription_state" });
          continue;
        }

        const dueDate = new Date(event.due_at);
        const dueLabel = dueDate.toLocaleDateString("en-KE", {
          day: "numeric", month: "long", year: "numeric", timeZone: "Africa/Nairobi",
        });
        const isPreDueReminder = ["7d", "3d", "1d", "due"].includes(event.reminder_key);
        const targetMonthlyFee = isPreDueReminder
          ? Number(subscription.upcoming_monthly_fee ?? subscription.current_monthly_fee ?? 0)
          : Number(subscription.current_monthly_fee ?? 0);
        const amountDue = Number(subscription.outstanding_balance ?? 0) > 0
          ? Number(subscription.outstanding_balance)
          : Math.max(targetMonthlyFee - Number(subscription.credit_balance ?? 0), 0);
        const extensionUntil = subscription.temporary_access_until
          ? new Date(subscription.temporary_access_until).toLocaleString("en-KE", { timeZone: "Africa/Nairobi" })
          : undefined;
        const copy = eventCopy(
          event.reminder_key,
          profile.full_name ?? "Property Owner",
          dueLabel,
          amountDue,
          extensionUntil,
        );

        let inAppSentAt = event.in_app_sent_at;
        let pushSentAt = event.push_sent_at;
        let emailSentAt = event.email_sent_at;

        if (!inAppSentAt) {
          const notificationResponse = await db("owner_notifications", {
            method: "POST",
            headers: { Prefer: "return=minimal" },
            body: JSON.stringify({
              owner_id: event.owner_id,
              title: copy.title,
              message: copy.message,
              notification_type: `subscription_${event.reminder_key}`,
              is_read: false,
            }),
          });
          if (!notificationResponse.ok) throw new Error("Could not create the in-app subscription reminder.");
          inAppSentAt = new Date().toISOString();
          await checkpointReminderEvent(event.id, { in_app_sent_at: inAppSentAt });
        }

        if (!pushSentAt) {
          const tokenResponse = await db(`push_tokens?user_id=eq.${encodeURIComponent(event.owner_id)}&select=id,token`);
          if (!tokenResponse.ok) throw new Error("Could not load owner push tokens.");
          const tokens = await tokenResponse.json();
          for (const token of tokens) {
            await sendPush(token.token, copy.title, copy.message, event.owner_subscription_id);
          }
          pushSentAt = new Date().toISOString();
          await checkpointReminderEvent(event.id, { push_sent_at: pushSentAt });
        }

        if (!emailSentAt) {
          if (profile.email && !BREVO_API_KEY) throw new Error("BREVO_API_KEY is required for subscription email reminders.");
          if (profile.email && BREVO_API_KEY) {
            const html = `
              <div style="font-family:Arial,sans-serif;line-height:1.6;color:#17211d">
                <h2>${escapeHtml(copy.title)}</h2>
                <p>Hello ${escapeHtml(profile.full_name ?? "Property Owner")},</p>
                <p>${escapeHtml(copy.message)}</p>
                <p><strong>${isPreDueReminder ? "Upcoming monthly subscription" : "Current monthly subscription"}:</strong> KES ${targetMonthlyFee.toLocaleString("en-KE")}</p>
                <p><strong>${Number(subscription.outstanding_balance ?? 0) > 0 ? "Outstanding balance" : "Amount to prepare"}:</strong> KES ${amountDue.toLocaleString("en-KE")}</p>
                <p><strong>Advance credit:</strong> KES ${Number(subscription.credit_balance ?? 0).toLocaleString("en-KE")}</p>
                <p><a href="jumaa://open/owner-subscription" style="display:inline-block;padding:12px 20px;background:#075e54;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold">Pay Now</a></p>
                <p>If the button does not open JUMAA, open the app and go to Subscriptions.</p>
              </div>`;
            const emailResponse = await fetch("https://api.brevo.com/v3/smtp/email", {
              method: "POST",
              headers: { "api-key": BREVO_API_KEY, "Content-Type": "application/json" },
              body: JSON.stringify({
                sender: { name: "JUMAA", email: EMAIL_FROM },
                to: [{ email: profile.email }],
                subject: copy.title,
                htmlContent: html,
              }),
            });
            if (!emailResponse.ok) throw new Error(`Brevo email delivery failed: ${emailResponse.status}`);
          }
          emailSentAt = new Date().toISOString();
          await checkpointReminderEvent(event.id, { email_sent_at: emailSentAt });
        }

        const complete = Boolean(inAppSentAt && pushSentAt && emailSentAt);
        const updateResponse = await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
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
        if (!updateResponse.ok) throw new Error("Could not update reminder delivery state.");
        results.push({ id: event.id, status: complete ? "sent" : "partial" });
      } catch (error) {
        const message = error instanceof Error ? error.message : "Reminder delivery failed.";
        await db(`owner_subscription_reminder_events?id=eq.${encodeURIComponent(event.id)}`, {
          method: "PATCH",
          headers: { Prefer: "return=minimal" },
          body: JSON.stringify({ status: "failed", locked_at: null, last_error: message }),
        });
        results.push({ id: event.id, status: "failed", error: message });
      }
    }

    return json({
      success: true,
      renewal_processing: renewalResult,
      queued: queued.length,
      processed: results.length,
      results,
    });
  } catch (error) {
    console.error("OWNER SUBSCRIPTION REMINDER WORKER ERROR:", error);
    return json({ success: false, error: error instanceof Error ? error.message : "Reminder worker failed." }, 500);
  }
});
