-- ============================================================
-- JUMAA RENT EVENT NOTIFICATIONS
-- Notify tenants and property managers when rent ledger state
-- changes. Each notification is inserted into the shared
-- notifications table, whose INSERT webhook sends FCM and email.
-- ============================================================

create or replace function public.notify_rent_payment_status_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_user_id uuid;
  v_tenant_name text;
  v_property_name text;
  v_manager_user_id uuid;
  v_title text;
  v_message text;
begin
  if old.status is not distinct from new.status then
    return new;
  end if;

  select t.auth_user_id, t.full_name, p.name,
         coalesce(l.auth_user_id, p.landlord_id, p.owner_id)
    into v_tenant_user_id, v_tenant_name, v_property_name,
         v_manager_user_id
  from public.tenants t
  join public.properties p on p.id = new.property_id
  left join public.landlords l on l.id = p.landlord_id
  where t.id = new.tenant_id;

  if new.status = 'submitted' then
    v_title := 'Rent payment submitted';
    v_message := coalesce(nullif(btrim(v_tenant_name), ''), 'A tenant')
      || ' submitted a rent payment for '
      || coalesce(nullif(btrim(v_property_name), ''), 'your property')
      || '. Please review it in JUMAA.';
    if v_manager_user_id is not null then
      insert into public.notifications (
        user_id, property_id, title, message, type, is_read,
        sender_type, sender_name
      ) values (
        v_manager_user_id, new.property_id, v_title, v_message,
        'rent_payment_submitted', false, 'tenant',
        coalesce(nullif(btrim(v_tenant_name), ''), 'Tenant')
      );
    end if;
  elsif new.status in ('verified', 'rejected', 'reversed') then
    v_title := case new.status
      when 'verified' then 'Rent payment verified'
      when 'rejected' then 'Rent payment needs attention'
      else 'Rent payment reversed'
    end;
    v_message := case new.status
      when 'verified' then 'Your rent payment of KSh '
        || to_char(new.amount, 'FM999,999,990.00')
        || ' has been verified.'
      when 'rejected' then 'Your rent payment was not accepted. '
        || coalesce(nullif(btrim(new.rejection_reason), ''), 'Please contact your property manager.')
      else 'A rent payment of KSh '
        || to_char(new.amount, 'FM999,999,990.00')
        || ' has been reversed. Please contact your property manager.'
    end;
    if v_tenant_user_id is not null then
      insert into public.notifications (
        user_id, property_id, title, message, type, is_read,
        sender_type, sender_name
      ) values (
        v_tenant_user_id, new.property_id, v_title, v_message,
        'rent_payment_' || new.status, false, 'property_manager',
        'JUMAA'
      );
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.notify_rent_payment_status_change() from public;
revoke all on function public.notify_rent_payment_status_change() from anon;
revoke all on function public.notify_rent_payment_status_change() from authenticated;

drop trigger if exists notify_rent_payment_status_change_after_update
  on public.rent_payment_records;
create trigger notify_rent_payment_status_change_after_update
after update of status on public.rent_payment_records
for each row
execute function public.notify_rent_payment_status_change();


create or replace function public.notify_tenant_new_rent_charge()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant_user_id uuid;
  v_property_name text;
begin
  select t.auth_user_id, p.name
    into v_tenant_user_id, v_property_name
  from public.tenants t
  join public.properties p on p.id = new.property_id
  where t.id = new.tenant_id;

  if v_tenant_user_id is null then
    return new;
  end if;

  insert into public.notifications (
    user_id, property_id, title, message, type, is_read,
    sender_type, sender_name
  ) values (
    v_tenant_user_id,
    new.property_id,
    'New rent charge',
    'A rent charge of KSh '
      || to_char(new.amount_due, 'FM999,999,990.00')
      || ' has been added for '
      || coalesce(nullif(btrim(v_property_name), ''), 'your property')
      || '. Due date: '
      || to_char(new.due_date, 'DD Mon YYYY')
      || '.',
    'rent_charge_created',
    false,
    'property_manager',
    'JUMAA'
  );

  return new;
end;
$$;

revoke all on function public.notify_tenant_new_rent_charge() from public;
revoke all on function public.notify_tenant_new_rent_charge() from anon;
revoke all on function public.notify_tenant_new_rent_charge() from authenticated;

drop trigger if exists notify_tenant_new_rent_charge_after_insert
  on public.rent_charge_records;
create trigger notify_tenant_new_rent_charge_after_insert
after insert on public.rent_charge_records
for each row
execute function public.notify_tenant_new_rent_charge();
