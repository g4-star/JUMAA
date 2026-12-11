-- ============================================================
-- PROPERTY ANNOUNCEMENT FAN-OUT AND VISIBILITY
-- A general announcement is visible and delivered to all active
-- members of its property. Private event notifications remain
-- visible only to their intended recipient.
-- ============================================================

create or replace function public.fanout_property_announcement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Only user-authored general announcements are broadcast.
  -- The trigger-depth guard prevents fan-out copies from
  -- recursively generating more copies.
  if new.type <> 'general'
     or new.property_id is null
     or pg_trigger_depth() > 1
     or not exists (
       select 1
       from public.properties p
       left join public.landlords l on l.id = p.landlord_id
       where p.id = new.property_id
         and new.user_id in (p.owner_id, p.landlord_id, l.auth_user_id)
     ) then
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
  select
    recipients.user_id,
    new.property_id,
    new.title,
    new.message,
    new.type,
    false,
    new.sender_type,
    new.sender_name
  from (
    select t.auth_user_id as user_id
    from public.tenants t
    where t.property_id = new.property_id
      and t.auth_user_id is not null
      and t.auth_user_id <> new.user_id
      and lower(trim(coalesce(t.account_status, ''))) = 'active'

    union

    select coalesce(l.auth_user_id, p.landlord_id) as user_id
    from public.properties p
    left join public.landlords l on l.id = p.landlord_id
    where p.id = new.property_id
      and coalesce(l.auth_user_id, p.landlord_id) is not null
      and coalesce(l.auth_user_id, p.landlord_id) <> new.user_id

    union

    select p.owner_id as user_id
    from public.properties p
    where p.id = new.property_id
      and p.owner_id is not null
      and p.owner_id <> new.user_id
  ) recipients
  where recipients.user_id is not null;

  return new;
end;
$$;

revoke all on function public.fanout_property_announcement() from public;
revoke all on function public.fanout_property_announcement() from anon;
revoke all on function public.fanout_property_announcement() from authenticated;

drop trigger if exists fanout_property_announcement_after_insert
  on public.notifications;
create trigger fanout_property_announcement_after_insert
after insert on public.notifications
for each row
execute function public.fanout_property_announcement();


drop policy if exists "Property members can read general announcements"
  on public.notifications;

create policy "Property members can read general announcements"
on public.notifications
for select
to authenticated
using (
  type = 'general'
  and property_id is not null
  and (
    exists (
      select 1
      from public.tenants t
      where t.auth_user_id = (select auth.uid())
        and t.property_id = notifications.property_id
        and lower(trim(coalesce(t.account_status, ''))) = 'active'
    )
    or exists (
      select 1
      from public.properties p
      where p.id = notifications.property_id
        and (
          p.owner_id = (select auth.uid())
          or p.landlord_id = (select auth.uid())
        )
    )
    or exists (
      select 1
      from public.properties p
      join public.landlords l on l.id = p.landlord_id
      where p.id = notifications.property_id
        and l.auth_user_id = (select auth.uid())
    )
  )
);
