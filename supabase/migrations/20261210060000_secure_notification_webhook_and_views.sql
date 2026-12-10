-- Secure notification dispatch and close public SECURITY DEFINER view exposure.
--
-- The database webhook and the Paystack Edge Function obtain the same
-- randomly generated credential from Supabase Vault. The credential is
-- never stored in source control or exposed to anon/authenticated roles.

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM vault.decrypted_secrets
    WHERE name = 'jumaa_notification_webhook_secret'
  ) THEN
    PERFORM vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'jumaa_notification_webhook_secret',
      'Private credential for trusted JUMAA notification dispatch'
    );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_jumaa_notification_webhook_secret()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT secret.decrypted_secret
  FROM vault.decrypted_secrets AS secret
  WHERE secret.name = 'jumaa_notification_webhook_secret'
  LIMIT 1;
$function$;

REVOKE ALL ON FUNCTION public.get_jumaa_notification_webhook_secret()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_jumaa_notification_webhook_secret()
  TO service_role;

CREATE OR REPLACE FUNCTION public.send_jumaa_notification_webhook()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_webhook_secret text;
BEGIN
  SELECT secret.decrypted_secret
    INTO v_webhook_secret
  FROM vault.decrypted_secrets AS secret
  WHERE secret.name = 'jumaa_notification_webhook_secret'
  LIMIT 1;

  IF v_webhook_secret IS NULL OR length(v_webhook_secret) < 32 THEN
    RAISE EXCEPTION 'JUMAA notification webhook credential is missing or invalid';
  END IF;

  PERFORM net.http_post(
    url := 'https://pdezijwjfqyulkkuhoun.supabase.co/functions/v1/send-jumaa-notification',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-jumaa-notification-secret', v_webhook_secret
    ),
    body := jsonb_build_object(
      'type', 'INSERT',
      'table', 'notifications',
      'schema', 'public',
      'record', jsonb_build_object(
        'id', NEW.id,
        'user_id', NEW.user_id,
        'title', NEW.title,
        'message', NEW.message
      )
    )
  );

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.send_jumaa_notification_webhook()
  FROM PUBLIC, anon, authenticated;

-- These views bypass the underlying table RLS and expose private property
-- payment/contact fields. The Flutter marketplace uses the curated
-- get_public_marketplace() RPC instead; no client-side consumer needs them.
REVOKE ALL ON TABLE public.boosted_properties, public.property_like_counts
  FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.boosted_properties, public.property_like_counts
  TO service_role;
