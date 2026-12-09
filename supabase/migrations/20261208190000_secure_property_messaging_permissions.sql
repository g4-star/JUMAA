-- JUMAA: enforce the approved property messaging matrix at the database boundary.
-- Account hierarchy:
--   owner   <-> assigned landlord
--   landlord <-> property owner and active tenants of the same property
--   tenant  <-> assigned landlord only
--   public/customer accounts may contact the assigned landlord only.
-- Tenants cannot contact owners or tenants in other properties.

CREATE OR REPLACE FUNCTION public.can_message_property_users(
  p_property_id uuid,
  p_user_a uuid,
  p_user_b uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_user_a IS NOT NULL
     AND p_user_b IS NOT NULL
     AND p_user_a <> p_user_b
     AND EXISTS (
       SELECT 1
       FROM public.properties p
       JOIN public.profiles a ON a.id = p_user_a
       JOIN public.profiles b ON b.id = p_user_b
       WHERE p.id = p_property_id
         AND (
           -- Property owner and the landlord assigned to that property.
           (
             lower(trim(coalesce(a.role, ''))) = 'owner'
             AND a.id = p.owner_id
             AND lower(trim(coalesce(b.role, ''))) = 'landlord'
             AND b.id = p.landlord_id
           )
           OR
           (
             lower(trim(coalesce(b.role, ''))) = 'owner'
             AND b.id = p.owner_id
             AND lower(trim(coalesce(a.role, ''))) = 'landlord'
             AND a.id = p.landlord_id
           )
           OR
           -- Assigned landlord and an active tenant of this property.
           (
             lower(trim(coalesce(a.role, ''))) = 'landlord'
             AND a.id = p.landlord_id
             AND lower(trim(coalesce(b.role, ''))) = 'tenant'
             AND EXISTS (
               SELECT 1 FROM public.tenants t
               WHERE t.auth_user_id = b.id
                 AND t.property_id = p.id
                 AND lower(trim(coalesce(t.account_status, ''))) = 'active'
             )
           )
           OR
           (
             lower(trim(coalesce(b.role, ''))) = 'landlord'
             AND b.id = p.landlord_id
             AND lower(trim(coalesce(a.role, ''))) = 'tenant'
             AND EXISTS (
               SELECT 1 FROM public.tenants t
               WHERE t.auth_user_id = a.id
                 AND t.property_id = p.id
                 AND lower(trim(coalesce(t.account_status, ''))) = 'active'
             )
           )
           OR
           -- An authenticated marketplace user may contact this listing's
           -- assigned landlord. This does not grant access to tenant accounts.
           (
             lower(trim(coalesce(a.role, ''))) IN ('user', 'public', 'customer')
             AND lower(trim(coalesce(b.role, ''))) = 'landlord'
             AND b.id = p.landlord_id
           )
           OR
           (
             lower(trim(coalesce(b.role, ''))) IN ('user', 'public', 'customer')
             AND lower(trim(coalesce(a.role, ''))) = 'landlord'
             AND a.id = p.landlord_id
           )
         )
     );
$$;

ALTER FUNCTION public.can_message_property_users(uuid, uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.can_message_property_users(uuid, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_message_property_users(uuid, uuid, uuid) TO authenticated;

-- Only a trusted SECURITY DEFINER RPC may create conversations and add participants.
-- The previous participant INSERT policy let an existing participant add arbitrary users.
DROP POLICY IF EXISTS "conversation_participants_can_view" ON public.conversations;
DROP POLICY IF EXISTS "authenticated_can_create_conversations" ON public.conversations;
DROP POLICY IF EXISTS "users_view_own_conversations" ON public.conversations;
DROP POLICY IF EXISTS "users_create_conversations" ON public.conversations;
DROP POLICY IF EXISTS "jumaa_users_view_own_conversations" ON public.conversations;
DROP POLICY IF EXISTS "jumaa_users_create_conversations" ON public.conversations;

DROP POLICY IF EXISTS "participants_can_view_participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "authenticated_can_add_conversation_participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "users_add_conversation_participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "users_view_conversation_participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "jumaa_users_view_conversation_participants" ON public.conversation_participants;
DROP POLICY IF EXISTS "jumaa_users_add_conversation_participants" ON public.conversation_participants;

DROP POLICY IF EXISTS "conversation_participants_can_view_messages" ON public.messages;
DROP POLICY IF EXISTS "conversation_participants_can_send_messages" ON public.messages;
DROP POLICY IF EXISTS "message_receiver_can_update_status" ON public.messages;
DROP POLICY IF EXISTS "users_view_conversation_messages" ON public.messages;
DROP POLICY IF EXISTS "users_send_conversation_messages" ON public.messages;
DROP POLICY IF EXISTS "jumaa_users_view_conversation_messages" ON public.messages;
DROP POLICY IF EXISTS "jumaa_users_send_conversation_messages" ON public.messages;
DROP POLICY IF EXISTS "jumaa_message_receiver_update_status" ON public.messages;

CREATE POLICY "jumaa_users_view_own_conversations"
ON public.conversations FOR SELECT TO authenticated
USING (public.is_conversation_participant(id, auth.uid()));

CREATE POLICY "jumaa_users_view_conversation_participants"
ON public.conversation_participants FOR SELECT TO authenticated
USING (public.is_conversation_participant(conversation_id, auth.uid()));

CREATE POLICY "jumaa_users_view_conversation_messages"
ON public.messages FOR SELECT TO authenticated
USING (
  public.is_conversation_participant(conversation_id, auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.conversations c
    WHERE c.id = messages.conversation_id
      AND public.can_message_property_users(
        c.property_id, messages.sender_id, messages.receiver_id
      )
  )
);

CREATE POLICY "jumaa_users_send_conversation_messages"
ON public.messages FOR INSERT TO authenticated
WITH CHECK (
  sender_id = auth.uid()
  AND public.is_conversation_participant(conversation_id, auth.uid())
  AND public.is_conversation_participant(conversation_id, receiver_id)
  AND EXISTS (
    SELECT 1
    FROM public.conversations c
    WHERE c.id = messages.conversation_id
      AND public.can_message_property_users(
        c.property_id, sender_id, receiver_id
      )
  )
);

CREATE POLICY "jumaa_message_receiver_update_status"
ON public.messages FOR UPDATE TO authenticated
USING (
  receiver_id = auth.uid()
  AND public.is_conversation_participant(conversation_id, auth.uid())
)
WITH CHECK (
  receiver_id = auth.uid()
  AND public.is_conversation_participant(conversation_id, auth.uid())
);

-- Prevent a recipient from editing message content or changing message ownership
-- while still allowing the existing delivered/read status updates.
CREATE OR REPLACE FUNCTION public.guard_message_status_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    IF OLD.receiver_id <> auth.uid() THEN
      RAISE EXCEPTION 'Only the message recipient may update its status';
    END IF;

    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
       OR NEW.receiver_id IS DISTINCT FROM OLD.receiver_id
       OR NEW.message IS DISTINCT FROM OLD.message
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Message content and participants are immutable';
    END IF;

    IF OLD.status = 'sent' AND NEW.status NOT IN ('delivered', 'read') THEN
      RAISE EXCEPTION 'Invalid message status transition';
    ELSIF OLD.status = 'delivered' AND NEW.status <> 'read' THEN
      RAISE EXCEPTION 'Invalid message status transition';
    ELSIF OLD.status = 'read' AND NEW.status <> 'read' THEN
      RAISE EXCEPTION 'Read messages cannot move backwards';
    END IF;

    IF NEW.status IN ('delivered', 'read') THEN
      NEW.delivered_at := coalesce(NEW.delivered_at, now());
    END IF;
    IF NEW.status = 'read' THEN
      NEW.read_at := coalesce(NEW.read_at, now());
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_message_status_update ON public.messages;
CREATE TRIGGER guard_message_status_update
BEFORE UPDATE ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.guard_message_status_update();

-- Revoke direct conversation/participant creation. The SECURITY DEFINER RPC below
-- runs as its owner and is the only supported creation path.
REVOKE INSERT ON public.conversations FROM authenticated;
REVOKE INSERT ON public.conversation_participants FROM authenticated;

CREATE OR REPLACE FUNCTION public.get_or_create_apartment_conversation(
  p_property_id uuid,
  p_receiver_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_conversation_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_property_id IS NULL OR p_receiver_id IS NULL THEN
    RAISE EXCEPTION 'Property and recipient are required';
  END IF;

  IF NOT public.can_message_property_users(
    p_property_id, v_user_id, p_receiver_id
  ) THEN
    RAISE EXCEPTION 'You are not allowed to message this person for this property';
  END IF;

  SELECT c.id
  INTO v_conversation_id
  FROM public.conversations c
  WHERE c.property_id = p_property_id
    AND public.is_conversation_participant(c.id, v_user_id)
    AND public.is_conversation_participant(c.id, p_receiver_id)
    AND (
      SELECT count(*)
      FROM public.conversation_participants cp
      WHERE cp.conversation_id = c.id
    ) = 2
  ORDER BY c.created_at DESC
  LIMIT 1;

  IF v_conversation_id IS NOT NULL THEN
    RETURN v_conversation_id;
  END IF;

  INSERT INTO public.conversations(property_id)
  VALUES (p_property_id)
  RETURNING id INTO v_conversation_id;

  INSERT INTO public.conversation_participants(conversation_id, profile_id)
  VALUES (v_conversation_id, v_user_id),
         (v_conversation_id, p_receiver_id);

  RETURN v_conversation_id;
END;
$$;

ALTER FUNCTION public.get_or_create_apartment_conversation(uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.get_or_create_apartment_conversation(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_or_create_apartment_conversation(uuid, uuid) TO authenticated;

-- Return only contacts the caller is permitted to message for this property.
CREATE OR REPLACE FUNCTION public.get_messaging_contacts(p_property_id uuid)
RETURNS TABLE (
  profile_id uuid,
  role text,
  display_name text,
  can_chat boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT DISTINCT target.id,
         lower(trim(target.role))::text,
         coalesce(nullif(trim(target.full_name), ''), initcap(target.role))::text,
         true
  FROM public.properties p
  JOIN public.profiles caller ON caller.id = auth.uid()
  JOIN public.profiles target ON (
    -- Owner sees only the assigned landlord.
    (lower(trim(caller.role)) = 'owner'
      AND caller.id = p.owner_id
      AND target.id = p.landlord_id
      AND lower(trim(target.role)) = 'landlord')
    OR
    -- Tenant sees only the assigned landlord, and must be active.
    (lower(trim(caller.role)) = 'tenant'
      AND target.id = p.landlord_id
      AND lower(trim(target.role)) = 'landlord'
      AND EXISTS (
        SELECT 1 FROM public.tenants t
        WHERE t.auth_user_id = caller.id
          AND t.property_id = p.id
          AND lower(trim(coalesce(t.account_status, ''))) = 'active'
      ))
    OR
    -- Landlord sees the property owner and active tenants of this property.
    (lower(trim(caller.role)) = 'landlord'
      AND caller.id = p.landlord_id
      AND (
        (target.id = p.owner_id AND lower(trim(target.role)) = 'owner')
        OR
        (lower(trim(target.role)) = 'tenant' AND EXISTS (
          SELECT 1 FROM public.tenants t
          WHERE t.auth_user_id = target.id
            AND t.property_id = p.id
            AND lower(trim(coalesce(t.account_status, ''))) = 'active'
        ))
      ))
    OR
    -- Authenticated marketplace users can contact the listing landlord.
    (lower(trim(caller.role)) IN ('user', 'public', 'customer')
      AND target.id = p.landlord_id
      AND lower(trim(target.role)) = 'landlord')
  )
  WHERE p.id = p_property_id
    AND auth.uid() IS NOT NULL
    AND target.id <> auth.uid()
  ORDER BY 3;
$$;

ALTER FUNCTION public.get_messaging_contacts(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.get_messaging_contacts(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_messaging_contacts(uuid) TO authenticated;
