import { corsHeaders } from "../_shared/cors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");

const FIREBASE_PROJECT_ID = Deno.env.get("FIREBASE_PROJECT_ID");
const FIREBASE_CLIENT_EMAIL = Deno.env.get("FIREBASE_CLIENT_EMAIL");
const FIREBASE_PRIVATE_KEY = Deno.env.get("FIREBASE_PRIVATE_KEY");

const BREVO_API_KEY = Deno.env.get("BREVO_API_KEY");
const EMAIL_FROM =
  Deno.env.get("EMAIL_FROM") ?? "your-verified-email@example.com";

interface BookingRequestPayload {
  booking_id: string;
}

interface NotificationPayload {
  notification_id: string;
}

function base64UrlEncode(data: Uint8Array): string {
  let binary = "";

  for (const byte of data) {
    binary += String.fromCharCode(byte);
  }

  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const base64 = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s/g, "");

  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);

  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }

  return bytes.buffer;
}

async function createGoogleAccessToken(): Promise<string> {
  if (!FIREBASE_CLIENT_EMAIL || !FIREBASE_PRIVATE_KEY) {
    throw new Error("Firebase credentials are not configured.");
  }

  const now = Math.floor(Date.now() / 1000);

  const header = base64UrlEncode(
    new TextEncoder().encode(
      JSON.stringify({
        alg: "RS256",
        typ: "JWT",
      }),
    ),
  );

  const payload = base64UrlEncode(
    new TextEncoder().encode(
      JSON.stringify({
        iss: FIREBASE_CLIENT_EMAIL,
        scope: "https://www.googleapis.com/auth/firebase.messaging",
        aud: "https://oauth2.googleapis.com/token",
        iat: now,
        exp: now + 3600,
      }),
    ),
  );

  const unsignedToken = `${header}.${payload}`;

  const privateKey = await crypto.subtle.importKey(
    "pkcs8",
    pemToArrayBuffer(FIREBASE_PRIVATE_KEY.replace(/\\n/g, "\n")),
    {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
    },
    false,
    ["sign"],
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    privateKey,
    new TextEncoder().encode(unsignedToken),
  );

  const jwt = `${unsignedToken}.${base64UrlEncode(new Uint8Array(signature))}`;

  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body:
      `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer` +
      `&assertion=${encodeURIComponent(jwt)}`,
  });

  const tokenResult = await tokenResponse.json();

  if (!tokenResponse.ok || !tokenResult.access_token) {
    console.error("Google OAuth error:", tokenResult);
    throw new Error("Failed to obtain Firebase access token.");
  }

  return tokenResult.access_token;
}

async function sendFcmNotification(
  token: string,
  title: string,
  message: string,
  data: Record<string, string>,
): Promise<void> {
  if (!FIREBASE_PROJECT_ID) {
    throw new Error("FIREBASE_PROJECT_ID is not configured.");
  }

  const accessToken = await createGoogleAccessToken();

  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${FIREBASE_PROJECT_ID}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token,
          notification: {
            title,
            body: message,
          },
          data,
          android: {
            priority: "high",
            notification: {
              channel_id: "jumaa_alerts",
              sound: "default",
            },
          },
          apns: {
            payload: {
              aps: {
                sound: "default",
              },
            },
          },
        },
      }),
    },
  );

  if (!response.ok) {
    const result = await response.text();
    console.error("FCM API error:", result);
    throw new Error(`FCM request failed with status ${response.status}`);
  }
}

async function authenticateCaller(
  req: Request,
  supabaseUrl: string,
  serviceRoleKey: string,
  anonKey: string | undefined,
): Promise<{ id: string; role: string } | null> {
  const authorization = req.headers.get("Authorization") ?? "";
  if (!anonKey || !authorization.startsWith("Bearer ")) return null;

  const authResponse = await fetch(`${supabaseUrl}/auth/v1/user`, {
    headers: { apikey: anonKey, Authorization: authorization },
  });
  if (!authResponse.ok) return null;

  const caller = await authResponse.json();
  if (!caller?.id) return null;

  const profileResponse = await fetch(
    `${supabaseUrl}/rest/v1/profiles?id=eq.${encodeURIComponent(caller.id)}&select=role`,
    {
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
      },
    },
  );
  if (!profileResponse.ok) return null;
  const profiles = await profileResponse.json();

  return {
    id: String(caller.id),
    role: String(profiles[0]?.role ?? "").trim().toLowerCase(),
  };
}

function constantTimeEquals(left: string, right: string): boolean {
  const leftBytes = new TextEncoder().encode(left);
  const rightBytes = new TextEncoder().encode(right);
  let difference = leftBytes.length ^ rightBytes.length;
  const length = Math.max(leftBytes.length, rightBytes.length);

  for (let i = 0; i < length; i++) {
    difference |= (leftBytes[i] ?? 0) ^ (rightBytes[i] ?? 0);
  }

  return difference === 0;
}

async function isTrustedDatabaseWebhook(
  req: Request,
  supabaseUrl: string,
  serviceRoleKey: string,
): Promise<boolean> {
  const suppliedSecret = req.headers.get("x-jumaa-notification-secret");
  if (!suppliedSecret) return false;

  const response = await fetch(
    `${supabaseUrl}/rest/v1/rpc/get_jumaa_notification_webhook_secret`,
    {
      method: "POST",
      headers: {
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
        "Content-Type": "application/json",
      },
      body: "{}",
    },
  );

  if (!response.ok) {
    console.error("Could not verify the notification webhook secret.");
    throw new Error("Notification webhook authentication is unavailable.");
  }

  const expectedSecret = await response.json();
  return typeof expectedSecret === "string" &&
    constantTimeEquals(suppliedSecret, expectedSecret);
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

const JUMAA_LOGO_URL =
  "https://pdezijwjfqyulkkuhoun.supabase.co/storage/v1/object/public/email-assets/JUMAA.jpeg";

function brandedEmail(title: string, content: string): string {
  return `
<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>JUMAA</title>
</head>
<body style="margin:0;padding:0;background:#f4f7f5;font-family:Arial,Helvetica,sans-serif;color:#1f2937;">
  <div style="width:100%;padding:32px 12px;box-sizing:border-box;">
    <div style="max-width:620px;margin:0 auto;background:#ffffff;border-radius:18px;overflow:hidden;box-shadow:0 4px 18px rgba(0,0,0,0.08);">

      <div style="background:#0B3D2E;padding:28px 24px;text-align:center;">
        <img
          src="${JUMAA_LOGO_URL}"
          alt="JUMAA"
          width="82"
          height="82"
          style="display:block;margin:0 auto 14px;width:82px;height:82px;border-radius:18px;object-fit:cover;background:#ffffff;"
        >
        <div style="font-size:25px;font-weight:700;color:#ffffff;letter-spacing:1px;">
          JUMAA
        </div>
        <div style="font-size:13px;color:#d7ebe3;margin-top:5px;">
          Join • Unite • Move • Access • Anywhere
        </div>
      </div>

      <div style="padding:32px 30px;">
        <h1 style="margin:0 0 22px;color:#0B3D2E;font-size:25px;line-height:1.3;">
          ${title}
        </h1>

        ${content}
      </div>

      <div style="border-top:1px solid #e5e7eb;padding:22px 24px;text-align:center;background:#fafcfb;">
        <div style="font-weight:700;color:#0B3D2E;font-size:15px;">
          JUMAA
        </div>
        <div style="font-size:12px;color:#6b7280;margin-top:6px;">
          Join • Unite • Move • Access • Anywhere
        </div>
        <div style="font-size:11px;color:#9ca3af;margin-top:12px;">
          This is an automated email from JUMAA.
        </div>
      </div>

    </div>
  </div>
</body>
</html>
`;
}

async function sendBrevoEmail(
  to: string,
  subject: string,
  html: string,
): Promise<void> {
  if (!BREVO_API_KEY) {
    throw new Error("BREVO_API_KEY is not configured.");
  }

  const response = await fetch("https://api.brevo.com/v3/smtp/email", {
    method: "POST",
    headers: {
      "api-key": BREVO_API_KEY,
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify({
      sender: {
        name: "JUMAA",
        email: EMAIL_FROM,
      },
      to: [{ email: to }],
      subject,
      htmlContent: brandedEmail(subject, html),
    }),
  });

  if (!response.ok) {
    const result = await response.text();
    console.error("Brevo API error:", result);
    throw new Error(`Brevo request failed with status ${response.status}`);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: corsHeaders,
    });
  }

  try {
    if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
      throw new Error("Supabase server configuration is missing.");
    }

    const body = await req.json();
    const trustedWebhook = await isTrustedDatabaseWebhook(
      req,
      SUPABASE_URL,
      SUPABASE_SERVICE_ROLE_KEY,
    );

    if (
      req.headers.has("x-jumaa-notification-secret") &&
      !trustedWebhook
    ) {
      return new Response(
        JSON.stringify({ success: false, error: "Invalid webhook authentication." }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    // ============================================================
    // SUBSCRIPTION PAYMENT / RESCHEDULE NOTIFICATIONS
    // The database row is created by a trusted billing Edge Function.
    // ============================================================
    const ownerNotificationId = body?.owner_notification_id;
    if (ownerNotificationId) {
      const supabaseHeaders = {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        "Content-Type": "application/json",
      };

      const notificationResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/owner_notifications?id=eq.${encodeURIComponent(ownerNotificationId)}&select=id,owner_id,title,message,notification_type`,
        { headers: supabaseHeaders },
      );
      if (!notificationResponse.ok) throw new Error("Could not load owner billing notification.");
      const notificationRows = await notificationResponse.json();
      if (!notificationRows.length) {
        return new Response(
          JSON.stringify({ success: false, error: "Owner billing notification not found." }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }
      const notification = notificationRows[0];

      // Direct user dispatch is limited to the notification owner or
      // the platform owner. Trusted webhook calls are authenticated separately.
      if (!trustedWebhook) {
        const caller = await authenticateCaller(
          req,
          SUPABASE_URL,
          SUPABASE_SERVICE_ROLE_KEY,
          SUPABASE_ANON_KEY,
        );
        if (!caller) {
          return new Response(
            JSON.stringify({ success: false, error: "A valid user session is required." }),
            { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
          );
        }
        if (caller.id !== notification.owner_id && caller.role !== "jumaa_owner") {
          return new Response(
            JSON.stringify({ success: false, error: "You cannot dispatch another owner's notification." }),
            { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } },
          );
        }
      }

      const eventResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/notification_events`,
        {
          method: "POST",
          headers: {
            ...supabaseHeaders,
            Prefer: "return=representation,resolution=ignore-duplicates",
          },
          body: JSON.stringify({
            event_type: "owner_billing_notification",
            event_id: ownerNotificationId,
          }),
        },
      );
      if (!eventResponse.ok) throw new Error("Could not register billing notification event.");
      const registered = await eventResponse.json();
      if (!registered.length) {
        return new Response(
          JSON.stringify({ success: true, duplicate: true, owner_notification_id: ownerNotificationId }),
          { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }

      const [profileResponse, tokenResponse] = await Promise.all([
        fetch(
          `${SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(notification.owner_id)}&select=id,full_name,email`,
          { headers: supabaseHeaders },
        ),
        fetch(
          `${SUPABASE_URL}/rest/v1/push_tokens?user_id=eq.${encodeURIComponent(notification.owner_id)}&select=id,token`,
          { headers: supabaseHeaders },
        ),
      ]);
      if (!profileResponse.ok || !tokenResponse.ok) throw new Error("Could not load billing notification recipients.");
      const profiles = await profileResponse.json();
      const tokens = await tokenResponse.json();
      const profile = profiles[0];
      const title = notification.title ?? "JUMAA Subscription Update";
      const message = notification.message ?? "Your property subscription has been updated.";

      const pushResults = [];
      for (const token of tokens) {
        try {
          const notificationType = String(notification.notification_type ?? "subscription");
          await sendFcmNotification(token.token, title, message, {
            type: notificationType,
            owner_notification_id: String(notification.id),
            ...(notificationType.startsWith("subscription_")
              ? { screen: "owner-subscription", action: "pay_now" }
              : {}),
          });
          pushResults.push({ token_id: token.id, success: true });
        } catch (error) {
          console.error("Billing push delivery failed:", error);
          pushResults.push({ token_id: token.id, success: false });
        }
      }

      let emailSent = false;
      if (profile?.email) {
        try {
          const notificationType = String(notification.notification_type ?? "subscription");
          const actionButton = notificationType.startsWith("subscription_")
            ? '<p style="margin:24px 0"><a href="jumaa://open/owner-subscription" style="display:inline-block;padding:13px 22px;background:#0B3D2E;color:#ffffff;text-decoration:none;border-radius:8px;font-weight:700">Pay Now</a></p><p>Or open JUMAA and go to Subscriptions.</p>'
            : '<p>Open JUMAA to review this update.</p>';
          await sendBrevoEmail(
            profile.email,
            title,
            `<div style="font-family:Arial,sans-serif;line-height:1.6"><h2>${title}</h2><p>Hello ${profile.full_name ?? "Property Owner"},</p><p>${message}</p>${actionButton}</div>`,
          );
          emailSent = true;
        } catch (error) {
          console.error("Billing email delivery failed:", error);
        }
      }

      return new Response(
        JSON.stringify({
          success: true,
          owner_notification_id: notification.id,
          push_devices: tokens.length,
          push_results: pushResults,
          email_sent: emailSent,
        }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }


    // Accept both direct calls and Supabase Database Webhook payloads.
    // ============================================================
    // OWNER REQUEST RESPONSE FLOW
    // Handles accepted/rejected requests from the JUMAA platform owner.
    // ============================================================
    const ownerRequestId = body?.owner_request_id;
    const ownerRequestAction = body?.action;

    if (
      ownerRequestId &&
      (ownerRequestAction === "accepted" || ownerRequestAction === "rejected")
    ) {
      if (!trustedWebhook) {
        const caller = await authenticateCaller(
          req,
          SUPABASE_URL,
          SUPABASE_SERVICE_ROLE_KEY,
          SUPABASE_ANON_KEY,
        );
        if (!caller) {
          return new Response(
            JSON.stringify({ success: false, error: "A valid user session is required." }),
            { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
          );
        }
        if (caller.role !== "jumaa_owner") {
          return new Response(
            JSON.stringify({ success: false, error: "Only the JUMAA platform owner can dispatch owner-request notifications." }),
            { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } },
          );
        }
      }

      const supabaseHeaders = {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        "Content-Type": "application/json",
      };

      // Load the owner request.
      const requestResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/owner_requests?id=eq.${encodeURIComponent(ownerRequestId)}&select=id,owner_id,request_type,subject,message,status,rejection_reason,requested_until`,
        {
          headers: supabaseHeaders,
        },
      );

      if (!requestResponse.ok) {
        throw new Error("Failed to load owner request.");
      }

      const requestRows = await requestResponse.json();

      if (!requestRows.length) {
        throw new Error("Owner request not found.");
      }

      const ownerRequest = requestRows[0];

      // Load the apartment owner's profile.
      const profileResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(ownerRequest.owner_id)}&select=id,full_name,email`,
        {
          headers: supabaseHeaders,
        },
      );

      if (!profileResponse.ok) {
        throw new Error("Failed to load apartment owner profile.");
      }

      const profiles = await profileResponse.json();

      if (!profiles.length) {
        throw new Error("Apartment owner profile not found.");
      }

      const owner = profiles[0];
      const ownerName = owner.full_name ?? "JUMAA Owner";
      const ownerEmail = owner.email;

      const requestSubject = ownerRequest.subject ?? "your JUMAA request";

      let title;
      let message;

      if (ownerRequestAction === "rejected") {
        const reason =
          ownerRequest.rejection_reason ?? "No reason was provided.";

        title = "JUMAA Request Rejected";
        message = `Your request "${requestSubject}" has been rejected. Reason: ${reason}`;
      } else {
        title = "JUMAA Request Accepted";
        message = `Your request "${requestSubject}" has been accepted by the JUMAA platform owner`;
      }

      // Create the owner's in-app notification.
      const notificationResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/owner_notifications`,
        {
          method: "POST",
          headers: {
            ...supabaseHeaders,
            Prefer: "return=minimal",
          },
          body: JSON.stringify({
            owner_id: ownerRequest.owner_id,
            request_id: ownerRequest.id,
            title,
            message,
            notification_type: `owner_request_${ownerRequestAction}`,
            is_read: false,
          }),
        },
      );

      if (!notificationResponse.ok) {
        const result = await notificationResponse.text();
        console.error("Owner notification insert failed:", result);
      }

      // Load every registered device for the apartment owner.
      const tokenResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/push_tokens?user_id=eq.${encodeURIComponent(ownerRequest.owner_id)}&select=id,token,platform`,
        {
          headers: supabaseHeaders,
        },
      );

      if (!tokenResponse.ok) {
        throw new Error("Failed to load owner push tokens.");
      }

      const tokens = await tokenResponse.json();

      const pushResults = [];

      for (const tokenRecord of tokens) {
        try {
          await sendFcmNotification(tokenRecord.token, title, message, {
            type: `owner_request_${ownerRequestAction}`,
            owner_request_id: String(ownerRequest.id),
          });

          pushResults.push({
            token_id: tokenRecord.id,
            success: true,
          });
        } catch (error) {
          console.error(`FCM failed for owner token ${tokenRecord.id}:`, error);

          pushResults.push({
            token_id: tokenRecord.id,
            success: false,
          });
        }
      }

      // Send the email through Brevo.
      let emailSent = false;

      if (ownerEmail) {
        try {
          const escapedName = String(ownerName)
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");

          const escapedSubject = String(requestSubject)
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");

          const escapedMessage = String(message)
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");

          const emailSubject =
            ownerRequestAction === "rejected"
              ? `JUMAA Request Rejected — ${requestSubject}`
              : `JUMAA Request Accepted — ${requestSubject}`;

          await sendBrevoEmail(
            ownerEmail,
            emailSubject,
            `
              <div style="font-family:Arial,sans-serif;line-height:1.6">
                <h2>${title}</h2>
                <p>Hello <strong>${escapedName}</strong>,</p>
                <p>${escapedMessage}</p>
                <p>
                  <strong>Request:</strong> ${escapedSubject}
                </p>
                ${
                  ownerRequestAction === "rejected"
                    ? "<p>Please review the reason above and contact JUMAA if you need further assistance.</p>"
                    : "<p>Please open JUMAA to continue with the next steps.</p>"
                }
                <p style="margin-top:24px">
                  Regards,<br>
                  <strong>JUMAA</strong>
                </p>
              </div>
            `,
          );

          emailSent = true;
        } catch (error) {
          console.error("Owner request email failed:", error);
        }
      }

      return new Response(
        JSON.stringify({
          success: true,
          owner_request_id: ownerRequest.id,
          owner_id: ownerRequest.owner_id,
          action: ownerRequestAction,
          email_sent: emailSent,
          push_devices: tokens.length,
          push_results: pushResults,
        }),
        {
          status: 200,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    // ============================================================
    // GENERIC NOTIFICATION EVENT
    // Handles rows inserted into public.notifications.
    // ============================================================
    const notificationId =
      body?.notification_id ?? body?.record?.id ?? body?.new?.id;

    const eventTable =
      body?.table ??
      body?.record?.table ??
      body?.new?.table ??
      body?.table_name;

    if (
      eventTable === "notifications" ||
      body?.type === "notification" ||
      body?.notification_id
    ) {
      if (!trustedWebhook) {
        return new Response(
          JSON.stringify({ success: false, error: "Only authenticated database notification webhooks may dispatch this event." }),
          { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
        );
      }

      if (!notificationId) {
        return new Response(
          JSON.stringify({
            success: false,
            error: "notification_id could not be determined from the request.",
          }),
          {
            status: 400,
            headers: {
              ...corsHeaders,
              "Content-Type": "application/json",
            },
          },
        );
      }

      const supabaseHeaders = {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        "Content-Type": "application/json",
      };

      // Load the notification.
      const notificationResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/notifications?id=eq.${encodeURIComponent(notificationId)}&select=id,user_id,property_id,title,message,type,is_read,sender_type,sender_name`,
        {
          headers: supabaseHeaders,
        },
      );

      if (!notificationResponse.ok) {
        throw new Error("Failed to load notification.");
      }

      const notificationRows = await notificationResponse.json();

      if (!notificationRows.length) {
        throw new Error("Notification not found.");
      }

      const notification = notificationRows[0];

      if (!notification.user_id) {
        throw new Error("Notification recipient could not be determined.");
      }

      // ------------------------------------------------------------
      // PROPERTY SUSPENSION GUARD
      //
      // Operational notifications belonging to a suspended property
      // must not be delivered. The notification row may still exist,
      // but FCM delivery is blocked here as a server-side safeguard.
      //
      // JUMAA Owner notifications are not property-scoped and therefore
      // are unaffected by this check.
      // ------------------------------------------------------------
      if (notification.property_id) {
        const propertyResponse = await fetch(
          `${SUPABASE_URL}/rest/v1/properties?id=eq.${encodeURIComponent(notification.property_id)}&select=id,is_suspended`,
          {
            headers: supabaseHeaders,
          },
        );

        if (!propertyResponse.ok) {
          throw new Error("Failed to load notification property status.");
        }

        const propertyRows = await propertyResponse.json();

        if (propertyRows.length && propertyRows[0].is_suspended === true) {
          console.log(
            `Notification ${notification.id} blocked because property ` +
            `${notification.property_id} is suspended.`,
          );

          return new Response(
            JSON.stringify({
              success: true,
              blocked: true,
              reason: "property_suspended",
              notification_id: notification.id,
              property_id: notification.property_id,
            }),
            {
              status: 200,
              headers: {
                ...corsHeaders,
                "Content-Type": "application/json",
              },
            },
          );
        }
      }

      const title = notification.title ?? "JUMAA Notification";
      const message = notification.message ?? "You have a new notification.";

      // Prevent duplicate push processing.
      const eventResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/notification_events`,
        {
          method: "POST",
          headers: {
            ...supabaseHeaders,
            Prefer: "return=representation,resolution=ignore-duplicates",
          },
          body: JSON.stringify({
            event_type: "notification",
            event_id: notification.id,
          }),
        },
      );

      if (!eventResponse.ok) {
        const result = await eventResponse.text();
        console.error("Notification event registration failed:", result);
        throw new Error("Failed to register notification event.");
      }

      const registeredEvents = await eventResponse.json();

      if (!registeredEvents.length) {
        console.log(
          `Notification ${notification.id} has already been processed.`,
        );

        return new Response(
          JSON.stringify({
            success: true,
            duplicate: true,
            notification_id: notification.id,
          }),
          {
            status: 200,
            headers: {
              ...corsHeaders,
              "Content-Type": "application/json",
            },
          },
        );
      }

      // Find every device registered to the notification recipient.
      const tokenResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/push_tokens?user_id=eq.${encodeURIComponent(notification.user_id)}&select=id,token,platform`,
        {
          headers: supabaseHeaders,
        },
      );

      if (!tokenResponse.ok) {
        throw new Error("Failed to load recipient push tokens.");
      }

      const tokens = await tokenResponse.json();

      const profileResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(notification.user_id)}&select=id,full_name,email`,
        { headers: supabaseHeaders },
      );
      if (!profileResponse.ok) {
        throw new Error("Failed to load notification recipient profile.");
      }
      const recipientProfiles = await profileResponse.json();
      const recipient = recipientProfiles[0];

      const pushResults = [];

      for (const tokenRecord of tokens) {
        try {
          const notificationType = String(notification.type ?? "general");
          const isSubscriptionSupportRequest =
            notificationType === "subscription_assistance_request";
          await sendFcmNotification(tokenRecord.token, title, message, {
            type: notificationType,
            notification_id: String(notification.id),
            property_id: String(notification.property_id ?? ""),
            ...(isSubscriptionSupportRequest
              ? { screen: "subscription-assistance-requests", action: "review_request" }
              : notificationType.startsWith("subscription_")
                ? { screen: "owner-subscription", action: "pay_now" }
                : {}),
          });

          pushResults.push({
            token_id: tokenRecord.id,
            success: true,
          });
        } catch (error) {
          console.error(`FCM failed for token ${tokenRecord.id}:`, error);

          pushResults.push({
            token_id: tokenRecord.id,
            success: false,
          });
        }
      }

      // Generic property notifications now use the same three delivery
      // channels: in-app row, FCM push, and branded email.
      let emailSent = false;
      if (recipient?.email) {
        try {
          const safeName = escapeHtml(String(recipient.full_name ?? "JUMAA user"));
          const safeTitle = escapeHtml(String(title));
          const safeMessage = escapeHtml(String(message));
          const notificationType = String(notification.type ?? "general");
          const isSubscriptionSupportRequest =
            notificationType === "subscription_assistance_request";
          const actionUrl = isSubscriptionSupportRequest
            ? "jumaa://open/subscription-assistance-requests"
            : notificationType.startsWith("subscription_")
              ? "jumaa://open/owner-subscription"
              : null;
          const actionButton = actionUrl
            ? `<p style="margin:24px 0"><a href="${actionUrl}" style="display:inline-block;padding:13px 22px;background:#0B3D2E;color:#ffffff;text-decoration:none;border-radius:8px;font-weight:700">${isSubscriptionSupportRequest ? "Review Request" : "Pay Now"}</a></p><p>Or open JUMAA and go to ${isSubscriptionSupportRequest ? "Owner Subscriptions" : "Subscriptions"}.</p>`
            : "<p>Open JUMAA to view the full update and take any required action.</p>";
          await sendBrevoEmail(
            recipient.email,
            String(title),
            `<div style="font-family:Arial,sans-serif;line-height:1.65"><h2>${safeTitle}</h2><p>Hello <strong>${safeName}</strong>,</p><p>${safeMessage}</p>${actionButton}</div>`,
          );
          emailSent = true;
        } catch (error) {
          console.error("Generic notification email failed:", error);
        }
      }

      return new Response(
        JSON.stringify({
          success: true,
          notification_id: notification.id,
          user_id: notification.user_id,
          push_devices: tokens.length,
          push_results: pushResults,
          email_sent: emailSent,
        }),
        {
          status: 200,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    // ============================================================
    // EXISTING BOOKING REQUEST FLOW
    // ============================================================

    const bookingId = body?.booking_id ?? body?.record?.id ?? body?.new?.id;

    if (!bookingId) {
      return new Response(
        JSON.stringify({
          success: false,
          error: "booking_id could not be determined from the request.",
        }),
        {
          status: 400,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    if (!trustedWebhook) {
      return new Response(
        JSON.stringify({ success: false, error: "Only authenticated server events may dispatch booking notifications." }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const supabaseHeaders = {
      apikey: SUPABASE_SERVICE_ROLE_KEY,
      Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      "Content-Type": "application/json",
    };

    // 1. Load booking request.
    const bookingResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/booking_requests?id=eq.${encodeURIComponent(bookingId)}&select=id,property_id,unit_id,applicant_name,applicant_email,applicant_phone,status`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!bookingResponse.ok) {
      throw new Error("Failed to load booking request.");
    }

    const bookings = await bookingResponse.json();

    if (!bookings.length) {
      throw new Error("Booking request not found.");
    }

    const booking = bookings[0];

    // 2. Check property suspension BEFORE registering the notification
    // event. A suspended property is operationally paused, so no
    // server-generated booking notification should be processed.
    const propertyStatusResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/properties?id=eq.${encodeURIComponent(booking.property_id)}&select=id,is_suspended`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!propertyStatusResponse.ok) {
      throw new Error("Failed to load property suspension status.");
    }

    const propertyStatusRows = await propertyStatusResponse.json();

    if (
      propertyStatusRows.length &&
      propertyStatusRows[0].is_suspended === true
    ) {
      console.log(
        `Booking notification blocked because property ` +
        `${booking.property_id} is suspended.`,
      );

      return new Response(
        JSON.stringify({
          success: true,
          blocked: true,
          reason: "property_suspended",
          property_id: booking.property_id,
          booking_id: booking.id,
        }),
        {
          status: 200,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    // 3. Prevent duplicate notifications if the webhook retries.
    const eventResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/notification_events`,
      {
        method: "POST",
        headers: {
          ...supabaseHeaders,
          Prefer: "return=representation,resolution=ignore-duplicates",
        },
        body: JSON.stringify({
          event_type: "booking_request",
          event_id: booking.id,
        }),
      },
    );

    if (!eventResponse.ok) {
      const result = await eventResponse.text();
      console.error("Notification event registration failed:", result);
      throw new Error("Failed to register notification event.");
    }

    const registeredEvents = await eventResponse.json();

    if (!registeredEvents.length) {
      console.log(`Booking ${booking.id} notification already processed.`);

      return new Response(
        JSON.stringify({
          success: true,
          duplicate: true,
          booking_id: booking.id,
        }),
        {
          status: 200,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    // 4. Load property and landlord.
    const propertyResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/properties?id=eq.${encodeURIComponent(booking.property_id)}&select=id,name,landlord_id,is_suspended`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!propertyResponse.ok) {
      throw new Error("Failed to load property.");
    }

    const properties = await propertyResponse.json();

    if (!properties.length || !properties[0].landlord_id) {
      throw new Error("Property landlord could not be determined.");
    }

    const property = properties[0];

    // 5. Resolve landlord Auth ID.
    const landlordResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/landlords?id=eq.${encodeURIComponent(property.landlord_id)}&select=id,auth_user_id,full_name,email`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!landlordResponse.ok) {
      throw new Error("Failed to load landlord.");
    }

    const landlords = await landlordResponse.json();

    if (!landlords.length) {
      throw new Error("Landlord not found.");
    }

    const landlord = landlords[0];
    const landlordAuthId = landlord.auth_user_id ?? landlord.id;

    if (!landlordAuthId) {
      throw new Error("Landlord Auth ID could not be determined.");
    }

    // 6. Load exact unit.
    const unitResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/units?id=eq.${encodeURIComponent(booking.unit_id)}&select=id,unit_number,unit_type`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!unitResponse.ok) {
      throw new Error("Failed to load unit.");
    }

    const units = await unitResponse.json();

    const unit = units.length ? units[0] : null;
    const unitLabel = unit?.unit_number
      ? `Unit ${unit.unit_number}`
      : "your apartment unit";

    const propertyName = property.name ?? "your property";

    const title = "🏠 New Booking Request";
    const message = `${booking.applicant_name} requested ${unitLabel} at ${propertyName}.`;

    // 7. Create in-app notification.
    const notificationResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/notifications`,
      {
        method: "POST",
        headers: {
          ...supabaseHeaders,
          Prefer: "return=minimal",
        },
        body: JSON.stringify({
          user_id: landlordAuthId,
          property_id: booking.property_id,
          title,
          message,
          type: "booking_request",
          is_read: false,
          sender_type: "jumaa",
          sender_name: "JUMAA",
        }),
      },
    );

    if (!notificationResponse.ok) {
      const result = await notificationResponse.text();
      console.error("Notification insert failed:", result);
    }

    // 8. Get all registered landlord devices.
    const tokenResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/push_tokens?user_id=eq.${encodeURIComponent(landlordAuthId)}&select=id,token,platform`,
      {
        headers: supabaseHeaders,
      },
    );

    if (!tokenResponse.ok) {
      throw new Error("Failed to load landlord push tokens.");
    }

    const tokens = await tokenResponse.json();

    // 9. Send push to every registered device.
    const pushResults = [];

    for (const tokenRecord of tokens) {
      try {
        await sendFcmNotification(tokenRecord.token, title, message, {
          type: "booking_request",
          booking_id: String(booking.id),
          property_id: String(booking.property_id),
          unit_id: String(booking.unit_id),
        });

        pushResults.push({
          token_id: tokenRecord.id,
          success: true,
        });
      } catch (error) {
        console.error(`FCM failed for token ${tokenRecord.id}:`, error);

        pushResults.push({
          token_id: tokenRecord.id,
          success: false,
        });
      }
    }

    // 10. Send email.
    let emailSent = false;

    if (landlord.email) {
      try {
        await sendBrevoEmail(
          landlord.email,
          `${title} — ${propertyName}`,
          `
            <div style="font-family:Arial,sans-serif;line-height:1.6">
              <h2>${title}</h2>
              <p>Hello ${landlord.full_name ?? "Landlord"},</p>
              <p>
                You have received a new booking request.
              </p>
              <p>
                <strong>Applicant:</strong> ${booking.applicant_name}<br>
                <strong>Unit:</strong> ${unitLabel}<br>
                <strong>Property:</strong> ${propertyName}
              </p>
              <p>
                Please open JUMAA to review the booking request.
              </p>
            </div>
          `,
        );

        emailSent = true;
      } catch (error) {
        console.error("Booking email failed:", error);
      }
    }

    return new Response(
      JSON.stringify({
        success: true,
        booking_id: booking.id,
        landlord_id: landlord.id,
        landlord_auth_user_id: landlordAuthId,
        notification_created: notificationResponse.ok,
        push_devices: tokens.length,
        push_results: pushResults,
        email_sent: emailSent,
      }),
      {
        status: 200,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  } catch (error) {
    console.error("JUMAA notification error:", error);

    return new Response(
      JSON.stringify({
        success: false,
        error: error instanceof Error ? error.message : String(error),
      }),
      {
        status: 500,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  }
});
