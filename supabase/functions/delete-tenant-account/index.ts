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

    const { data: property, error: propertyReadError } = await admin
      .from("properties")
      .select("id, owner_id, name")
      .eq("id", tenant.property_id)
      .maybeSingle();
    if (propertyReadError) throw propertyReadError;
    if (!property || !property.owner_id) {
      return json({
        success: false,
        error: "The tenant's property does not have a valid property owner. Account removal was not completed.",
      }, 409);
    }

    const { data: profile, error: profileReadError } = await admin
      .from("profiles")
      .select("*")
      .eq("id", caller.id)
      .maybeSingle();
    if (profileReadError) throw profileReadError;

    const { data: unit, error: unitReadError } = tenant.unit_id
      ? await admin.from("units").select("id, status, unit_number").eq("id", tenant.unit_id).eq("property_id", tenant.property_id).maybeSingle()
      : { data: null, error: null };
    if (unitReadError) throw unitReadError;

    const { error: processingError } = await admin
      .from("tenant_account_deletion_requests")
      .update({ status: "processing" })
      .eq("id", requestId)
      .eq("status", deletionRequest.status);
    if (processingError) throw processingError;

    let tenantUnlinked = false;
    let profileRemoved = false;
    let unitVacated = false;
    let ownerNotificationId: string | null = null;

    try {
      // Keep tenant/property/financial/chat rows. Remove the login link and
      // release the original Auth email for a later registration elsewhere.
      const { data: updatedTenant, error: tenantUpdateError } = await admin
        .from("tenants")
        .update({
          auth_user_id: null,
          account_status: "inactive",
          email: `closed+tenant-${tenant.id}@deleted.jumaa.invalid`,
        })
        .eq("id", tenant.id)
        .eq("auth_user_id", caller.id)
        .select("id")
        .maybeSingle();
      if (tenantUpdateError) throw tenantUpdateError;
      if (!updatedTenant) throw new Error("Tenant account changed while deletion was being processed.");
      tenantUnlinked = true;

      if (profile) {
        const { error: profileDeleteError } = await admin
          .from("profiles").delete().eq("id", caller.id);
        if (profileDeleteError) throw profileDeleteError;
        profileRemoved = true;
      }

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
          unitVacated = true;
        }
      }

      const tenantName = tenant.full_name?.trim() || "A tenant";
      const propertyName = property.name?.trim() || "your property";
      const unitLabel = unit?.unit_number
        ? `Unit ${unit.unit_number}`
        : "an unassigned unit";

      // This notification is addressed only to the actual property owner.
      // Its non-general type prevents the property-announcement fan-out
      // trigger from copying it to landlords or other tenants. A null
      // property_id also keeps the owner deletion alert independent of the
      // property's operational-notification suspension guard.
      const { data: ownerNotification, error: notificationError } = await admin
        .from("notifications")
        .insert({
          user_id: property.owner_id,
          title: "Tenant removed from your property",
          message: `${tenantName} (${unitLabel}) has been removed from ${propertyName}. Their login access has been disabled. Historical financial records have been retained.`,
          type: "tenant_deleted",
          is_read: false,
          property_id: null,
          sender_type: "system",
          sender_name: "JUMAA",
        })
        .select("id")
        .single();
      if (notificationError) throw notificationError;
      ownerNotificationId = ownerNotification.id;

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
      if (authUpdateError) throw authUpdateError;
    } catch (error) {
      // If the final Auth operation fails, compensate for the notification
      // insert as well as restoring the tenant's database access.
      if (ownerNotificationId) {
        await admin.from("notifications").delete().eq("id", ownerNotificationId);
      }
      // Restore database access if the Auth account could not be disabled.
      if (unitVacated && unit?.id && unit.status) {
        await admin.from("units").update({ status: unit.status }).eq("id", unit.id);
      }
      if (profileRemoved && profile) {
        await admin.from("profiles").upsert(profile, { onConflict: "id" });
      }
      if (tenantUnlinked) {
        await admin.from("tenants")
          .update({
            auth_user_id: caller.id,
            account_status: tenant.account_status ?? "active",
            email: tenant.email,
          })
          .eq("id", tenant.id);
      }
      await admin.from("tenant_account_deletion_requests")
        .update({ status: "approved" }).eq("id", requestId);
      throw error;
    }

    const { error: completedError } = await admin
      .from("tenant_account_deletion_requests")
      .update({ status: "completed", completed_at: new Date().toISOString() })
      .eq("id", requestId);
    if (completedError) {
      // The account has already been disabled. Keep the processing state for
      // administrative reconciliation rather than pretending the deletion failed.
      console.error("Tenant deletion completion status update failed:", completedError.message);
    }

    return json({
      success: true,
      message: "Tenant login access has been removed. Historical database records remain retained, and the original email address is available for a future registration.",
      tenant_id: tenant.id,
      property_id: tenant.property_id,
      unit_id: tenant.unit_id ?? null,
      owner_notification_id: ownerNotificationId,
      owner_notified: ownerNotificationId !== null,
      email_released: true,
      history_retained: true,
      request_status: completedError ? "processing" : "completed",
    });
  } catch (error) {
    console.error("delete-tenant-account error:", error);
    return json({
      success: false,
      error: error instanceof Error ? error.message : "Tenant account deletion failed.",
    }, 500);
  }
});
