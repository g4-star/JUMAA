-- JUMAA: tenant-confirmed account removal and participant-controlled message deletion.
-- Existing tenant records and chat history are retained; the Auth email is released
-- so the same email can be used for a future registration.

create table if not exists public.tenant_account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  tenant_auth_user_id uuid not null,
  property_id uuid,
  tenant_name text not null,
  tenant_email text not null,
  request_type text not null check (request_type in ('landlord', 'tenant_self')),
  status text not null check (status in (
    'pending_tenant_confirmation', 'approved', 'rejected', 'processing', 'completed'
  )),
  requested_by uuid not null,
  reason text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '48 hours'),
  responded_at timestamptz,
  completed_at timestamptz
);

create index if not exists idx_tenant_deletion_requests_tenant
  on public.tenant_account_deletion_requests(tenant_auth_user_id, created_at desc);
create index if not exists idx_tenant_deletion_requests_property
  on public.tenant_account_deletion_requests(property_id, status);

alter table public.tenant_account_deletion_requests enable row level security;

grant select on public.tenant_account_deletion_requests to authenticated;
grant select, insert, update, delete on public.tenant_account_deletion_requests to service_role;

drop policy if exists "tenant_deletion_requests_visible_to_involved_users"
  on public.tenant_account_deletion_requests;
create policy "tenant_deletion_requests_visible_to_involved_users"
on public.tenant_account_deletion_requests
for select to authenticated
using (
  tenant_auth_user_id = auth.uid()
  or requested_by = auth.uid()
  or exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and lower(trim(p.role)) = 'jumaa_owner'
  )
  
);
revoke insert, update, delete on public.tenant_account_deletion_requests from authenticated;

create or replace function public.request_tenant_deletion(p_tenant_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_caller uuid := auth.uid();
  v_tenant public.tenants%rowtype;
  v_property public.properties%rowtype;
  v_request_id uuid;
  v_role text;
begin
  if v_caller is null then raise exception 'Authentication required'; end if;
  select lower(trim(role)) into v_role from public.profiles where id = v_caller;
  if coalesce(v_role, '') <> 'landlord' then raise exception 'Only the assigned landlord can request tenant removal'; end if;

  select * into v_tenant from public.tenants where id = p_tenant_id for update;
  if not found then raise exception 'Tenant was not found'; end if;
  if v_tenant.auth_user_id is null then
    raise exception 'This tenant has no linked authenticated account to verify';
  end if;
  if lower(trim(coalesce(v_tenant.account_status, ''))) <> 'active' then
    raise exception 'Only an active tenant can be removed';
  end if;

  select * into v_property from public.properties where id = v_tenant.property_id;
  if not found then raise exception 'Tenant property was not found'; end if;

  if not (
    coalesce(v_property.landlord_id = v_caller, false)
    or exists (
      select 1 from public.landlords l
      where l.id = v_property.landlord_id and l.auth_user_id = v_caller
    )
  ) then
    raise exception 'You are not the landlord assigned to this property';
  end if;

  if exists (
    select 1 from public.tenant_account_deletion_requests r
    where r.tenant_auth_user_id = v_tenant.auth_user_id
      and r.status in ('pending_tenant_confirmation', 'approved', 'processing')
      and r.expires_at > now()
  ) then
    raise exception 'A deletion request is already active for this tenant';
  end if;

  insert into public.tenant_account_deletion_requests(
    tenant_id, tenant_auth_user_id, property_id, tenant_name, tenant_email,
    request_type, status, requested_by
  ) values (
    v_tenant.id, v_tenant.auth_user_id, v_tenant.property_id,
    coalesce(nullif(trim(v_tenant.full_name), ''), 'Tenant'),
    lower(trim(coalesce(v_tenant.email, ''))),
    'landlord', 'pending_tenant_confirmation', v_caller
  ) returning id into v_request_id;

  return v_request_id;
end;
$$;

create or replace function public.respond_tenant_deletion(
  p_request_id uuid,
  p_approve boolean
)
returns text
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_request public.tenant_account_deletion_requests%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if p_approve is null then raise exception 'A YES or NO response is required'; end if;

  select * into v_request
  from public.tenant_account_deletion_requests
  where id = p_request_id
  for update;

  if not found then raise exception 'Deletion request was not found'; end if;
  if v_request.tenant_auth_user_id <> auth.uid() then
    raise exception 'Only the tenant can respond to this request';
  end if;
  if v_request.status <> 'pending_tenant_confirmation' then
    raise exception 'This request is no longer awaiting confirmation';
  end if;
  if v_request.expires_at <= now() then
    update public.tenant_account_deletion_requests
      set status = 'rejected', responded_at = now()
      where id = p_request_id;
    return 'expired';
  end if;

  update public.tenant_account_deletion_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      responded_at = now()
  where id = p_request_id;

  return case when p_approve then 'approved' else 'rejected' end;
end;
$$;

create or replace function public.request_own_tenant_account_deletion(p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_tenant public.tenants%rowtype;
  v_request_id uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not exists (
    select 1 from public.profiles
    where id = v_user and lower(trim(role)) = 'tenant'
  ) then raise exception 'Only a tenant account can request tenant account deletion'; end if;

  select * into v_tenant
  from public.tenants
  where auth_user_id = v_user
    and lower(trim(coalesce(account_status, ''))) = 'active'
  limit 1
  for update;

  if not found then raise exception 'No active tenant account is linked to this login'; end if;
  if exists (
    select 1 from public.tenant_account_deletion_requests r
    where r.tenant_auth_user_id = v_user
      and r.status in ('pending_tenant_confirmation', 'approved', 'processing')
      and r.expires_at > now()
  ) then raise exception 'A deletion request is already active'; end if;

  insert into public.tenant_account_deletion_requests(
    tenant_id, tenant_auth_user_id, property_id, tenant_name, tenant_email,
    request_type, status, requested_by, reason, responded_at
  ) values (
    v_tenant.id, v_user, v_tenant.property_id,
    coalesce(nullif(trim(v_tenant.full_name), ''), 'Tenant'),
    lower(trim(coalesce(v_tenant.email, ''))),
    'tenant_self', 'approved', v_user, nullif(trim(coalesce(p_reason, '')), ''), now()
  ) returning id into v_request_id;

  return v_request_id;
end;
$$;

-- Message visibility is recipient/sender scoped and respects per-user hiding.
alter table public.messages
  add column if not exists deleted_for_sender_at timestamptz,
  add column if not exists deleted_for_receiver_at timestamptz,
  add column if not exists deleted_for_everyone_at timestamptz;

do $$
declare p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'messages' and cmd = 'SELECT'
  loop
    execute format('drop policy if exists %I on public.messages', p.policyname);
  end loop;
end;
$$;

create policy "jumaa_direct_participant_message_visibility"
on public.messages for select to authenticated
using (
  (
    sender_id = auth.uid() and deleted_for_sender_at is null
    or receiver_id = auth.uid() and deleted_for_receiver_at is null
  )
  and public.is_conversation_participant(conversation_id, auth.uid())
  and public.is_conversation_participant(conversation_id, sender_id)
  and public.is_conversation_participant(conversation_id, receiver_id)
  and exists (
    select 1 from public.conversations c
    where c.id = messages.conversation_id
      and public.can_message_property_users(c.property_id, messages.sender_id, messages.receiver_id)
  )
);

-- Clients cannot forge receipt/deletion metadata or backdate messages to
-- extend the delete-for-everyone window.
create or replace function public.guard_message_insert()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is not null then
    if new.sender_id <> auth.uid()
       or new.status <> 'sent'
       or new.delivered_at is not null
       or new.read_at is not null
       or new.deleted_for_sender_at is not null
       or new.deleted_for_receiver_at is not null
       or new.deleted_for_everyone_at is not null then
      raise exception 'Message sender and initial receipt state are controlled by the server';
    end if;
    new.created_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists guard_message_insert on public.messages;
create trigger guard_message_insert
before insert on public.messages
for each row execute function public.guard_message_insert();

create or replace function public.guard_message_status_update()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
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
       or old.deleted_for_everyone_at is not null
       or new.deleted_for_everyone_at is null
       or new.message <> 'This message was deleted' then
      raise exception 'Invalid message deletion update';
    end if;
    return new;
  end if;

  if auth.uid() is not null then
    -- The sender or receiver may hide the message from their own inbox only.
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
         or new.deleted_for_everyone_at is distinct from old.deleted_for_everyone_at then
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
       or new.deleted_for_everyone_at is distinct from old.deleted_for_everyone_at then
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

create or replace function public.delete_chat_message(
  p_message_id uuid,
  p_scope text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_message public.messages%rowtype;
  v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_scope is null or p_scope not in ('for_me', 'for_everyone') then
    raise exception 'Invalid deletion scope';
  end if;

  select * into v_message
  from public.messages
  where id = p_message_id
  for update;
  if not found then raise exception 'Message was not found'; end if;
  if v_user not in (v_message.sender_id, v_message.receiver_id) then
    raise exception 'You cannot delete a message from this conversation';
  end if;
  if not public.is_conversation_participant(v_message.conversation_id, v_user) then
    raise exception 'You are not a participant in this conversation';
  end if;
  if not exists (
    select 1
    from public.conversations c
    where c.id = v_message.conversation_id
      and public.can_message_property_users(
        c.property_id, v_message.sender_id, v_message.receiver_id
      )
  ) then
    raise exception 'This message is not in an authorized property conversation';
  end if;

  if p_scope = 'for_me' then
    if v_user = v_message.sender_id then
      update public.messages set deleted_for_sender_at = coalesce(deleted_for_sender_at, now())
      where id = p_message_id;
    else
      update public.messages set deleted_for_receiver_at = coalesce(deleted_for_receiver_at, now())
      where id = p_message_id;
    end if;
    return jsonb_build_object('success', true, 'scope', 'for_me');
  end if;

  if v_user <> v_message.sender_id then
    raise exception 'Only the sender can delete a message for everyone';
  end if;
  if v_message.deleted_for_everyone_at is not null then
    return jsonb_build_object('success', true, 'scope', 'for_everyone');
  end if;
  if v_message.created_at > now()
     or v_message.created_at < now() - interval '15 minutes' then
    raise exception 'You can delete a message for everyone only within 15 minutes of sending';
  end if;

  perform set_config('jumaa.allow_message_delete', 'on', true);
  update public.messages
  set message = 'This message was deleted',
      deleted_for_everyone_at = now()
  where id = p_message_id;

  return jsonb_build_object('success', true, 'scope', 'for_everyone');
end;
$$;

revoke all on function public.request_tenant_deletion(uuid) from public;
revoke all on function public.respond_tenant_deletion(uuid, boolean) from public;
revoke all on function public.request_own_tenant_account_deletion(text) from public;
revoke all on function public.delete_chat_message(uuid, text) from public;
grant execute on function public.request_tenant_deletion(uuid) to authenticated;
grant execute on function public.respond_tenant_deletion(uuid, boolean) to authenticated;
grant execute on function public.request_own_tenant_account_deletion(text) to authenticated;
grant execute on function public.delete_chat_message(uuid, text) to authenticated;

-- Enable the tenant confirmation prompt to arrive while the tenant is using JUMAA.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'tenant_account_deletion_requests'
     ) then
    alter publication supabase_realtime
      add table public.tenant_account_deletion_requests;
  end if;
end;
$$;
