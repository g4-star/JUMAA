-- JUMAA: a conversation participant may read only messages addressed to
-- them or sent by them. This prevents a stale/legacy group participant from
-- reading messages exchanged by two other members of the same conversation.

DROP POLICY IF EXISTS "jumaa_users_view_conversation_messages"
ON public.messages;

CREATE POLICY "jumaa_users_view_conversation_messages"
ON public.messages
FOR SELECT
TO authenticated
USING (
  (
    auth.uid() = messages.sender_id
    OR auth.uid() = messages.receiver_id
  )
  AND public.is_conversation_participant(messages.conversation_id, auth.uid())
  AND public.is_conversation_participant(messages.conversation_id, messages.sender_id)
  AND public.is_conversation_participant(messages.conversation_id, messages.receiver_id)
  AND EXISTS (
    SELECT 1
    FROM public.conversations c
    WHERE c.id = messages.conversation_id
      AND public.can_message_property_users(
        c.property_id,
        messages.sender_id,
        messages.receiver_id
      )
  )
);
