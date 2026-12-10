-- JUMAA owner-account subscription billing.
-- One subscription per property owner, priced from all rentable units across
-- every property owned by that account. Legacy property subscriptions and
-- payment rows are retained for historical audit; their unverified credit is
-- quarantined for administrator review rather than silently applied.

begin;

create table if not exists public.owner_subscriptions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null unique references public.profiles(id) on delete restrict,
  current_monthly_rent numeric(14,2) not null default 0 check (current_monthly_rent >= 0),
  current_monthly_fee numeric(12,2) not null default 0 check (current_monthly_fee >= 0),
  upcoming_monthly_rent numeric(14,2) not null default 0 check (upcoming_monthly_rent >= 0),
  upcoming_monthly_fee numeric(12,2) not null default 0 check (upcoming_monthly_fee >= 0),
  next_payment_at timestamptz,
  paid_through_at timestamptz,
  trial_started_at timestamptz,
  trial_ends_at timestamptz,
  status text not null default 'trial'
    check (status in ('trial','active','past_due','suspended','cancelled')),
  credit_balance numeric(12,2) not null default 0 check (credit_balance >= 0),
  outstanding_balance numeric(12,2) not null default 0 check (outstanding_balance >= 0),
  legacy_credit_amount numeric(12,2) not null default 0 check (legacy_credit_amount >= 0),
  legacy_credit_reviewed_amount numeric(12,2) not null default 0 check (legacy_credit_reviewed_amount >= 0),
  temporary_access_until timestamptz,
  last_change_notification_at timestamptz,
  last_change_notification_id uuid,
  billing_timezone text not null default 'Africa/Nairobi',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists owner_subscriptions_status_due_idx
  on public.owner_subscriptions(status, next_payment_at)
  where status in ('trial','active','past_due','suspended');

create table if not exists public.owner_subscription_payments (
  id uuid primary key default gen_random_uuid(),
  owner_subscription_id uuid not null references public.owner_subscriptions(id) on delete restrict,
  owner_id uuid not null references public.profiles(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  amount_applied numeric(12,2) not null default 0 check (amount_applied >= 0),
  credit_generated numeric(12,2) not null default 0 check (credit_generated >= 0),
  provider text not null default 'paystack',
  reference text not null unique,
  status text not null default 'pending'
    check (status in ('pending','processing','success','failed','reversed')),
  authorization_url text,
  access_code text,
  receipt_number text unique,
  paid_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists owner_subscription_payments_owner_created_idx
  on public.owner_subscription_payments(owner_id, created_at desc);

create table if not exists public.owner_subscription_ledger (
  id uuid primary key default gen_random_uuid(),
  owner_subscription_id uuid not null references public.owner_subscriptions(id) on delete restrict,
  owner_id uuid not null references public.profiles(id) on delete restrict,
  payment_id uuid references public.owner_subscription_payments(id) on delete restrict,
  entry_type text not null check (entry_type in (
    'monthly_charge','payment_received','credit_created','credit_applied',
    'payment_reversed','suspension','temporary_access','admin_adjustment'
  )),
  amount numeric(12,2) not null,
  balance_after numeric(12,2) not null default 0,
  period_start date,
  period_end date,
  rental_value_snapshot numeric(12,2),
  description text not null,
  created_at timestamptz not null default now()
);

create index if not exists owner_subscription_ledger_owner_created_idx
  on public.owner_subscription_ledger(owner_id, created_at desc);

create table if not exists public.owner_subscription_access_extensions (
  id uuid primary key default gen_random_uuid(),
  owner_subscription_id uuid not null references public.owner_subscriptions(id) on delete restrict,
  owner_id uuid not null references public.profiles(id) on delete restrict,
  request_id uuid not null unique references public.owner_requests(id) on delete restrict,
  starts_at timestamptz not null default now(),
  expires_at timestamptz not null,
  reason text not null check (length(trim(reason)) >= 5),
  approved_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (expires_at > starts_at)
);

create index if not exists owner_subscription_extensions_owner_expiry_idx
  on public.owner_subscription_access_extensions(owner_id, expires_at desc);

create unique index if not exists owner_requests_one_pending_subscription_extension
  on public.owner_requests(owner_id)
  where request_type = 'subscription_extension' and status = 'pending';

create table if not exists public.owner_subscription_reminder_events (
  id uuid primary key default gen_random_uuid(),
  owner_subscription_id uuid not null references public.owner_subscriptions(id) on delete restrict,
  owner_id uuid not null references public.profiles(id) on delete restrict,
  due_at timestamptz not null,
  reminder_key text not null check (reminder_key in (
    '7d','3d','1d','due','overdue_12h','suspended','extension_24h','extension_expired'
  )),
  status text not null default 'pending'
    check (status in ('pending','processing','sent','failed','cancelled')),
  in_app_sent_at timestamptz,
  push_sent_at timestamptz,
  email_sent_at timestamptz,
  locked_at timestamptz,
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique(owner_subscription_id, due_at, reminder_key)
);

create index if not exists owner_subscription_reminders_pending_idx
  on public.owner_subscription_reminder_events(status, created_at)
  where status in ('pending','failed');

alter table public.owner_subscriptions enable row level security;
alter table public.owner_subscription_payments enable row level security;
alter table public.owner_subscription_ledger enable row level security;
alter table public.owner_subscription_access_extensions enable row level security;
alter table public.owner_subscription_reminder_events enable row level security;

drop policy if exists "Owners and JUMAA admins can view owner subscriptions" on public.owner_subscriptions;
create policy "Owners and JUMAA admins can view owner subscriptions"
on public.owner_subscriptions for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and lower(p.role) = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view owner subscription payments" on public.owner_subscription_payments;
create policy "Owners and JUMAA admins can view owner subscription payments"
on public.owner_subscription_payments for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and lower(p.role) = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view owner subscription ledger" on public.owner_subscription_ledger;
create policy "Owners and JUMAA admins can view owner subscription ledger"
on public.owner_subscription_ledger for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and lower(p.role) = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view access extensions" on public.owner_subscription_access_extensions;
create policy "Owners and JUMAA admins can view access extensions"
on public.owner_subscription_access_extensions for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and lower(p.role) = 'jumaa_owner')
);

drop policy if exists "JUMAA admins can view subscription reminder events" on public.owner_subscription_reminder_events;
create policy "JUMAA admins can view subscription reminder events"
on public.owner_subscription_reminder_events for select to authenticated
using (exists (select 1 from public.profiles p where p.id = (select auth.uid()) and lower(p.role) = 'jumaa_owner'));

revoke insert, update, delete on public.owner_subscriptions,
  public.owner_subscription_payments, public.owner_subscription_ledger,
  public.owner_subscription_access_extensions,
  public.owner_subscription_reminder_events from anon, authenticated;
grant select on public.owner_subscriptions, public.owner_subscription_payments,
  public.owner_subscription_ledger, public.owner_subscription_access_extensions,
  public.owner_subscription_reminder_events to authenticated;

create or replace function public.get_jumaa_owner_subscription_fee(p_monthly_rent numeric)
returns numeric
language sql
immutable
strict
set search_path = ''
as $$
  select case
    when p_monthly_rent <= 0 then 0::numeric
    else ceil(p_monthly_rent / 20000.0) * 200
  end;
$$;

create or replace function public.calculate_jumaa_owner_monthly_rent(p_owner_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(greatest(coalesce(nullif(u.monthly_rent, 0), nullif(u.rent, 0), 0), 0)), 0)::numeric(14,2)
  from public.properties p
  join public.units u on u.property_id = p.id
  where p.owner_id = p_owner_id;
$$;

revoke all on function public.calculate_jumaa_owner_monthly_rent(uuid) from public, anon, authenticated;
grant execute on function public.calculate_jumaa_owner_monthly_rent(uuid) to service_role;

create or replace function public.refresh_jumaa_owner_subscription(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rent numeric(14,2);
  v_fee numeric(12,2);
  v_existing public.owner_subscriptions%rowtype;
  v_legacy_count integer;
  v_legacy_fee numeric(12,2);
  v_legacy_credit numeric(12,2);
  v_legacy_due timestamptz;
  v_legacy_active boolean;
  v_legacy_trial boolean;
  v_notification_id uuid;
  v_message text;
begin
  if p_owner_id is null or not exists (
    select 1 from public.profiles p
    where p.id = p_owner_id and lower(p.role) in ('owner','jumaa_owner')
  ) then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_owner_id::text, 0));
  v_rent := public.calculate_jumaa_owner_monthly_rent(p_owner_id);
  v_fee := public.get_jumaa_owner_subscription_fee(v_rent);

  select * into v_existing
  from public.owner_subscriptions s
  where s.owner_id = p_owner_id
  for update;

  if not found then
    select
      count(*)::integer,
      coalesce(sum(s.monthly_amount), 0)::numeric(12,2),
      coalesce(sum(s.credit_amount), 0)::numeric(12,2),
      max(coalesce(s.subscription_ends_at, s.trial_ends_at, s.created_at + interval '30 days')),
      coalesce(bool_or(s.status = 'active'), false),
      coalesce(bool_or(s.status = 'trial'), false)
    into v_legacy_count, v_legacy_fee, v_legacy_credit, v_legacy_due, v_legacy_active, v_legacy_trial
    from public.subscriptions s
    where s.owner_id = p_owner_id;

    if v_legacy_count > 0 then
      v_legacy_due := greatest(coalesce(v_legacy_due, now() + interval '30 days'), now() + interval '30 days');
      insert into public.owner_subscriptions (
        owner_id, current_monthly_rent, current_monthly_fee,
        upcoming_monthly_rent, upcoming_monthly_fee,
        next_payment_at, paid_through_at, trial_started_at, trial_ends_at,
        status, legacy_credit_amount, created_at, updated_at
      ) values (
        p_owner_id, v_rent, v_legacy_fee, v_rent, v_fee,
        v_legacy_due, v_legacy_due,
        case when v_legacy_trial then now() else null end,
        case when v_legacy_trial then v_legacy_due else null end,
        case when v_legacy_active then 'active' when v_legacy_trial then 'trial' else 'active' end,
        v_legacy_credit, now(), now()
      );
    else
      insert into public.owner_subscriptions (
        owner_id, current_monthly_rent, current_monthly_fee,
        upcoming_monthly_rent, upcoming_monthly_fee,
        next_payment_at, trial_started_at, trial_ends_at, status,
        created_at, updated_at
      ) values (
        p_owner_id, v_rent, v_fee, v_rent, v_fee,
        now() + interval '30 days', now(), now() + interval '30 days',
        'trial', now(), now()
      );
    end if;
    return;
  end if;

  if v_existing.upcoming_monthly_rent is distinct from v_rent
     or v_existing.upcoming_monthly_fee is distinct from v_fee then
    update public.owner_subscriptions
    set upcoming_monthly_rent = v_rent,
        upcoming_monthly_fee = v_fee,
        updated_at = now()
    where id = v_existing.id;

    if current_setting('jumaa.suppress_subscription_change_notifications', true) = 'on' then
      return;
    end if;

    v_message := 'Your registered properties now have a combined monthly rental value of KES '
      || to_char(v_rent, 'FM999,999,990.00')
      || '. Your upcoming JUMAA monthly subscription is KES '
      || to_char(v_fee, 'FM999,999,990.00')
      || '. The change takes effect at your next renewal on '
      || coalesce(to_char(v_existing.next_payment_at at time zone 'Africa/Nairobi', 'DD Mon YYYY'), 'your next billing date')
      || '. Your current paid period is unchanged.';

    if v_existing.last_change_notification_at is null
       or v_existing.last_change_notification_at < now() - interval '10 minutes'
       or v_existing.last_change_notification_id is null then
      insert into public.notifications (
        user_id, title, message, type, is_read, sender_type, sender_name
      ) values (
        p_owner_id, 'Your upcoming JUMAA subscription has changed', v_message,
        'subscription_upcoming_change', false, 'jumaa', 'JUMAA'
      ) returning id into v_notification_id;

      update public.owner_subscriptions
      set last_change_notification_at = now(),
          last_change_notification_id = v_notification_id
      where id = v_existing.id;
    else
      update public.notifications
      set message = v_message
      where id = v_existing.last_change_notification_id
        and user_id = p_owner_id;
    end if;
  end if;
end;
$$;

revoke all on function public.refresh_jumaa_owner_subscription(uuid) from public, anon, authenticated;

create or replace function public.jumaa_owner_subscription_property_trigger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.refresh_jumaa_owner_subscription(old.owner_id);
    return old;
  end if;
  if tg_op = 'UPDATE' and old.owner_id is distinct from new.owner_id then
    perform public.refresh_jumaa_owner_subscription(old.owner_id);
  end if;
  perform public.refresh_jumaa_owner_subscription(new.owner_id);
  return new;
end;
$$;

create or replace function public.jumaa_owner_subscription_unit_trigger()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old_owner uuid;
  v_new_owner uuid;
begin
  if tg_op <> 'INSERT' then
    select p.owner_id into v_old_owner from public.properties p where p.id = old.property_id;
    perform public.refresh_jumaa_owner_subscription(v_old_owner);
  end if;
  if tg_op <> 'DELETE' then
    select p.owner_id into v_new_owner from public.properties p where p.id = new.property_id;
    if v_new_owner is distinct from v_old_owner then
      perform public.refresh_jumaa_owner_subscription(v_new_owner);
    elsif tg_op = 'INSERT' then
      perform public.refresh_jumaa_owner_subscription(v_new_owner);
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function public.jumaa_owner_subscription_property_trigger() from public, anon, authenticated;
revoke all on function public.jumaa_owner_subscription_unit_trigger() from public, anon, authenticated;

drop trigger if exists jumaa_owner_subscription_property_changed on public.properties;
create trigger jumaa_owner_subscription_property_changed
after insert or update of owner_id or delete on public.properties
for each row execute function public.jumaa_owner_subscription_property_trigger();

drop trigger if exists jumaa_owner_subscription_unit_changed on public.units;
create trigger jumaa_owner_subscription_unit_changed
after insert or update of property_id, monthly_rent, rent or delete on public.units
for each row execute function public.jumaa_owner_subscription_unit_trigger();

do $$
declare
  r record;
begin
  for r in
    select p.id
    from public.profiles p
    where lower(p.role) in ('owner','jumaa_owner')
      and exists (select 1 from public.properties pr where pr.owner_id = p.id)
  loop
    perform public.refresh_jumaa_owner_subscription(r.id);
  end loop;
end;
$$;

create or replace function public.notify_jumaa_owner_subscription_assistance_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_name text;
  v_admin record;
begin
  if new.request_type <> 'subscription_extension' then
    return new;
  end if;

  select coalesce(p.full_name, p.email, 'Property owner')
  into v_owner_name
  from public.profiles p
  where p.id = new.owner_id;

  for v_admin in
    select p.id from public.profiles p where lower(p.role) = 'jumaa_owner'
  loop
    insert into public.notifications (
      user_id, title, message, type, is_read, sender_type, sender_name
    ) values (
      v_admin.id,
      'New subscription assistance request',
      v_owner_name || ' has requested temporary JUMAA account access. Open Owner Subscriptions to review the request.',
      'subscription_assistance_request',
      false,
      'owner',
      v_owner_name
    );
  end loop;

  return new;
end;
$$;

revoke all on function public.notify_jumaa_owner_subscription_assistance_request() from public, anon, authenticated;
drop trigger if exists jumaa_owner_subscription_assistance_request on public.owner_requests;
create trigger jumaa_owner_subscription_assistance_request
after insert on public.owner_requests
for each row
when (new.request_type = 'subscription_extension')
execute function public.notify_jumaa_owner_subscription_assistance_request();

create or replace function public.require_positive_jumaa_unit_rent()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if coalesce(nullif(new.monthly_rent, 0), nullif(new.rent, 0), 0) <= 0 then
    raise exception 'Enter a monthly rent greater than zero for every rentable unit.';
  end if;
  return new;
end;
$$;

drop trigger if exists require_positive_jumaa_unit_rent on public.units;
create trigger require_positive_jumaa_unit_rent
before insert or update of monthly_rent, rent on public.units
for each row execute function public.require_positive_jumaa_unit_rent();

create or replace function public.create_owner_property_with_units(
  p_property jsonb,
  p_unit_rents numeric[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_property public.properties%rowtype;
  v_previous public.owner_subscriptions%rowtype;
  v_has_previous boolean := false;
  v_unit_count integer;
  v_index integer;
  v_rent numeric(14,2);
  v_next public.owner_subscriptions%rowtype;
  v_notification_id uuid;
  v_message text;
begin
  if v_owner is null or not exists (
    select 1 from public.profiles p where p.id = v_owner and lower(p.role) = 'owner'
  ) then
    raise exception 'Only a signed-in property owner can register a property.';
  end if;

  v_unit_count := coalesce(array_length(p_unit_rents, 1), 0);
  if v_unit_count < 1 or v_unit_count > 500 then
    raise exception 'A property must have between 1 and 500 units.';
  end if;

  foreach v_rent in array p_unit_rents loop
    if v_rent is null or v_rent <= 0 then
      raise exception 'Every unit must have a monthly rent greater than zero.';
    end if;
  end loop;

  select * into v_previous
  from public.owner_subscriptions s
  where s.owner_id = v_owner
  for update;
  v_has_previous := found;

  perform set_config('jumaa.suppress_subscription_change_notifications', 'on', true);

  insert into public.properties (
    owner_id, name, county, subcounty, location, address,
    latitude, longitude, description, payment_method,
    mpesa_till_number, mpesa_paybill_number, mpesa_account_number,
    payments_enabled
  ) values (
    v_owner,
    trim(coalesce(p_property->>'name', '')),
    nullif(p_property->>'county', ''),
    nullif(p_property->>'subcounty', ''),
    nullif(p_property->>'location', ''),
    nullif(p_property->>'address', ''),
    nullif(p_property->>'latitude', '')::double precision,
    nullif(p_property->>'longitude', '')::double precision,
    coalesce(p_property->>'description', ''),
    coalesce(p_property->>'payment_method', 'till'),
    coalesce(p_property->>'mpesa_till_number', ''),
    coalesce(p_property->>'mpesa_paybill_number', ''),
    coalesce(p_property->>'mpesa_account_number', ''),
    coalesce((p_property->>'payments_enabled')::boolean, false)
  ) returning * into v_property;

  for v_index in 1..v_unit_count loop
    insert into public.units (
      property_id, unit_number, unit_type, description, monthly_rent, rent, status
    ) values (
      v_property.id, v_index::text, 'Apartment', '', p_unit_rents[v_index], p_unit_rents[v_index], 'vacant'
    );
  end loop;

  perform set_config('jumaa.suppress_subscription_change_notifications', 'off', true);
  perform public.refresh_jumaa_owner_subscription(v_owner);

  select * into v_next
  from public.owner_subscriptions s
  where s.owner_id = v_owner;

  if v_has_previous and (
    v_previous.upcoming_monthly_rent is distinct from v_next.upcoming_monthly_rent
    or v_previous.upcoming_monthly_fee is distinct from v_next.upcoming_monthly_fee
  ) then
    v_message := 'Your new property has been added to your JUMAA owner account. Your combined monthly rental value is now KES '
      || to_char(v_next.upcoming_monthly_rent, 'FM999,999,990.00')
      || ' and your upcoming monthly subscription is KES '
      || to_char(v_next.upcoming_monthly_fee, 'FM999,999,990.00')
      || '. The new amount takes effect at your next renewal. Your current paid period is unchanged.';

    insert into public.notifications (
      user_id, title, message, type, is_read, sender_type, sender_name
    ) values (
      v_owner, 'New property added to your JUMAA subscription', v_message,
      'subscription_upcoming_change', false, 'jumaa', 'JUMAA'
    ) returning id into v_notification_id;

    update public.owner_subscriptions
    set last_change_notification_at = now(),
        last_change_notification_id = v_notification_id,
        updated_at = now()
    where id = v_next.id;
  end if;

  return to_jsonb(v_property);
end;
$$;

revoke all on function public.require_positive_jumaa_unit_rent() from public, anon, authenticated;
revoke all on function public.create_owner_property_with_units(jsonb, numeric[]) from public, anon;
grant execute on function public.create_owner_property_with_units(jsonb, numeric[]) to authenticated;

create or replace function public.get_jumaa_account_access_state()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_restricted boolean := false;
  v_access_until timestamptz;
  v_owner_id uuid;
  v_total integer := 0;
  v_suspended integer := 0;
begin
  if v_user is null then
    raise exception 'Authentication is required.';
  end if;

  select lower(p.role) into v_role
  from public.profiles p where p.id = v_user;

  if v_role = 'owner' then
    select (s.status = 'suspended' and (s.temporary_access_until is null or s.temporary_access_until <= now())),
           s.temporary_access_until
    into v_restricted, v_access_until
    from public.owner_subscriptions s where s.owner_id = v_user;
  elsif v_role = 'tenant' then
    select count(*)::integer,
           count(*) filter (where s.status = 'suspended'
             and (s.temporary_access_until is null or s.temporary_access_until <= now()))::integer,
           max(s.temporary_access_until)
    into v_total, v_suspended, v_access_until
    from public.tenants t
    join public.properties p on p.id = t.property_id
    left join public.owner_subscriptions s on s.owner_id = p.owner_id
    where t.auth_user_id = v_user and t.account_status = 'active';
    v_restricted := v_total > 0 and v_suspended > 0;
  elsif v_role = 'landlord' then
    select count(*)::integer,
           count(*) filter (where s.status = 'suspended'
             and (s.temporary_access_until is null or s.temporary_access_until <= now()))::integer,
           max(s.temporary_access_until)
    into v_total, v_suspended, v_access_until
    from public.properties p
    join public.landlords l on l.id = p.landlord_id
    left join public.owner_subscriptions s on s.owner_id = p.owner_id
    where l.auth_user_id = v_user or l.id = v_user;
    v_restricted := v_total > 0 and v_suspended > 0;
  end if;

  return jsonb_build_object(
    'role', coalesce(v_role, ''),
    'is_restricted', coalesce(v_restricted, false),
    'access_until', v_access_until
  );
end;
$$;

revoke all on function public.get_jumaa_account_access_state() from public, anon;
grant execute on function public.get_jumaa_account_access_state() to authenticated;

create or replace function public.jumaa_add_months(p_date date, p_months integer)
returns date
language sql
immutable
strict
set search_path = ''
as $$
  select (
    date_trunc('month', p_date)::date
    + make_interval(months => p_months)
    + (least(
        extract(day from p_date)::integer,
        extract(day from (
          date_trunc('month', p_date)::date
          + make_interval(months => p_months + 1)
          - interval '1 day'
        ))::integer
      ) - 1) * interval '1 day'
  )::date;
$$;

create or replace function public.process_jumaa_owner_subscription_renewals()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_fee numeric(12,2);
  v_credit numeric(12,2);
  v_due numeric(12,2);
  v_next timestamptz;
  v_processed integer := 0;
  v_suspended integer := 0;
begin
  for r in
    select * from public.owner_subscriptions
    where status in ('trial','active','past_due','suspended')
      and next_payment_at is not null
      and next_payment_at <= now()
    order by next_payment_at
    for update skip locked
  loop
    if r.status in ('trial','active') then
      v_fee := greatest(r.upcoming_monthly_fee, 0);
      v_credit := greatest(r.credit_balance, 0);
      v_due := greatest(v_fee - v_credit, 0);

      update public.owner_subscriptions
      set current_monthly_rent = upcoming_monthly_rent,
          current_monthly_fee = v_fee,
          credit_balance = greatest(v_credit - v_fee, 0),
          outstanding_balance = v_due,
          status = case when v_due = 0 then 'active' else 'past_due' end,
          temporary_access_until = case when v_due = 0 then null else temporary_access_until end,
          paid_through_at = case when v_due = 0 then next_payment_at else paid_through_at end,
          next_payment_at = case when v_due = 0
            then (public.jumaa_add_months(next_payment_at::date, 1)::timestamp at time zone 'Africa/Nairobi')
            else next_payment_at end,
          trial_ends_at = null,
          updated_at = now()
      where id = r.id;

      if v_credit > 0 and v_fee > 0 then
        insert into public.owner_subscription_ledger (
          owner_subscription_id, owner_id, entry_type, amount, balance_after,
          period_start, period_end, rental_value_snapshot, description
        ) values (
          r.id, r.owner_id, 'credit_applied', -least(v_credit, v_fee), greatest(v_credit - v_fee, 0),
          r.next_payment_at::date, public.jumaa_add_months(r.next_payment_at::date, 1),
          r.upcoming_monthly_rent,
          'Advance subscription credit applied to the renewal.'
        );
      end if;

      if v_fee > 0 then
        insert into public.owner_subscription_ledger (
          owner_subscription_id, owner_id, entry_type, amount, balance_after,
          period_start, period_end, rental_value_snapshot, description
        ) values (
          r.id, r.owner_id, 'monthly_charge', v_fee, v_due,
          r.next_payment_at::date, public.jumaa_add_months(r.next_payment_at::date, 1),
          r.upcoming_monthly_rent,
          'Monthly JUMAA owner-account subscription charge.'
        );
      end if;

      v_processed := v_processed + 1;
    end if;

    if r.status = 'past_due'
       and now() >= r.next_payment_at + interval '24 hours'
       and (r.temporary_access_until is null or r.temporary_access_until <= now()) then
      update public.owner_subscriptions
      set status = 'suspended', updated_at = now()
      where id = r.id and status = 'past_due';

      if found then
        insert into public.owner_subscription_ledger (
          owner_subscription_id, owner_id, entry_type, amount, balance_after, description
        ) values (
          r.id, r.owner_id, 'suspension', 0, r.outstanding_balance,
          'Account access was restricted after the 24-hour post-renewal payment window.'
        );
        v_suspended := v_suspended + 1;
      end if;
    end if;
  end loop;

  return jsonb_build_object('processed', v_processed, 'suspended', v_suspended);
end;
$$;

revoke all on function public.process_jumaa_owner_subscription_renewals() from public, anon, authenticated;
grant execute on function public.process_jumaa_owner_subscription_renewals() to service_role;

create or replace function public.settle_jumaa_owner_subscription_payment(p_payment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_payment public.owner_subscription_payments%rowtype;
  v_sub public.owner_subscriptions%rowtype;
  v_remaining numeric(12,2);
  v_applied numeric(12,2) := 0;
  v_credit numeric(12,2);
  v_outstanding numeric(12,2);
  v_receipt text;
begin
  perform public.process_jumaa_owner_subscription_renewals();

  select * into v_payment
  from public.owner_subscription_payments
  where id = p_payment_id
  for update;

  if not found then raise exception 'Owner subscription payment not found.'; end if;
  if v_payment.status = 'success' then
    return jsonb_build_object('already_processed', true, 'credit_balance', 0, 'outstanding_balance', 0);
  end if;
  if v_payment.status not in ('pending','processing') then
    raise exception 'Payment is not eligible for settlement.';
  end if;

  select * into v_sub
  from public.owner_subscriptions
  where id = v_payment.owner_subscription_id
    and owner_id = v_payment.owner_id
  for update;

  if not found then raise exception 'Owner subscription does not match the payment.'; end if;

  v_remaining := v_payment.amount;
  v_outstanding := greatest(v_sub.outstanding_balance, 0);

  if v_sub.status in ('past_due','suspended') and v_outstanding > 0 then
    v_applied := least(v_remaining, v_outstanding);
    v_remaining := v_remaining - v_applied;
    v_outstanding := v_outstanding - v_applied;
  end if;

  v_credit := greatest(v_sub.credit_balance, 0) + v_remaining;
  v_receipt := 'JUMAA-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12));

  update public.owner_subscription_payments
  set status = 'success',
      amount_applied = v_applied,
      credit_generated = v_remaining,
      receipt_number = v_receipt,
      paid_at = now()
  where id = v_payment.id;

  update public.owner_subscriptions
  set credit_balance = v_credit,
      outstanding_balance = v_outstanding,
      status = case
        when v_sub.status in ('past_due','suspended') and v_outstanding = 0 then 'active'
        else v_sub.status
      end,
      temporary_access_until = case
        when v_sub.status in ('past_due','suspended') and v_outstanding = 0 then null
        else v_sub.temporary_access_until
      end,
      paid_through_at = case
        when v_sub.status in ('past_due','suspended') and v_outstanding = 0 then v_sub.next_payment_at
        else v_sub.paid_through_at
      end,
      next_payment_at = case
        when v_sub.status in ('past_due','suspended') and v_outstanding = 0
          then (public.jumaa_add_months(v_sub.next_payment_at::date, 1)::timestamp at time zone 'Africa/Nairobi')
        else v_sub.next_payment_at
      end,
      temporary_access_until = case when v_outstanding = 0 then null else v_sub.temporary_access_until end,
      updated_at = now()
  where id = v_sub.id;

  insert into public.owner_subscription_ledger (
    owner_subscription_id, owner_id, payment_id, entry_type, amount, balance_after, description
  ) values (
    v_sub.id, v_sub.owner_id, v_payment.id, 'payment_received',
    v_payment.amount, v_credit,
    'Verified Paystack subscription payment received.'
  );

  if v_applied > 0 then
    insert into public.owner_subscription_ledger (
      owner_subscription_id, owner_id, payment_id, entry_type, amount, balance_after,
      rental_value_snapshot, description
    ) values (
      v_sub.id, v_sub.owner_id, v_payment.id, 'credit_applied',
      -v_applied, v_outstanding, v_sub.current_monthly_rent,
      'Payment allocated to the outstanding monthly subscription charge.'
    );
  end if;

  if v_remaining > 0 then
    insert into public.owner_subscription_ledger (
      owner_subscription_id, owner_id, payment_id, entry_type, amount, balance_after, description
    ) values (
      v_sub.id, v_sub.owner_id, v_payment.id, 'credit_created',
      v_remaining, v_credit,
      'Unused payment amount retained as advance subscription credit.'
    );
  end if;

  return jsonb_build_object(
    'already_processed', false,
    'amount_received', v_payment.amount,
    'amount_applied', v_applied,
    'credit_generated', v_remaining,
    'credit_balance', v_credit,
    'outstanding_balance', v_outstanding,
    'next_expected_payment', greatest(
      coalesce(v_sub.upcoming_monthly_fee, v_sub.current_monthly_fee, 0) - v_credit,
      0
    ),
    'subscription_status', case when v_outstanding = 0 then 'active' else v_sub.status end,
    'receipt_number', v_receipt
  );
end;
$$;

revoke all on function public.settle_jumaa_owner_subscription_payment(uuid) from public, anon, authenticated;
grant execute on function public.settle_jumaa_owner_subscription_payment(uuid) to service_role;

create or replace function public.grant_jumaa_owner_subscription_extension(
  p_request_id uuid,
  p_expires_at timestamptz,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := auth.uid();
  v_request public.owner_requests%rowtype;
  v_sub public.owner_subscriptions%rowtype;
  v_extension_id uuid;
begin
  if v_admin is null or not exists (
    select 1 from public.profiles p where p.id = v_admin and lower(p.role) = 'jumaa_owner'
  ) then
    raise exception 'Only the JUMAA platform owner can approve temporary subscription access.';
  end if;
  if p_expires_at is null or p_expires_at <= now() then
    raise exception 'Temporary access expiry must be in the future.';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'Please provide an approval reason.';
  end if;

  select * into v_request
  from public.owner_requests
  where id = p_request_id
    and request_type = 'subscription_extension'
    and status = 'pending'
  for update;
  if not found then raise exception 'Pending subscription assistance request not found.'; end if;

  select * into v_sub
  from public.owner_subscriptions
  where owner_id = v_request.owner_id
  for update;
  if not found then raise exception 'Owner subscription was not found.'; end if;

  if v_sub.temporary_access_until is not null
     and v_sub.temporary_access_until > now()
     and p_expires_at <= v_sub.temporary_access_until then
    raise exception 'A new approval must not shorten an existing temporary access period.';
  end if;

  insert into public.owner_subscription_access_extensions (
    owner_subscription_id, owner_id, request_id, expires_at, reason, approved_by
  ) values (
    v_sub.id, v_sub.owner_id, v_request.id, p_expires_at, trim(p_reason), v_admin
  ) returning id into v_extension_id;

  update public.owner_subscriptions
  set temporary_access_until = p_expires_at, updated_at = now()
  where id = v_sub.id;

  update public.owner_requests
  set status = 'accepted', reviewed_at = now(), reviewed_by = v_admin,
      rejection_reason = null, updated_at = now()
  where id = v_request.id;

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name
  ) values (
    v_request.owner_id,
    'Temporary JUMAA account access approved',
    'Your request has been approved. Your full JUMAA account access is available until '
      || to_char(p_expires_at at time zone 'Africa/Nairobi', 'DD Mon YYYY HH24:MI')
      || '. Your subscription balance is still outstanding and must be paid before the extension expires.',
    'subscription_access_extension', false, 'jumaa_owner', 'JUMAA Support'
  );

  insert into public.owner_subscription_ledger (
    owner_subscription_id, owner_id, entry_type, amount, balance_after, description
  ) values (
    v_sub.id, v_sub.owner_id, 'temporary_access', 0, v_sub.outstanding_balance,
    'Temporary account access approved by the JUMAA platform owner until ' || p_expires_at::text
  );

  return jsonb_build_object('success', true, 'extension_id', v_extension_id, 'expires_at', p_expires_at);
end;
$$;

create or replace function public.reject_jumaa_owner_subscription_extension(
  p_request_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := auth.uid();
  v_request public.owner_requests%rowtype;
begin
  if v_admin is null or not exists (
    select 1 from public.profiles p where p.id = v_admin and lower(p.role) = 'jumaa_owner'
  ) then
    raise exception 'Only the JUMAA platform owner can review subscription requests.';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'Please provide a rejection reason.';
  end if;

  update public.owner_requests
  set status = 'rejected', rejection_reason = trim(p_reason),
      reviewed_at = now(), reviewed_by = v_admin, updated_at = now()
  where id = p_request_id
    and request_type = 'subscription_extension'
    and status = 'pending'
  returning * into v_request;

  if not found then raise exception 'Pending subscription assistance request not found.'; end if;

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name
  ) values (
    v_request.owner_id,
    'JUMAA subscription assistance request update',
    'Your temporary access request was not approved. Reason: ' || trim(p_reason),
    'subscription_access_request', false, 'jumaa_owner', 'JUMAA Support'
  );

  return jsonb_build_object('success', true, 'request_id', v_request.id);
end;
$$;

create or replace function public.review_jumaa_owner_legacy_credit(
  p_owner_id uuid,
  p_approved_amount numeric,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid := auth.uid();
  v_sub public.owner_subscriptions%rowtype;
  v_available numeric(12,2);
  v_new_credit numeric(12,2);
begin
  if v_admin is null or not exists (
    select 1 from public.profiles p where p.id = v_admin and lower(p.role) = 'jumaa_owner'
  ) then
    raise exception 'Only the JUMAA platform owner can review historical subscription credit.';
  end if;
  if p_approved_amount is null or p_approved_amount <= 0 then
    raise exception 'Enter a positive amount to approve.';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'A review reason of at least five characters is required.';
  end if;

  select * into v_sub
  from public.owner_subscriptions
  where owner_id = p_owner_id
  for update;
  if not found then raise exception 'Owner subscription was not found.'; end if;

  v_available := greatest(v_sub.legacy_credit_amount - v_sub.legacy_credit_reviewed_amount, 0);
  if p_approved_amount > v_available then
    raise exception 'The approved amount exceeds the unreviewed historical credit.';
  end if;

  v_new_credit := v_sub.credit_balance + p_approved_amount;
  update public.owner_subscriptions
  set legacy_credit_reviewed_amount = legacy_credit_reviewed_amount + p_approved_amount,
      credit_balance = v_new_credit,
      updated_at = now()
  where id = v_sub.id;

  insert into public.owner_subscription_ledger (
    owner_subscription_id, owner_id, entry_type, amount, balance_after, description
  ) values (
    v_sub.id, v_sub.owner_id, 'admin_adjustment', p_approved_amount, v_new_credit,
    'Historical subscription credit approved by JUMAA administrator: ' || trim(p_reason)
  );

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name
  ) values (
    p_owner_id,
    'Historical JUMAA subscription credit approved',
    'JUMAA reviewed your previous property subscription records and approved KES '
      || to_char(p_approved_amount, 'FM999,999,990.00')
      || ' as advance subscription credit. Your available credit is now KES '
      || to_char(v_new_credit, 'FM999,999,990.00') || '.',
    'subscription_credit_adjustment', false, 'jumaa_owner', 'JUMAA Support'
  );

  return jsonb_build_object(
    'success', true,
    'approved_amount', p_approved_amount,
    'available_credit', v_new_credit,
    'legacy_credit_remaining', v_available - p_approved_amount
  );
end;
$$;

revoke all on function public.review_jumaa_owner_legacy_credit(uuid, numeric, text) from public, anon;
grant execute on function public.review_jumaa_owner_legacy_credit(uuid, numeric, text) to authenticated;

create or replace function public.claim_jumaa_owner_subscription_reminder(p_event_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.owner_subscription_reminder_events
  set status = 'processing', locked_at = now(), last_error = null
  where id = p_event_id
    and (
      status in ('pending','failed')
      or (status = 'processing' and locked_at < now() - interval '15 minutes')
    );
  get diagnostics v_count = row_count;
  return v_count = 1;
end;
$$;

revoke all on function public.claim_jumaa_owner_subscription_reminder(uuid) from public, anon, authenticated;
grant execute on function public.claim_jumaa_owner_subscription_reminder(uuid) to service_role;

revoke all on function public.grant_jumaa_owner_subscription_extension(uuid, timestamptz, text) from public, anon;
grant execute on function public.grant_jumaa_owner_subscription_extension(uuid, timestamptz, text) to authenticated;
revoke all on function public.reject_jumaa_owner_subscription_extension(uuid, text) from public, anon;
grant execute on function public.reject_jumaa_owner_subscription_extension(uuid, text) to authenticated;

create or replace function public.jumaa_property_subscription_is_suspended(p_property_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.properties p
    join public.owner_subscriptions s on s.owner_id = p.owner_id
    where p.id = p_property_id
      and s.status = 'suspended'
      and (s.temporary_access_until is null or s.temporary_access_until <= now())
  );
$$;

revoke all on function public.jumaa_property_subscription_is_suspended(uuid) from public, anon;
grant execute on function public.jumaa_property_subscription_is_suspended(uuid) to authenticated, service_role;

create or replace function public.jumaa_guard_suspended_property_writes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_property_id uuid;
begin
  if v_user is null or coalesce(auth.role(), '') = 'service_role' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  select lower(p.role) into v_role
  from public.profiles p where p.id = v_user;

  if coalesce(v_role, '') not in ('owner','landlord','tenant') then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    v_property_id := nullif(to_jsonb(old)->>'property_id', '')::uuid;
    if v_property_id is not null
       and public.jumaa_property_subscription_is_suspended(v_property_id) then
      raise exception 'This property is in subscription-restricted mode. Only Messages and Settings remain available.';
    end if;
    return old;
  elsif tg_op = 'UPDATE' then
    v_property_id := nullif(to_jsonb(new)->>'property_id', '')::uuid;
    if public.jumaa_property_subscription_is_suspended(v_property_id)
       or public.jumaa_property_subscription_is_suspended(
         nullif(to_jsonb(old)->>'property_id', '')::uuid
       ) then
      raise exception 'This property is in subscription-restricted mode. Only Messages and Settings remain available.';
    end if;
  else
    v_property_id := nullif(to_jsonb(new)->>'property_id', '')::uuid;
    if v_property_id is not null
       and public.jumaa_property_subscription_is_suspended(v_property_id) then
      raise exception 'This property is in subscription-restricted mode. Only Messages and Settings remain available.';
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

create or replace function public.jumaa_guard_suspended_owner_property_writes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_owner uuid;
begin
  if v_user is null or coalesce(auth.role(), '') = 'service_role' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  select lower(p.role) into v_role from public.profiles p where p.id = v_user;
  if coalesce(v_role, '') not in ('owner','landlord','tenant') then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    v_owner := old.owner_id;
    if exists (
      select 1 from public.owner_subscriptions s
      where s.owner_id = v_owner
        and s.status = 'suspended'
        and (s.temporary_access_until is null or s.temporary_access_until <= now())
    ) then
      raise exception 'This owner account is in subscription-restricted mode. Only Messages, Subscriptions and Settings remain available.';
    end if;
    return old;
  elsif tg_op = 'UPDATE' then
    if exists (
      select 1 from public.owner_subscriptions s
      where s.owner_id in (old.owner_id, new.owner_id)
        and s.status = 'suspended'
        and (s.temporary_access_until is null or s.temporary_access_until <= now())
    ) then
      raise exception 'This owner account is in subscription-restricted mode. Only Messages, Subscriptions and Settings remain available.';
    end if;
  else
    v_owner := new.owner_id;
    if exists (
      select 1 from public.owner_subscriptions s
      where s.owner_id = v_owner
        and s.status = 'suspended'
        and (s.temporary_access_until is null or s.temporary_access_until <= now())
    ) then
      raise exception 'This owner account is in subscription-restricted mode. Only Messages, Subscriptions and Settings remain available.';
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

revoke all on function public.jumaa_guard_suspended_property_writes() from public, anon, authenticated;
revoke all on function public.jumaa_guard_suspended_owner_property_writes() from public, anon, authenticated;

drop trigger if exists jumaa_guard_suspended_owner_property_writes on public.properties;
create trigger jumaa_guard_suspended_owner_property_writes
before insert or update or delete on public.properties
for each row execute function public.jumaa_guard_suspended_owner_property_writes();

do $$
declare
  r record;
  v_policy_tables text[] := array[
    'booking_requests',
    'bookings',
    'maintenance_requests',
    'payments',
    'property_boosts',
    'rent_charge_records',
    'rent_collection_accounts',
    'rent_payment_records',
    'rent_reminders',
    'rent_settings'
  ];
  v_table text;
begin
  for r in
    select distinct c.table_name
    from information_schema.columns c
    join pg_class pc on pc.relname = c.table_name
    join pg_namespace pn on pn.oid = pc.relnamespace and pn.nspname = 'public'
    where c.table_schema = 'public'
      and c.column_name = 'property_id'
      and pc.relkind = 'r'
      and c.table_name not in ('conversations','notifications','tenant_account_deletion_requests')
  loop
    execute format(
      'drop trigger if exists jumaa_guard_suspended_property_writes on public.%I',
      r.table_name
    );
    execute format(
      'create trigger jumaa_guard_suspended_property_writes before insert or update or delete on public.%I for each row execute function public.jumaa_guard_suspended_property_writes()',
      r.table_name
    );
  end loop;

  foreach v_table in array v_policy_tables loop
    if exists (
      select 1
      from pg_class pc
      join pg_namespace pn on pn.oid = pc.relnamespace
      where pn.nspname = 'public' and pc.relname = v_table
        and pc.relkind = 'r' and pc.relrowsecurity
    ) then
      execute format('drop policy if exists jumaa_subscription_read_write_guard on public.%I', v_table);
      execute format(
        'create policy jumaa_subscription_read_write_guard on public.%I as restrictive for all to authenticated using (
          not exists (
            select 1 from public.profiles me
            where me.id = (select auth.uid())
              and lower(me.role) in (''owner'',''landlord'',''tenant'')
          )
          or not public.jumaa_property_subscription_is_suspended(property_id)
        ) with check (
          not exists (
            select 1 from public.profiles me
            where me.id = (select auth.uid())
              and lower(me.role) in (''owner'',''landlord'',''tenant'')
          )
          or not public.jumaa_property_subscription_is_suspended(property_id)
        )',
        v_table
      );
    end if;
  end loop;
end;
$$;

commit;
