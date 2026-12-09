-- Message editing and threaded replies for direct property conversations.
alter table public.messages
  add column if not exists edited_at timestamptz,
  add column if not exists reply_to_message_id uuid
    references public.messages(id) on delete set null;

create index if not exists idx_messages_reply_to
  on public.messages(reply_to_message_id)
  where reply_to_message_id is not null;

-- A reply must point to a visible message in the same conversation and
-- between the same two participants. The sender remains the authenticated user.
create or replace function public.guard_message_reply_insert()
returns trigger
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_parent public.messages%rowtype;
begin
  if new.reply_to_message_id is null then
    return new;
  end if;

  if auth.uid() is null or new.sender_id <> auth.uid() then
    raise exception 'Authentication required to reply to a message';
  end if;

  select * into v_parent
  from public.messages
  where id = new.reply_to_message_id
  for share;

  if not found
     or v_parent.conversation_id <> new.conversation_id
     or v_parent.deleted_for_everyone_at is not null
     or (v_parent.sender_id = auth.uid() and v_parent.deleted_for_sender_at is not null)
     or (v_parent.receiver_id = auth.uid() and v_parent.deleted_for_receiver_at is not null)
     or (v_parent.sender_id <> new.receiver_id and v_parent.receiver_id <> new.receiver_id)
     or (v_parent.sender_id <> new.sender_id and v_parent.receiver_id <> new.sender_id) then
    raise exception 'The message you are replying to is not in this conversation';
  end if;

  return new;
end;
$$;

drop trigger if exists guard_message_reply_insert on public.messages;
create trigger guard_message_reply_insert
before insert on public.messages
for each row execute function public.guard_message_reply_insert();

-- Add an explicit, short-lived edit path to the existing message guard.
create or replace function public.guard_message_status_update()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if current_setting('jumaa.allow_message_edit', true) = 'on' then
    if auth.uid() is not null and auth.uid() <> old.sender_id then
      raise exception 'Only the sender may edit a message';
    end if;
    if new.id is distinct from old.id
       or new.conversation_id is distinct from old.conversation_id
       or new.sender_id is distinct from old.sender_id
       or new.receiver_id is distinct from old.receiver_id
       or new.created_at is distinct from old.created_at
       or new.status is distinct from old.status
       or new.delivered_at is distinct from old.delivered_at
       or new.read_at is distinct from old.read_at
       or new.deleted_for_sender_at is distinct from old.deleted_for_sender_at
       or new.deleted_for_receiver_at is distinct from old.deleted_for_receiver_at
       or new.deleted_for_everyone_at is distinct from old.deleted_for_everyone_at
       or new.reply_to_message_id is distinct from old.reply_to_message_id
       or old.deleted_for_everyone_at is not null
       or new.edited_at is null
       or new.message is not distinct from old.message then
      raise exception 'Invalid message edit';
    end if;
    return new;
  end if;

  if current_setting('jumaa.allow_message_delete', true) = 'on' then
    if auth.uid() is not null and auth.uid() <> old.sender_id then
      raise exception 'Only the sender may delete a message for everyone';
    end if;
    if new.id is distinct from old.id
       or new.conversation_id is distinct from old.conversation_id
       or new.sender_id is distinct from old.sender_id
       or new.receiver_id is distinct from old.receiver_id
       or new.created_at is distinct from old.created_at
       or new.status is distinct from old.status
       or new.delivered_at is distinct from old.delivered_at
       or new.read_at is distinct from old.read_at
       or new.deleted_for_sender_at is distinct from old.deleted_for_sender_at
       or new.deleted_for_receiver_at is distinct from old.deleted_for_receiver_at
       or new.edited_at is distinct from old.edited_at
       or new.reply_to_message_id is distinct from old.reply_to_message_id
       or old.deleted_for_everyone_at is not null
       or new.deleted_for_everyone_at is null
       or new.message <> 'This message was deleted' then
      raise exception 'Invalid message deletion update';
    end if;
    return new;
  end if;

  if auth.uid() is not null then
    if new.deleted_for_sender_at is distinct from old.deleted_for_sender_at
       or new.deleted_for_receiver_at is distinct from old.deleted_for_receiver_at then
      if new.id is distinct from old.id
         or new.conversation_id is distinct from old.conversation_id
         or new.sender_id is distinct from old.sender_id
         or new.receiver_id is distinct from old.receiver_id
         or new.message is distinct from old.message
         or new.status is distinct from old.status
         or new.created_at is distinct from old.created_at
         or new.delivered_at is distinct from old.delivered_at
         or new.read_at is distinct from old.read_at
         or new.deleted_for_everyone_at is distinct from old.deleted_for_everyone_at
         or new.edited_at is distinct from old.edited_at
         or new.reply_to_message_id is distinct from old.reply_to_message_id then
        raise exception 'Invalid personal message deletion update';
      end if;
      if new.deleted_for_sender_at is distinct from old.deleted_for_sender_at
         and (auth.uid() <> old.sender_id or old.deleted_for_sender_at is not null
              or new.deleted_for_sender_at is null) then
        raise exception 'Only the sender can hide this message from their inbox';
      end if;
      if new.deleted_for_receiver_at is distinct from old.deleted_for_receiver_at
         and (auth.uid() <> old.receiver_id or old.deleted_for_receiver_at is not null
              or new.deleted_for_receiver_at is null) then
        raise exception 'Only the recipient can hide this message from their inbox';
      end if;
      return new;
    end if;
    if old.receiver_id <> auth.uid() then
      raise exception 'Only the message recipient may update its status';
    end if;
    if new.id is distinct from old.id
       or new.conversation_id is distinct from old.conversation_id
       or new.sender_id is distinct from old.sender_id
       or new.receiver_id is distinct from old.receiver_id
       or new.message is distinct from old.message
       or new.created_at is distinct from old.created_at
       or new.deleted_for_sender_at is distinct from old.deleted_for_sender_at
       or new.deleted_for_receiver_at is distinct from old.deleted_for_receiver_at
       or new.deleted_for_everyone_at is distinct from old.deleted_for_everyone_at
       or new.edited_at is distinct from old.edited_at
       or new.reply_to_message_id is distinct from old.reply_to_message_id then
      raise exception 'Message content and participants are immutable';
    end if;
    if old.status = 'sent' and new.status not in ('delivered', 'read') then
      raise exception 'Invalid message status transition';
    elsif old.status = 'delivered' and new.status <> 'read' then
      raise exception 'Invalid message status transition';
    elsif old.status = 'read' and new.status <> 'read' then
      raise exception 'Read messages cannot move backwards';
    end if;
    if new.status in ('delivered', 'read') then
      new.delivered_at := coalesce(new.delivered_at, now());
    end if;
    if new.status = 'read' then
      new.read_at := coalesce(new.read_at, now());
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.edit_chat_message(
  p_message_id uuid,
  p_new_message text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_message public.messages%rowtype;
  v_user uuid := auth.uid();
  v_text text := btrim(coalesce(p_new_message, ''));
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if v_text = '' then raise exception 'Message cannot be empty'; end if;
  if length(v_text) > 10000 then raise exception 'Message is too long'; end if;

  select * into v_message
  from public.messages
  where id = p_message_id
  for update;

  if not found then raise exception 'Message was not found'; end if;
  if v_message.sender_id <> v_user then
    raise exception 'Only the sender may edit this message';
  end if;
  if v_message.deleted_for_everyone_at is not null then
    raise exception 'Deleted messages cannot be edited';
  end if;
  if v_message.created_at > now()
     or v_message.created_at < now() - interval '15 minutes' then
    raise exception 'Messages can only be edited within 15 minutes of sending';
  end if;
  if not public.is_conversation_participant(v_message.conversation_id, v_user)
     or not exists (
       select 1 from public.conversations c
       where c.id = v_message.conversation_id
         and public.can_message_property_users(
           c.property_id, v_message.sender_id, v_message.receiver_id
         )
     ) then
    raise exception 'You cannot edit this message';
  end if;

  perform set_config('jumaa.allow_message_edit', 'on', true);
  update public.messages
  set message = v_text, edited_at = now()
  where id = p_message_id;

  return jsonb_build_object('success', true, 'edited_at', now());
end;
$$;

revoke all on function public.edit_chat_message(uuid, text) from public, anon;
grant execute on function public.edit_chat_message(uuid, text) to authenticated;

-- Include reply and edit metadata in realtime payloads.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'messages'
     ) then
    alter publication supabase_realtime add table public.messages;
  end if;
end;
$$;
