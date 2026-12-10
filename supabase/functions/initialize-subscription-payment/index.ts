import { corsHeaders } from "../_shared/cors.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(
      JSON.stringify({ success: false, error: "Method not allowed." }),
      { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }

  // The property-scoped payment initializer is intentionally retired after
  // the owner-level billing cutover. Existing legacy payment records and
  // already-created Paystack checkouts are still handled by the webhook.
  return new Response(
    JSON.stringify({
      success: false,
      code: "OWNER_LEVEL_BILLING_REQUIRED",
      error: "JUMAA subscriptions are now combined across all properties owned by one account. Update JUMAA to the latest version and use the Owner Subscription page.",
    }),
    {
      status: 410,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    },
  );
});
