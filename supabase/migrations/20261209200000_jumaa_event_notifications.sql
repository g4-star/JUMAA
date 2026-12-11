-- ============================================================
-- JUMAA EVENT NOTIFICATIONS
-- Creates recipient-owned in-app notification rows for new
-- messages and booking requests. The existing notifications
-- INSERT webhook then delivers FCM push and branded email.
-- ============================================================

create or replace function public.notify_message_recipient()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sender_name text;
  v_property_id uuid;
begin
  if new.receiver_id is null
     or new.sender_id is null
     or new.receiver_id = new.sender_id
     or nullif(btrim(new.message), '') is null then
    return new;
  end if;

  select coalesce(nullif(btrim(p.full_name), ''), 'A JUMAA member')
    into v_sender_name
  from public.profiles p
  where p.id = new.sender_id;

  select c.property_id
    into v_property_id
  from public.conversations c
  where c.id = new.conversation_id;

  insert into public.notifications (
    user_id,
    property_id,
    title,
    message,
    type,
    is_read,
    sender_type,
    sender_name
  )
  values (
    new.receiver_id,
    v_property_id,
    'New message',
    coalesce(v_sender_name, 'A JUMAA member') || ' sent you a message.',
    'chat_message',
    false,
    'member',
    coalesce(v_sender_name, 'JUMAA member')
  );

  return new;
end;
$$;

revoke all on function public.notify_message_recipient() from public;
revoke all on function public.notify_message_recipient() from anon;
revoke all on function public.notify_message_recipient() from authenticated;

drop trigger if exists notify_message_recipient_after_insert on public.messages;
create trigger notify_message_recipient_after_insert
after insert on public.messages
for each row
execute function public.notify_message_recipient();


create or replace function public.notify_property_booking_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_recipient_id uuid;
  v_property_name text;
  v_is_suspended boolean;
begin
  select
    coalesce(l.auth_user_id, p.landlord_id, p.owner_id),
    p.name,
    coalesce(p.is_suspended, false)
  into
    v_recipient_id,
    v_property_name,
    v_is_suspended
  from public.properties p
  left join public.landlords l on l.id = p.landlord_id
  where p.id = new.property_id;

  if v_recipient_id is null or v_is_suspended then
    return new;
  end if;

  insert into public.notifications (
    user_id,
    property_id,
    title,
    message,
    type,
    is_read,
    sender_type,
    sender_name
  )
  values (
    v_recipient_id,
    new.property_id,
    'New booking request',
    coalesce(nullif(btrim(new.applicant_name), ''), 'A customer')
      || ' submitted a booking request for '
      || coalesce(nullif(btrim(v_property_name), ''), 'your property')
      || '.',
    'booking_request',
    false,
    'customer',
    coalesce(nullif(btrim(new.applicant_name), ''), 'Customer')
  );

  return new;
end;
$$;

revoke all on function public.notify_property_booking_request() from public;
revoke all on function public.notify_property_booking_request() from anon;
revoke all on function public.notify_property_booking_request() from authenticated;

drop trigger if exists notify_property_booking_request_after_insert
  on public.booking_requests;
create trigger notify_property_booking_request_after_insert
after insert on public.booking_requests
for each row
execute function public.notify_property_booking_request();
