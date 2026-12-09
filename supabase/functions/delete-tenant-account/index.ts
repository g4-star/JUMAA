import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

function json(data: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ success: false, error: "Method not allowed." }, 405);

  try {
    if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY) {
      throw new Error("Supabase environment variables are not configured.");
    }

    const authorization = req.headers.get("Authorization") ?? "";
    if (!authorization.startsWith("Bearer ")) {
      return json({ success: false, error: "Authentication is required." }, 401);
    }
    const jwt = authorization.slice("Bearer ".length).trim();
    const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
    const { data: { user: caller }, error: authError } = await admin.auth.getUser(jwt);
    if (authError || !caller) {
      return json({ success: false, error: "Invalid or expired authentication session." }, 401);
    }

    const body = await req.json();
    const requestId = typeof body?.request_id === "string" ? body.request_id.trim() : "";
    if (!requestId) {
      return json({ success: false, error: "request_id is required. Direct tenant deletion is disabled." }, 400);
    }

    const { data: deletionRequest, error: requestError } = await admin
      .from("tenant_account_deletion_requests")
      .select("*")
      .eq("id", requestId)
      .maybeSingle();
    if (requestError) throw requestError;
    if (!deletionRequest) return json({ success: false, error: "Deletion request was not found." }, 404);
    if (deletionRequest.status !== "approved" && deletionRequest.status !== "processing") {
      return json({ success: false, error: "The tenant has not approved this deletion request." }, 403);
    }
    if (deletionRequest.tenant_auth_user_id !== caller.id) {
      return json({ success: false, error: "Only the tenant who authenticated this request can complete deletion." }, 403);
    }

    const { data: tenant, error: tenantError } = await admin
      .from("tenants")
      .select("id, property_id, unit_id, auth_user_id, full_name, email, phone, account_status")
      .eq("id", deletionRequest.tenant_id)
      .maybeSingle();
    if (tenantError) throw tenantError;
    if (!tenant || tenant.auth_user_id !== caller.id) {
      return json({ success: false, error: "The tenant account no longer matches this request." }, 409);
    }

    const { data: profile, error: profileReadError } = await admin
      .from("profiles")
      .select("id, email, full_name, phone, role")
      .eq("id", caller.id)
      .maybeSingle();
    if (profileReadError) throw profileReadError;

    const { data: unit, error: unitReadError } = tenant.unit_id
      ? await admin.from("units").select("id, status").eq("id", tenant.unit_id).eq("property_id", tenant.property_id).maybeSingle()
      : { data: null, error: null };
    if (unitReadError) throw unitReadError;

    await admin.from("tenant_account_deletion_requests")
      .update({ status: "processing" }).eq("id", requestId);

    // Keep the tenant/property/financial/chat history. Unlink the account and
    // replace the Auth email with a reserved .invalid address so the original
    // email can be registered again for a different apartment.
    const { error: tenantUpdateError } = await admin
      .from("tenants")
      .update({ auth_user_id: null, account_status: "inactive" })
      .eq("id", tenant.id)
      .eq("auth_user_id", caller.id);
    if (tenantUpdateError) throw tenantUpdateError;

    const { error: profileDeleteError } = await admin
      .from("profiles").delete().eq("id", caller.id);
    if (profileDeleteError) throw profileDeleteError;

    if (unit?.id) {
      const { count, error: otherTenantError } = await admin
        .from("tenants")
        .select("id", { count: "exact", head: true })
        .eq("unit_id", unit.id)
        .eq("account_status", "active");
      if (otherTenantError) throw otherTenantError;
      if ((count ?? 0) === 0) {
        const { error: unitUpdateError } = await admin
          .from("units").update({ status: "vacant" }).eq("id", unit.id);
        if (unitUpdateError) throw unitUpdateError;
      }
    }

    const releasedEmail = `closed+${caller.id}@deleted.jumaa.invalid`;
    const { error: authUpdateError } = await admin.auth.admin.updateUserById(caller.id, {
      email: releasedEmail,
      email_confirm: false,
      ban_duration: "876000h",
      user_metadata: {
        account_closed: true,
        account_closed_at: new Date().toISOString(),
      },
    });

    if (authUpdateError) {
      // Restore the relational account if Auth could not be safely disabled.
      await admin.from("tenants")
        .update({ auth_user_id: caller.id, account_status: tenant.account_status ?? "active" })
        .eq("id", tenant.id);
      if (profile) {
        await admin.from("profiles").upsert(profile, { onConflict: "id" });
      }
      if (unit?.id && unit.status) {
        await admin.from("units").update({ status: unit.status }).eq("id", unit.id);
      }
      throw authUpdateError;
    }

    const { error: completedError } = await admin
      .from("tenant_account_deletion_requests")
      .update({ status: "completed", completed_at: new Date().toISOString() })
      .eq("id", requestId);
    if (completedError) throw completedError;

    return json({
      success: true,
      message: "Tenant account access has been removed. Property, rent and conversation history were retained, and the email address is available for a future registration.",
      tenant_id: tenant.id,
      property_id: tenant.property_id,
      unit_id: tenant.unit_id ?? null,
      email_released: true,
      history_retained: true,
    });
  } catch (error) {
    console.error("delete-tenant-account error:", error);
    return json({
      success: false,
      error: error instanceof Error ? error.message : "Tenant account deletion failed.",
    }, 500);
  }
});
