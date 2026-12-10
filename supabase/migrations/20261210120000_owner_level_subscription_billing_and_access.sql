-- Owner-level JUMAA subscription billing and controlled access.
-- This migration is intentionally separate from legacy property subscriptions.
-- It preserves legacy payment/subscription rows and does not rewrite financial history.

begin;

create table if not exists public.owner_subscription_accounts (
  owner_id uuid primary key references public.profiles(id) on delete restrict,
  monthly_rental_value numeric(14,2) not null default 0 check (monthly_rental_value >= 0),
  monthly_fee numeric(12,2) not null default 0 check (monthly_fee >= 0),
  next_monthly_rental_value numeric(14,2) not null default 0 check (next_monthly_rental_value >= 0),
  next_monthly_fee numeric(12,2) not null default 0 check (next_monthly_fee >= 0),
  status text not null default 'trial'
    check (status in ('trial','active','past_due','suspended','cancelled')),
  trial_started_at timestamptz not null default now(),
  trial_ends_at timestamptz not null default (now() + interval '30 days'),
  next_payment_at timestamptz not null default (now() + interval '30 days'),
  billing_anchor_day smallint not null default (extract(day from (now() + interval '30 days'))::smallint)
    check (billing_anchor_day between 1 and 31),
  missing_rent_unit_count integer not null default 0 check (missing_rent_unit_count >= 0),
  rent_setup_completed_at timestamptz,
  first_rent_setup_completed_at timestamptz,
  had_legacy_subscription boolean not null default false,
  credit_balance numeric(12,2) not null default 0 check (credit_balance >= 0),
  outstanding_balance numeric(12,2) not null default 0 check (outstanding_balance >= 0),
  extension_until timestamptz,
  extension_reason text,
  suspended_at timestamptz,
  suspension_notified_at timestamptz,
  billing_timezone text not null default 'Africa/Nairobi',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists owner_subscription_accounts_due_idx
  on public.owner_subscription_accounts(status, next_payment_at);

create table if not exists public.owner_subscription_payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  amount_applied numeric(12,2) not null default 0 check (amount_applied >= 0),
  credit_generated numeric(12,2) not null default 0 check (credit_generated >= 0),
  payment_method text not null default 'paystack',
  legacy_payment_id uuid references public.subscription_payments(id) on delete set null,
  reference text not null unique,
  status text not null default 'pending'
    check (status in ('pending','successful','failed','reversed')),
  paid_at timestamptz,
  settled_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists owner_subscription_payments_owner_created_idx
  on public.owner_subscription_payments(owner_id, created_at desc);
create unique index if not exists owner_subscription_payments_legacy_payment_unique
  on public.owner_subscription_payments(legacy_payment_id)
  where legacy_payment_id is not null;

create table if not exists public.owner_subscription_ledger (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  payment_id uuid references public.owner_subscription_payments(id) on delete restrict,
  entry_type text not null check (entry_type in ('payment_received','subscription_applied','credit_carried','admin_adjustment','refund','reversal')),
  amount numeric(12,2) not null,
  amount_applied numeric(12,2) not null default 0,
  credit_balance_after numeric(12,2) not null check (credit_balance_after >= 0),
  next_payment_at_after timestamptz,
  description text not null,
  created_at timestamptz not null default now(),
  unique(payment_id, entry_type)
);

create index if not exists owner_subscription_ledger_owner_created_idx
  on public.owner_subscription_ledger(owner_id, created_at desc);

create table if not exists public.owner_subscription_access_extensions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  request_id uuid references public.owner_requests(id) on delete set null,
  granted_by uuid not null references public.profiles(id) on delete restrict,
  starts_at timestamptz not null default now(),
  expires_at timestamptz not null,
  reason text not null check (length(trim(reason)) >= 5),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at > starts_at)
);

create index if not exists owner_subscription_extensions_owner_expiry_idx
  on public.owner_subscription_access_extensions(owner_id, expires_at desc)
  where revoked_at is null;

create table if not exists public.owner_subscription_reminder_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  due_at timestamptz not null,
  event_type text not null check (event_type in ('seven_days','three_days','one_day','due_now','overdue_24h','extension_ending')),
  status text not null default 'pending'
    check (status in ('pending','processing','sent','failed','cancelled')),
  attempts integer not null default 0,
  in_app_sent_at timestamptz,
  push_sent_at timestamptz,
  email_sent_at timestamptz,
  locked_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique(owner_id, due_at, event_type)
);

create index if not exists owner_subscription_reminders_pending_idx
  on public.owner_subscription_reminder_events(status, created_at)
  where status in ('pending','failed');

alter table public.owner_subscription_reminder_events
  add column if not exists payment_id uuid references public.owner_subscription_payments(id) on delete set null,
  add column if not exists payment_reference text,
  add column if not exists payment_url text;

alter table public.owner_notifications
  add column if not exists billing_event_id uuid,
  add column if not exists action_url text;

create unique index if not exists owner_notifications_billing_event_unique
  on public.owner_notifications(billing_event_id)
  where billing_event_id is not null;

alter table public.owner_subscription_accounts enable row level security;
alter table public.owner_subscription_payments enable row level security;
alter table public.owner_subscription_ledger enable row level security;
alter table public.owner_subscription_access_extensions enable row level security;
alter table public.owner_subscription_reminder_events enable row level security;

drop policy if exists "Owners and JUMAA admins can view owner subscription accounts" on public.owner_subscription_accounts;
create policy "Owners and JUMAA admins can view owner subscription accounts"
on public.owner_subscription_accounts for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view owner subscription payments" on public.owner_subscription_payments;
create policy "Owners and JUMAA admins can view owner subscription payments"
on public.owner_subscription_payments for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view owner subscription ledger" on public.owner_subscription_ledger;
create policy "Owners and JUMAA admins can view owner subscription ledger"
on public.owner_subscription_ledger for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner')
);

drop policy if exists "Owners and JUMAA admins can view owner subscription extensions" on public.owner_subscription_access_extensions;
create policy "Owners and JUMAA admins can view owner subscription extensions"
on public.owner_subscription_access_extensions for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner')
);

drop policy if exists "JUMAA admins can view owner subscription reminders" on public.owner_subscription_reminder_events;
create policy "JUMAA admins can view owner subscription reminders"
on public.owner_subscription_reminder_events for select to authenticated
using (exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner'));

revoke insert, update, delete on public.owner_subscription_accounts from anon, authenticated;
revoke insert, update, delete on public.owner_subscription_payments from anon, authenticated;
revoke insert, update, delete on public.owner_subscription_ledger from anon, authenticated;
revoke insert, update, delete on public.owner_subscription_access_extensions from anon, authenticated;
revoke insert, update, delete on public.owner_subscription_reminder_events from anon, authenticated;
grant select on public.owner_subscription_accounts, public.owner_subscription_payments,
  public.owner_subscription_ledger, public.owner_subscription_access_extensions,
  public.owner_subscription_reminder_events to authenticated;

alter table public.notifications
  add column if not exists action_route text;

create table if not exists public.owner_subscription_sync_runs (
  owner_id uuid not null references public.profiles(id) on delete cascade,
  transaction_id bigint not null,
  created_at timestamptz not null default now(),
  primary key(owner_id, transaction_id)
);
revoke all on public.owner_subscription_sync_runs from anon, authenticated;

create or replace function public.jumaa_next_owner_billing_at(
  p_current_due_at timestamptz,
  p_anchor_day smallint
)
returns timestamptz
language plpgsql
immutable
strict
set search_path = ''
as $$
declare
  v_local timestamp;
  v_next_month date;
  v_last_day date;
  v_next_local timestamp;
begin
  v_local := p_current_due_at at time zone 'Africa/Nairobi';
  v_next_month := (date_trunc('month', v_local) + interval '1 month')::date;
  v_last_day := (date_trunc('month', v_local) + interval '2 months - 1 day')::date;
  v_next_local := v_next_month
    + (least(p_anchor_day, extract(day from v_last_day)::integer) - 1)
    + v_local::time;
  return v_next_local at time zone 'Africa/Nairobi';
end;
$$;
revoke all on function public.jumaa_next_owner_billing_at(timestamptz, smallint) from public, anon;
grant execute on function public.jumaa_next_owner_billing_at(timestamptz, smallint) to authenticated, service_role;

create or replace function public.calculate_jumaa_owner_subscription_fee(p_monthly_rental_value numeric)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(p_monthly_rental_value, 0) <= 0 then 0::numeric
    else ceil(p_monthly_rental_value / 20000.0) * 200
  end;
$$;

revoke all on function public.calculate_jumaa_owner_subscription_fee(numeric) from public, anon;
grant execute on function public.calculate_jumaa_owner_subscription_fee(numeric) to authenticated, service_role;

-- Recalculate the combined rent across every property owned by one account.
-- Current paid-period pricing is never changed mid-cycle; only the next fee changes.
create or replace function public.sync_jumaa_owner_subscription(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_total numeric(14,2);
  v_fee numeric(12,2);
  v_missing integer;
  v_unit_count integer;
  v_old public.owner_subscription_accounts%rowtype;
  v_notification_id uuid;
  v_first_setup boolean;
begin
  if p_owner_id is null or not exists (
    select 1 from public.profiles p
    where p.id = p_owner_id and lower(coalesce(p.role,'')) in ('owner','jumaa_owner')
  ) then
    return;
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_owner_id::text, 0));

  select
    count(*)::integer,
    count(*) filter (where coalesce(u.monthly_rent, u.rent, 0) <= 0)::integer,
    coalesce(sum(coalesce(u.monthly_rent, u.rent, 0)), 0)::numeric(14,2)
  into v_unit_count, v_missing, v_total
  from public.properties pr
  join public.units u on u.property_id = pr.id
  where pr.owner_id = p_owner_id;

  v_fee := public.calculate_jumaa_owner_subscription_fee(v_total);

  select * into v_old
  from public.owner_subscription_accounts
  where owner_id = p_owner_id
  for update;

  if not found then
    v_first_setup := v_unit_count > 0 and v_missing = 0;
    insert into public.owner_subscription_accounts (
      owner_id, monthly_rental_value, monthly_fee,
      next_monthly_rental_value, next_monthly_fee,
      status, trial_started_at, trial_ends_at, next_payment_at,
      billing_anchor_day, missing_rent_unit_count,
      rent_setup_completed_at, first_rent_setup_completed_at
    ) values (
      p_owner_id,
      case when v_missing = 0 then v_total else 0 end,
      case when v_missing = 0 then v_fee else 0 end,
      case when v_missing = 0 then v_total else 0 end,
      case when v_missing = 0 then v_fee else 0 end,
      'trial',
      now(),
      now() + interval '30 days',
      now() + interval '30 days',
      extract(day from ((now() + interval '30 days') at time zone 'Africa/Nairobi'))::smallint,
      v_missing,
      case when v_first_setup then now() else null end,
      case when v_first_setup then now() else null end
    );

    if v_missing > 0 then
      insert into public.notifications (
        user_id, title, message, type, is_read, sender_type, sender_name, action_route
      ) values (
        p_owner_id,
        'Complete your property rent details',
        'JUMAA found ' || v_missing::text
          || ' unit(s) without a monthly rent amount. Enter the correct rent for every unit so your combined subscription can be calculated fairly. No subscription charge will be calculated from incomplete rent data.',
        'subscription_rent_setup_required',
        false, 'jumaa', 'JUMAA', 'subscription'
      );
    end if;
    return;
  end if;

  -- Never calculate a lower subscription from incomplete unit rent data.
  -- Keep the last complete portfolio snapshot until all units have a rent.
  if v_missing > 0 then
    update public.owner_subscription_accounts
    set missing_rent_unit_count = v_missing,
        rent_setup_completed_at = null,
        updated_at = now()
    where owner_id = p_owner_id;

    if v_old.missing_rent_unit_count = 0 then
      insert into public.notifications (
        user_id, title, message, type, is_read, sender_type, sender_name, action_route
      ) values (
        p_owner_id,
        'Monthly rent details need attention',
        'JUMAA found ' || v_missing::text
          || ' unit(s) without a monthly rent amount. Your existing subscription price is protected until all unit rents are completed. Open Subscriptions and choose Review Unit Rents.',
        'subscription_rent_setup_required',
        false, 'jumaa', 'JUMAA', 'subscription'
      );
    end if;
    return;
  end if;

  -- First complete rent setup starts the trial for a new owner. Existing
  -- owners retain their legacy paid-through date and do not receive a new trial.
  if v_old.missing_rent_unit_count > 0
     or (v_old.first_rent_setup_completed_at is null and v_unit_count > 0) then
    if not v_old.had_legacy_subscription
       and v_old.first_rent_setup_completed_at is null
       and v_unit_count > 0 then
      update public.owner_subscription_accounts
      set monthly_rental_value = v_total,
          monthly_fee = v_fee,
          next_monthly_rental_value = v_total,
          next_monthly_fee = v_fee,
          status = 'trial',
          trial_started_at = now(),
          trial_ends_at = now() + interval '30 days',
          next_payment_at = now() + interval '30 days',
          billing_anchor_day = extract(day from ((now() + interval '30 days') at time zone 'Africa/Nairobi'))::smallint,
          missing_rent_unit_count = 0,
          rent_setup_completed_at = now(),
          first_rent_setup_completed_at = now(),
          outstanding_balance = 0,
          updated_at = now()
      where owner_id = p_owner_id;
    else
      update public.owner_subscription_accounts
      set monthly_rental_value = v_total,
          next_monthly_rental_value = v_total,
          next_monthly_fee = v_fee,
          monthly_fee = case
            when v_old.had_legacy_subscription
              or (status = 'trial' and now() < trial_ends_at) then v_fee
            else monthly_fee
          end,
          next_payment_at = case
            when next_payment_at <= now() then now()
            else next_payment_at
          end,
          status = case
            when status = 'suspended' and next_payment_at <= now() then 'past_due'
            else status
          end,
          missing_rent_unit_count = 0,
          rent_setup_completed_at = now(),
          first_rent_setup_completed_at = coalesce(first_rent_setup_completed_at, now()),
          outstanding_balance = greatest(v_fee - credit_balance, 0),
          updated_at = now()
      where owner_id = p_owner_id;
    end if;

    insert into public.notifications (
      user_id, title, message, type, is_read, sender_type, sender_name, action_route
    ) values (
      p_owner_id,
      'Your property rent setup is complete',
      'JUMAA has recorded monthly rent for all your units. Your combined monthly rental value is KSh '
        || to_char(v_total, 'FM999,999,999,990.00')
        || ' and your upcoming monthly subscription is KSh '
        || to_char(v_fee, 'FM999,999,990.00')
        || '. Your subscription details are now ready.',
      'subscription_rent_setup_completed',
      false, 'jumaa', 'JUMAA', 'subscription'
    );
    return;
  end if;

  update public.owner_subscription_accounts
  set monthly_rental_value = v_total,
      next_monthly_rental_value = v_total,
      next_monthly_fee = v_fee,
      monthly_fee = case
        when status = 'trial' and now() < trial_ends_at then v_fee
        else monthly_fee
      end,
      missing_rent_unit_count = 0,
      rent_setup_completed_at = coalesce(rent_setup_completed_at, now()),
      first_rent_setup_completed_at = coalesce(first_rent_setup_completed_at, now()),
      outstanding_balance = greatest(v_fee - credit_balance, 0),
      updated_at = now()
  where owner_id = p_owner_id;

  if v_old.next_monthly_fee is distinct from v_fee
     or v_old.next_monthly_rental_value is distinct from v_total then
    insert into public.notifications (
      user_id, title, message, type, is_read, sender_type, sender_name, action_route
    ) values (
      p_owner_id,
      'Your upcoming JUMAA subscription has changed',
      'Your combined monthly rental value is now KSh '
        || to_char(v_total, 'FM999,999,999,990.00')
        || '. Your upcoming monthly JUMAA subscription is KSh '
        || to_char(v_fee, 'FM999,999,990.00')
        || '. Your current paid period remains unchanged; the new amount applies at your next renewal.',
      'subscription_amount_changed',
      false, 'jumaa', 'JUMAA', 'subscription'
    ) returning id into v_notification_id;
  end if;
end;
$$;

revoke all on function public.sync_jumaa_owner_subscription(uuid) from public, anon, authenticated;

create or replace function public.sync_jumaa_owner_subscription_trigger()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_old_owner uuid;
  v_new_owner uuid;
begin
  if tg_table_name = 'properties' then
    if tg_op <> 'INSERT' then v_old_owner := old.owner_id; end if;
    if tg_op <> 'DELETE' then v_new_owner := new.owner_id; end if;
  else
    if tg_op <> 'INSERT' then
      select owner_id into v_old_owner from public.properties where id = old.property_id;
    end if;
    if tg_op <> 'DELETE' then
      select owner_id into v_new_owner from public.properties where id = new.property_id;
    end if;
  end if;

  if v_old_owner is not null then
    insert into public.owner_subscription_sync_runs(owner_id, transaction_id)
    values (v_old_owner, txid_current())
    on conflict do nothing;
    if found then
      perform public.sync_jumaa_owner_subscription(v_old_owner);
    end if;
  end if;
  if v_new_owner is not null and v_new_owner is distinct from v_old_owner then
    insert into public.owner_subscription_sync_runs(owner_id, transaction_id)
    values (v_new_owner, txid_current())
    on conflict do nothing;
    if found then
      perform public.sync_jumaa_owner_subscription(v_new_owner);
    end if;
  end if;

  delete from public.owner_subscription_sync_runs
  where created_at < now() - interval '7 days';

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.sync_jumaa_owner_subscription_trigger() from public, anon, authenticated;

drop trigger if exists jumaa_owner_subscription_property_sync on public.properties;
drop trigger if exists jumaa_owner_subscription_unit_sync on public.units;
create constraint trigger jumaa_owner_subscription_property_sync
after insert or update or delete on public.properties
deferrable initially deferred
for each row execute function public.sync_jumaa_owner_subscription_trigger();

create constraint trigger jumaa_owner_subscription_unit_sync
after insert or update or delete on public.units
deferrable initially deferred
for each row execute function public.sync_jumaa_owner_subscription_trigger();

-- Stop creating a second, property-scoped subscription for every new property.
-- Existing subscriptions and payment history remain in place as legacy audit records.
drop trigger if exists jumaa_create_property_subscription on public.properties;
drop trigger if exists jumaa_sync_subscription_units on public.units;

-- Disable client-side mutation of legacy property subscription credit after
-- the owner-level cutover. Historical rows remain readable for audit/review.
revoke all on function public.apply_jumaa_subscription_credit(uuid)
  from public, anon, authenticated;
revoke all on function public.review_jumaa_legacy_subscription_credit(uuid, numeric, text)
  from public, anon, authenticated;

-- Backfill one combined account per current property owner. Legacy property
-- subscriptions and payment history remain untouched and queryable.
do $$
declare
  r record;
begin
  -- Do not restart a free trial for existing owners. Preserve the latest
  -- previously promised paid/trial-through date while moving to one owner bill.
  for r in
    select
      s.owner_id,
      max(s.subscription_ends_at) as latest_paid_through,
      max(s.trial_ends_at) as latest_trial_through,
      min(s.trial_started_at) as first_trial_started_at
    from public.subscriptions s
    group by s.owner_id
  loop
    update public.owner_subscription_accounts a
    set trial_started_at = coalesce(r.first_trial_started_at, a.trial_started_at),
        trial_ends_at = coalesce(r.latest_trial_through, a.trial_ends_at),
        next_payment_at = greatest(
          coalesce(r.latest_paid_through, now()),
          coalesce(r.latest_trial_through, now()),
          now()
        ),
        billing_anchor_day = extract(day from (
          greatest(
            coalesce(r.latest_paid_through, now()),
            coalesce(r.latest_trial_through, now()),
            now()
          ) at time zone 'Africa/Nairobi'
        ))::smallint,
        had_legacy_subscription = true,
        status = case
          when r.latest_paid_through > now() then 'active'
          when r.latest_trial_through > now() then 'trial'
          else 'past_due'
        end,
        outstanding_balance = greatest(a.next_monthly_fee - a.credit_balance, 0),
        updated_at = now()
    where a.owner_id = r.owner_id;
  end loop;
end;
$$;
do $$
declare
  r record;
  v_credit_after numeric(12,2);
begin
  -- Carry forward only legacy credit that a JUMAA administrator had already
  -- approved. Unreviewed legacy_credit_amount remains quarantined below.
  for r in
    select owner_id, coalesce(sum(available_credit_amount),0)::numeric(12,2) as approved_credit
    from public.subscriptions
    group by owner_id
    having coalesce(sum(available_credit_amount),0) > 0
  loop
    update public.owner_subscription_accounts
    set credit_balance = credit_balance + r.approved_credit,
        outstanding_balance = greatest(
          next_monthly_fee - (credit_balance + r.approved_credit), 0
        ),
        updated_at = now()
    where owner_id = r.owner_id
    returning credit_balance into v_credit_after;

    if v_credit_after is not null then
      insert into public.owner_subscription_ledger (
        owner_id, entry_type, amount, amount_applied,
        credit_balance_after, next_payment_at_after, description
      ) select
        r.owner_id, 'admin_adjustment', r.approved_credit, 0,
        v_credit_after, next_payment_at,
        'Previously administrator-approved property subscription credit transferred to the owner-level subscription wallet during billing cutover.'
      from public.owner_subscription_accounts
      where owner_id = r.owner_id;

      -- Prevent the legacy property payment path from spending the same credit.
      update public.subscriptions
      set available_credit_amount = 0
      where owner_id = r.owner_id;
    end if;
  end loop;
end;
$$;
create table if not exists public.owner_subscription_credit_adjustments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete restrict,
  legacy_credit_before numeric(12,2) not null,
  approved_amount numeric(12,2) not null check (approved_amount >= 0),
  rejected_amount numeric(12,2) not null check (rejected_amount >= 0),
  credit_balance_after numeric(12,2) not null check (credit_balance_after >= 0),
  reason text not null check (length(trim(reason)) >= 5),
  admin_id uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);
alter table public.owner_subscription_credit_adjustments enable row level security;
drop policy if exists "Owners and JUMAA admins can view owner subscription credit adjustments"
  on public.owner_subscription_credit_adjustments;
create policy "Owners and JUMAA admins can view owner subscription credit adjustments"
on public.owner_subscription_credit_adjustments for select to authenticated
using (
  owner_id = (select auth.uid())
  or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'jumaa_owner')
);
revoke insert, update, delete on public.owner_subscription_credit_adjustments from anon, authenticated;
grant select on public.owner_subscription_credit_adjustments to authenticated;

create or replace function public.review_jumaa_legacy_owner_subscription_credit(
  p_owner_id uuid,
  p_approved_amount numeric,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_admin uuid := auth.uid();
  v_pending numeric(12,2);
  v_credit_after numeric(12,2);
  v_adjustment_id uuid;
  v_notification_id uuid;
begin
  if v_admin is null or not exists (
    select 1 from public.profiles p where p.id = v_admin and p.role = 'jumaa_owner'
  ) then
    raise exception 'Only the JUMAA platform owner can review historical credit.';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'Please provide a reason of at least five characters.';
  end if;
  if p_approved_amount is null or p_approved_amount < 0 then
    raise exception 'Approved credit must be zero or greater.';
  end if;

  perform 1
  from public.subscriptions
  where owner_id = p_owner_id
  for update;

  select coalesce(sum(greatest(
    coalesce(legacy_credit_amount,0) - coalesce(legacy_credit_reviewed_amount,0), 0
  )),0)
  into v_pending
  from public.subscriptions
  where owner_id = p_owner_id;

  if p_approved_amount > v_pending then
    raise exception 'Approved credit cannot exceed the pending historical credit.';
  end if;

  update public.subscriptions
  set legacy_credit_reviewed_amount = coalesce(legacy_credit_amount,0),
      legacy_credit_reviewed_at = now(),
      legacy_credit_reviewed_by = v_admin,
      available_credit_amount = 0
  where owner_id = p_owner_id
    and coalesce(legacy_credit_amount,0) > coalesce(legacy_credit_reviewed_amount,0);

  update public.owner_subscription_accounts
  set credit_balance = credit_balance + p_approved_amount,
      outstanding_balance = greatest(next_monthly_fee - (credit_balance + p_approved_amount), 0),
      updated_at = now()
  where owner_id = p_owner_id
  returning credit_balance into v_credit_after;

  if v_credit_after is null then
    raise exception 'Owner subscription account not found.';
  end if;

  insert into public.owner_subscription_credit_adjustments (
    owner_id, legacy_credit_before, approved_amount, rejected_amount,
    credit_balance_after, reason, admin_id
  ) values (
    p_owner_id, v_pending, p_approved_amount,
    greatest(v_pending - p_approved_amount,0),
    v_credit_after, trim(p_reason), v_admin
  ) returning id into v_adjustment_id;

  insert into public.owner_subscription_ledger (
    owner_id, entry_type, amount, amount_applied, credit_balance_after,
    next_payment_at_after, description
  ) select
    p_owner_id, 'admin_adjustment', p_approved_amount, 0, v_credit_after,
    next_payment_at, 'JUMAA administrator approved historical property subscription credit after review.'
  from public.owner_subscription_accounts where owner_id = p_owner_id;

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name, action_route
  ) values (
    p_owner_id,
    'JUMAA historical subscription credit reviewed',
    'Your historical subscription credit review is complete. Approved: KSh '
      || to_char(p_approved_amount, 'FM999,999,999,990.00')
      || '. Not approved: KSh '
      || to_char(greatest(v_pending - p_approved_amount,0), 'FM999,999,999,990.00')
      || '. Approved credit is now available in your JUMAA subscription account.',
    'subscription_credit_review',
    false, 'jumaa', 'JUMAA', 'subscription'
  ) returning id into v_notification_id;

  return jsonb_build_object(
    'success', true,
    'adjustment_id', v_adjustment_id,
    'notification_id', v_notification_id,
    'legacy_credit_before', v_pending,
    'approved_amount', p_approved_amount,
    'rejected_amount', greatest(v_pending - p_approved_amount,0),
    'credit_balance_after', v_credit_after
  );
end;
$$;
revoke all on function public.review_jumaa_legacy_owner_subscription_credit(uuid, numeric, text) from public, anon;
grant execute on function public.review_jumaa_legacy_owner_subscription_credit(uuid, numeric, text) to authenticated;

create or replace function public.apply_jumaa_owner_subscription_credit()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r record;
  v_applied integer := 0;
begin
  for r in
    select owner_id, next_monthly_fee, credit_balance, next_payment_at
    from public.owner_subscription_accounts
    where status <> 'cancelled'
      and missing_rent_unit_count = 0
      and next_payment_at <= now()
      and next_monthly_fee > 0
      and credit_balance >= next_monthly_fee
    for update
  loop
    update public.owner_subscription_accounts
    set credit_balance = credit_balance - next_monthly_fee,
        monthly_fee = next_monthly_fee,
        next_payment_at = public.jumaa_next_owner_billing_at(next_payment_at, billing_anchor_day),
        status = 'active',
        extension_until = null,
        extension_reason = null,
        suspended_at = null,
        suspension_notified_at = null,
        outstanding_balance = greatest(next_monthly_fee - (credit_balance - next_monthly_fee), 0),
        updated_at = now()
    where owner_id = r.owner_id;

    insert into public.owner_subscription_ledger (
      owner_id, entry_type, amount, amount_applied,
      credit_balance_after, next_payment_at_after, description
    )
    select owner_id, 'subscription_applied', -r.next_monthly_fee,
      r.next_monthly_fee, credit_balance, next_payment_at,
      'Existing subscription credit automatically funded the next monthly billing period.'
    from public.owner_subscription_accounts
    where owner_id = r.owner_id;

    v_applied := v_applied + 1;
  end loop;
  return v_applied;
end;
$$;
revoke all on function public.apply_jumaa_owner_subscription_credit() from public, anon, authenticated;
grant execute on function public.apply_jumaa_owner_subscription_credit() to service_role;

create or replace function public.enforce_jumaa_owner_subscription_suspensions()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r record;
  v_count integer := 0;
begin
  -- Use available credit automatically when a new billing period becomes due.
  perform public.apply_jumaa_owner_subscription_credit();

  -- Mark unpaid accounts past due as soon as the due time arrives.
  update public.owner_subscription_accounts
  set monthly_fee = next_monthly_fee,
      status = 'past_due',
      outstanding_balance = greatest(next_monthly_fee - credit_balance, 0),
      updated_at = now()
  where status in ('trial','active','past_due')
    and missing_rent_unit_count = 0
    and next_payment_at <= now()
    and credit_balance < next_monthly_fee;

  for r in
    update public.owner_subscription_accounts a
    set status = 'suspended',
        monthly_fee = next_monthly_fee,
        suspended_at = coalesce(suspended_at, now()),
        suspension_notified_at = now(),
        outstanding_balance = greatest(next_monthly_fee - credit_balance, 0),
        updated_at = now()
    where a.status in ('trial','active','past_due')
      and a.missing_rent_unit_count = 0
      and a.next_payment_at + interval '24 hours' <= now()
      and a.credit_balance < a.next_monthly_fee
      and (a.extension_until is null or a.extension_until <= now())
    returning a.owner_id
  loop
    -- The durable reminder outbox sends the suspension notice once through
    -- in-app, push and email, with a verified Paystack checkout link.
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.enforce_jumaa_owner_subscription_suspensions() from public, anon, authenticated;
grant execute on function public.enforce_jumaa_owner_subscription_suspensions() to service_role;

create or replace function public.update_jumaa_owner_unit_rents(p_updates jsonb)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_owner uuid := auth.uid();
  v_requested integer;
  v_distinct integer;
  v_updated integer := 0;
begin
  if v_owner is null or not exists (
    select 1 from public.profiles p where p.id = v_owner and p.role = 'owner'
  ) then
    raise exception 'Only a signed-in property owner can update unit rents.';
  end if;
  if jsonb_typeof(p_updates) <> 'array' then
    raise exception 'Unit rent updates must be provided as a list.';
  end if;

  select count(*)::integer, count(distinct (x.unit_id))::integer
    into v_requested, v_distinct
  from jsonb_to_recordset(p_updates) as x(unit_id uuid, monthly_rent numeric);

  if v_requested = 0 or v_requested <> v_distinct then
    raise exception 'Provide at least one unit and do not repeat unit IDs.';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_updates) as x(unit_id uuid, monthly_rent numeric)
    where x.unit_id is null or x.monthly_rent is null or x.monthly_rent <= 0
  ) then
    raise exception 'Every unit must have a monthly rent greater than zero.';
  end if;
  if exists (
    select 1
    from jsonb_to_recordset(p_updates) as x(unit_id uuid, monthly_rent numeric)
    left join public.units u on u.id = x.unit_id
    left join public.properties p on p.id = u.property_id
    where p.owner_id is distinct from v_owner
  ) then
    raise exception 'One or more units do not belong to your properties.';
  end if;

  update public.units u
  set monthly_rent = x.monthly_rent
  from jsonb_to_recordset(p_updates) as x(unit_id uuid, monthly_rent numeric)
  where u.id = x.unit_id;

  get diagnostics v_updated = row_count;
  if v_updated <> v_requested then
    raise exception 'Not all unit rents were updated.';
  end if;
  return v_updated;
end;
$$;
revoke all on function public.update_jumaa_owner_unit_rents(jsonb) from public, anon;
grant execute on function public.update_jumaa_owner_unit_rents(jsonb) to authenticated;

create or replace function public.get_jumaa_access_mode()
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_total integer;
  v_unrestricted integer;
  v_status text;
  v_due timestamptz;
  v_extension timestamptz;
  v_missing integer := 0;
begin
  if v_user is null then raise exception 'Authentication is required.'; end if;

  select lower(coalesce(role,'')) into v_role
  from public.profiles where id = v_user;
  if v_role is null then raise exception 'Profile not found.'; end if;
  if v_role = 'jumaa_owner' then return 'full'; end if;

  if v_role = 'owner' then
    perform public.enforce_jumaa_owner_subscription_suspensions();
    select status, next_payment_at, extension_until, missing_rent_unit_count
      into v_status, v_due, v_extension, v_missing
    from public.owner_subscription_accounts where owner_id = v_user;
    if coalesce(v_missing, 0) > 0 then return 'full'; end if;
    if v_status = 'suspended'
       or (v_due is not null and v_due + interval '24 hours' <= now()
           and (v_extension is null or v_extension <= now())) then
      return 'restricted';
    end if;
    return 'full';
  elsif v_role = 'tenant' then
    perform public.enforce_jumaa_owner_subscription_suspensions();
    select osa.status, osa.next_payment_at, osa.extension_until, osa.missing_rent_unit_count
      into v_status, v_due, v_extension, v_missing
    from public.tenants t
    join public.properties p on p.id = t.property_id
    left join public.owner_subscription_accounts osa on osa.owner_id = p.owner_id
    where t.auth_user_id = v_user and t.account_status = 'active'
    order by t.created_at desc
    limit 1;
    if coalesce(v_missing, 0) > 0 then return 'full'; end if;
    if v_status = 'suspended'
       or (v_due is not null and v_due + interval '24 hours' <= now()
           and (v_extension is null or v_extension <= now())) then
      return 'restricted';
    end if;
    return 'full';
  elsif v_role = 'landlord' then
    perform public.enforce_jumaa_owner_subscription_suspensions();
    select count(*),
      count(*) filter (where
        coalesce(osa.status, 'active') <> 'suspended'
        and (coalesce(osa.missing_rent_unit_count, 0) > 0
             or osa.next_payment_at is null
             or osa.next_payment_at + interval '24 hours' > now()
             or osa.extension_until > now())
      )
      into v_total, v_unrestricted
    from public.landlords l
    join public.properties p on p.landlord_id = l.id
    left join public.owner_subscription_accounts osa on osa.owner_id = p.owner_id
    where l.auth_user_id = v_user;
    if v_total > 0 and v_unrestricted = 0 then return 'restricted'; end if;
    return 'full';
  end if;

  return 'full';
end;
$$;

revoke all on function public.get_jumaa_access_mode() from public, anon;
grant execute on function public.get_jumaa_access_mode() to authenticated;

-- Server-side write gate: the navigation restriction is not the security
-- boundary. This read-only helper prevents direct API writes to property and
-- rent-management tables while preserving messages, profile settings,
-- notifications, support requests and subscription payments.
create or replace function public.jumaa_subscription_writes_allowed()
returns boolean
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_status text;
  v_due timestamptz;
  v_extension timestamptz;
  v_missing integer := 0;
  v_credit numeric(12,2) := 0;
  v_fee numeric(12,2) := 0;
  v_total integer := 0;
  v_unrestricted integer := 0;
begin
  if v_user is null then return false; end if;
  select lower(coalesce(role,'')) into v_role
  from public.profiles where id = v_user;
  if v_role is null or v_role = 'jumaa_owner' then return true; end if;

  if v_role = 'owner' then
    select status, next_payment_at, extension_until,
           missing_rent_unit_count, credit_balance, next_monthly_fee
      into v_status, v_due, v_extension, v_missing, v_credit, v_fee
    from public.owner_subscription_accounts
    where owner_id = v_user;
    if not found or coalesce(v_missing,0) > 0 then return true; end if;
    return not (
      (v_status = 'suspended'
       or (v_due is not null and v_due + interval '24 hours' <= now()))
      and (v_extension is null or v_extension <= now())
      and coalesce(v_credit,0) < coalesce(v_fee,0)
    );
  elsif v_role = 'tenant' then
    return not exists (
      select 1
      from public.tenants t
      join public.properties p on p.id = t.property_id
      join public.owner_subscription_accounts osa on osa.owner_id = p.owner_id
      where t.auth_user_id = v_user
        and t.account_status = 'active'
        and coalesce(osa.missing_rent_unit_count,0) = 0
        and (
          osa.status = 'suspended'
          or (osa.next_payment_at + interval '24 hours' <= now())
        )
        and (osa.extension_until is null or osa.extension_until <= now())
        and coalesce(osa.credit_balance,0) < coalesce(osa.next_monthly_fee,0)
    );
  elsif v_role = 'landlord' then
    select count(*)::integer,
      count(*) filter (where
        coalesce(osa.missing_rent_unit_count,0) > 0
        or (
          coalesce(osa.status,'active') <> 'suspended'
          and (
            osa.next_payment_at is null
            or osa.next_payment_at + interval '24 hours' > now()
            or osa.extension_until > now()
          )
        )
        or coalesce(osa.credit_balance,0) >= coalesce(osa.next_monthly_fee,0)
      )::integer
      into v_total, v_unrestricted
    from public.landlords l
    join public.properties p on p.landlord_id = l.id
    left join public.owner_subscription_accounts osa on osa.owner_id = p.owner_id
    where l.auth_user_id = v_user;
    return v_total = 0 or v_unrestricted > 0;
  end if;

  return true;
end;
$$;

revoke all on function public.jumaa_subscription_writes_allowed() from public, anon;
grant execute on function public.jumaa_subscription_writes_allowed() to authenticated, service_role;

do $$
declare
  v_table text;
  v_tables text[] := array[
    'properties','units','tenant_assignments','bookings','booking_requests',
    'rent_charge_records','rent_payment_allocations','rent_payment_records',
    'rent_reminders','payments',
    'maintenance_requests','property_boosts','property_images','property_likes',
    'unit_images','subscriptions','subscription_payments'
  ];
begin
  foreach v_table in array v_tables loop
    execute format('drop policy if exists "JUMAA subscription gate insert" on public.%I', v_table);
    execute format(
      'create policy "JUMAA subscription gate insert" on public.%I as restrictive for insert to authenticated with check (public.jumaa_subscription_writes_allowed())',
      v_table
    );
    execute format('drop policy if exists "JUMAA subscription gate update" on public.%I', v_table);
    execute format(
      'create policy "JUMAA subscription gate update" on public.%I as restrictive for update to authenticated using (public.jumaa_subscription_writes_allowed()) with check (public.jumaa_subscription_writes_allowed())',
      v_table
    );
    execute format('drop policy if exists "JUMAA subscription gate delete" on public.%I', v_table);
    execute format(
      'create policy "JUMAA subscription gate delete" on public.%I as restrictive for delete to authenticated using (public.jumaa_subscription_writes_allowed())',
      v_table
    );
  end loop;
end;
$$;

do $policy$
declare
  v_table text;
  v_tables text[] := array[
    'bookings','booking_requests','rent_charge_records',
    'rent_payment_allocations','rent_payment_records','rent_reminders',
    'payments','maintenance_requests','property_boosts',
    'subscriptions','subscription_payments'
  ];
begin
  foreach v_table in array v_tables loop
    execute format('drop policy if exists "JUMAA subscription gate select" on public.%I', v_table);
    execute format(
      'create policy "JUMAA subscription gate select" on public.%I as restrictive for select to authenticated using (public.jumaa_subscription_writes_allowed())',
      v_table
    );
  end loop;
end;
$policy$;
-- Keep landlords and tenants able to update their own account settings while
-- blocking them from modifying another user's record during a restriction.
drop policy if exists "JUMAA subscription gate landlord insert" on public.landlords;
create policy "JUMAA subscription gate landlord insert"
on public.landlords as restrictive for insert to authenticated
with check (public.jumaa_subscription_writes_allowed());
drop policy if exists "JUMAA subscription gate landlord delete" on public.landlords;
create policy "JUMAA subscription gate landlord delete"
on public.landlords as restrictive for delete to authenticated
using (public.jumaa_subscription_writes_allowed());

drop policy if exists "JUMAA subscription gate tenant insert" on public.tenants;
create policy "JUMAA subscription gate tenant insert"
on public.tenants as restrictive for insert to authenticated
with check (public.jumaa_subscription_writes_allowed());
drop policy if exists "JUMAA subscription gate tenant delete" on public.tenants;
create policy "JUMAA subscription gate tenant delete"
on public.tenants as restrictive for delete to authenticated
using (public.jumaa_subscription_writes_allowed());

drop policy if exists "JUMAA subscription gate landlord update" on public.landlords;
create policy "JUMAA subscription gate landlord update"
on public.landlords as restrictive for update to authenticated
using (
  public.jumaa_subscription_writes_allowed()
  or auth_user_id = (select auth.uid())
)
with check (
  public.jumaa_subscription_writes_allowed()
  or auth_user_id = (select auth.uid())
);

drop policy if exists "JUMAA subscription gate tenant update" on public.tenants;
create policy "JUMAA subscription gate tenant update"
on public.tenants as restrictive for update to authenticated
using (
  public.jumaa_subscription_writes_allowed()
  or auth_user_id = (select auth.uid())
)
with check (
  public.jumaa_subscription_writes_allowed()
  or auth_user_id = (select auth.uid())
);

create or replace function public.grant_jumaa_owner_subscription_extension(
  p_owner_id uuid,
  p_expires_at timestamptz,
  p_reason text,
  p_request_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_admin uuid := auth.uid();
  v_extension_id uuid;
begin
  if v_admin is null or not exists (
    select 1 from public.profiles p
    where p.id = v_admin and lower(coalesce(p.role,'')) = 'jumaa_owner'
  ) then
    raise exception 'Only the JUMAA platform owner can grant temporary access.';
  end if;
  if p_expires_at is null or p_expires_at <= now() then
    raise exception 'The temporary access expiry must be in the future.';
  end if;
  if p_reason is null or length(trim(p_reason)) < 5 then
    raise exception 'Please provide a reason of at least five characters.';
  end if;
  if not exists (
    select 1 from public.profiles p
    where p.id = p_owner_id and p.role = 'owner'
  ) then
    raise exception 'Property owner account not found.';
  end if;
  if not exists (
    select 1 from public.owner_subscription_accounts a where a.owner_id = p_owner_id
  ) then
    raise exception 'The owner subscription account has not been created yet.';
  end if;
  if p_request_id is not null and not exists (
    select 1 from public.owner_requests r
    where r.id = p_request_id and r.owner_id = p_owner_id and r.status = 'pending'
  ) then
    raise exception 'The selected owner request is no longer pending.';
  end if;

  update public.owner_subscription_access_extensions
  set revoked_at = now()
  where owner_id = p_owner_id
    and revoked_at is null
    and expires_at > now();

  insert into public.owner_subscription_access_extensions (
    owner_id, request_id, granted_by, expires_at, reason
  ) values (
    p_owner_id, p_request_id, v_admin, p_expires_at, trim(p_reason)
  ) returning id into v_extension_id;

  update public.owner_subscription_accounts
  set status = 'past_due',
      extension_until = p_expires_at,
      extension_reason = trim(p_reason),
      updated_at = now()
  where owner_id = p_owner_id;

  if p_request_id is not null then
    update public.owner_requests
    set status = 'accepted', reviewed_at = now(), reviewed_by = v_admin
    where id = p_request_id and status = 'pending';
  end if;

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name, action_route
  ) values (
    p_owner_id,
    'JUMAA has granted temporary account access',
    'Your request has been approved. Your account access is temporarily restored until '
      || to_char(p_expires_at at time zone 'Africa/Nairobi', 'DD Mon YYYY HH24:MI')
      || '. Please complete your subscription payment before this time.',
    'subscription_extension_granted',
    false,
    'jumaa',
    'JUMAA',
    'subscription'
  );

  return v_extension_id;
end;
$$;

revoke all on function public.grant_jumaa_owner_subscription_extension(uuid, timestamptz, text, uuid) from public, anon;
grant execute on function public.grant_jumaa_owner_subscription_extension(uuid, timestamptz, text, uuid) to authenticated;

create or replace function public.settle_jumaa_owner_subscription_payment(p_payment_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_payment public.owner_subscription_payments%rowtype;
  v_account public.owner_subscription_accounts%rowtype;
  v_funds numeric(12,2);
  v_original_credit numeric(12,2);
  v_applied numeric(12,2) := 0;
  v_fee numeric(12,2);
  v_due timestamptz;
  v_original_due timestamptz;
  v_payment_applied numeric(12,2);
  v_months integer := 0;
begin
  select * into v_payment
  from public.owner_subscription_payments
  where id = p_payment_id
  for update;
  if not found then raise exception 'Owner subscription payment not found.'; end if;
  if v_payment.status <> 'successful' then
    raise exception 'Only a verified successful payment can be settled.';
  end if;
  if v_payment.settled_at is not null then
    return jsonb_build_object('success', true, 'already_processed', true,
      'credit_balance', (select credit_balance from public.owner_subscription_accounts where owner_id = v_payment.owner_id));
  end if;

  select * into v_account
  from public.owner_subscription_accounts
  where owner_id = v_payment.owner_id
  for update;
  if not found then raise exception 'Owner subscription account not found.'; end if;

  v_original_credit := v_account.credit_balance;
  v_funds := v_original_credit + v_payment.amount;
  -- The next-cycle rate is authoritative for the next renewal, including
  -- payments made early during the current paid period.
  v_fee := v_account.next_monthly_fee;
  v_due := v_account.next_payment_at;
  v_original_due := v_due;

  if v_fee > 0 then
    while v_funds >= v_fee and v_months < 120 loop
      v_funds := v_funds - v_fee;
      v_applied := v_applied + v_fee;
      v_months := v_months + 1;
      v_due := public.jumaa_next_owner_billing_at(v_due, v_account.billing_anchor_day);
      v_fee := v_account.next_monthly_fee;
    end loop;
  end if;

  update public.owner_subscription_accounts
  set credit_balance = v_funds,
      monthly_fee = v_fee,
      next_payment_at = v_due,
      status = case
        when v_months > 0 then 'active'
        when v_account.missing_rent_unit_count > 0 then v_account.status
        when v_due + interval '24 hours' <= now()
             and (extension_until is null or extension_until <= now()) then 'suspended'
        when v_due <= now() then 'past_due'
        else status
      end,
      extension_until = case when v_months > 0 then null else extension_until end,
      extension_reason = case when v_months > 0 then null else extension_reason end,
      suspended_at = case when v_months > 0 then null else suspended_at end,
      suspension_notified_at = case when v_months > 0 then null else suspension_notified_at end,
      outstanding_balance = greatest(v_fee - v_funds, 0),
      updated_at = now()
  where owner_id = v_payment.owner_id;

  v_payment_applied := greatest(
    v_payment.amount - greatest(v_funds - v_original_credit, 0),
    0
  );

  if v_months > 0 then
    update public.owner_subscription_access_extensions
    set revoked_at = now()
    where owner_id = v_payment.owner_id
      and revoked_at is null
      and expires_at > now();
  end if;

  update public.owner_subscription_payments
  set amount_applied = v_payment_applied,
      credit_generated = greatest(v_funds - v_original_credit, 0),
      settled_at = now()
  where id = v_payment.id;

  insert into public.owner_subscription_ledger (
    owner_id, payment_id, entry_type, amount, amount_applied,
    credit_balance_after, next_payment_at_after, description
  ) values (
    v_payment.owner_id, v_payment.id, 'payment_received',
    v_payment.amount, v_payment_applied, v_funds, v_due,
    'Verified Paystack payment received. Any unused amount remains in the owner subscription credit balance.'
  );

  if v_applied > 0 then
    insert into public.owner_subscription_ledger (
      owner_id, payment_id, entry_type, amount, amount_applied,
      credit_balance_after, next_payment_at_after, description
    ) values (
      v_payment.owner_id, v_payment.id, 'subscription_applied',
      -v_applied, v_applied, v_funds, v_due,
      'Subscription fees funded from the combination of existing account credit and this verified payment.'
    );
    update public.owner_subscription_reminder_events
    set status = 'cancelled', locked_at = null
    where owner_id = v_payment.owner_id
      and status in ('pending','failed')
      and (
        (due_at = v_original_due and event_type <> 'extension_ending')
        or event_type = 'extension_ending'
      );
  end if;

  insert into public.notifications (
    user_id, title, message, type, is_read, sender_type, sender_name, action_route
  ) values (
    v_payment.owner_id,
    'JUMAA subscription payment received',
    'We received KSh ' || to_char(v_payment.amount, 'FM999,999,999,990.00')
      || '. Amount applied to subscription: KSh ' || to_char(v_applied, 'FM999,999,999,990.00')
      || '. Your remaining subscription credit is KSh ' || to_char(v_funds, 'FM999,999,999,990.00')
      || '. Your next scheduled payment date is '
      || to_char(v_due at time zone 'Africa/Nairobi', 'DD Mon YYYY') || '.',
    'subscription_payment_success',
    false,
    'jumaa',
    'JUMAA',
    'subscription'
  );

  return jsonb_build_object(
    'success', true,
    'already_processed', false,
    'owner_id', v_payment.owner_id,
    'payment_amount', v_payment.amount,
    'amount_applied', v_applied,
    'credit_balance', v_funds,
    'months_funded', v_months,
    'next_payment_at', v_due,
    'next_monthly_fee', v_fee
  );
end;
$$;

revoke all on function public.settle_jumaa_owner_subscription_payment(uuid) from public, anon, authenticated;
grant execute on function public.settle_jumaa_owner_subscription_payment(uuid) to service_role;

create or replace function public.run_jumaa_owner_subscription_maintenance()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  r record;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_inserted integer := 0;
  v_event_type text;
begin
  perform public.enforce_jumaa_owner_subscription_suspensions();

  for r in
    select owner_id, next_payment_at, extension_until
    from public.owner_subscription_accounts
    where status <> 'cancelled'
      and missing_rent_unit_count = 0
  loop
    if r.extension_until is not null and r.extension_until > now()
       and r.extension_until <= now() + interval '24 hours' then
      v_event_type := 'extension_ending';
      insert into public.owner_subscription_reminder_events(owner_id,due_at,event_type)
      values (r.owner_id,r.extension_until,v_event_type)
      on conflict (owner_id,due_at,event_type) do nothing;
      if found then v_inserted := v_inserted + 1; end if;
    end if;

    if r.next_payment_at is null then continue; end if;
    if (r.next_payment_at at time zone 'Africa/Nairobi')::date - v_today = 7 then
      v_event_type := 'seven_days';
    elsif (r.next_payment_at at time zone 'Africa/Nairobi')::date - v_today = 3 then
      v_event_type := 'three_days';
    elsif (r.next_payment_at at time zone 'Africa/Nairobi')::date - v_today = 1 then
      v_event_type := 'one_day';
    elsif (r.next_payment_at at time zone 'Africa/Nairobi')::date = v_today then
      v_event_type := 'due_now';
    elsif r.next_payment_at + interval '24 hours' <= now() then
      v_event_type := 'overdue_24h';
    else
      continue;
    end if;

    insert into public.owner_subscription_reminder_events(owner_id,due_at,event_type)
    values (r.owner_id, case when v_event_type = 'extension_ending' then r.extension_until else r.next_payment_at end, v_event_type)
    on conflict (owner_id,due_at,event_type) do nothing;
    if found then v_inserted := v_inserted + 1; end if;
  end loop;

  return v_inserted;
end;
$$;

revoke all on function public.run_jumaa_owner_subscription_maintenance() from public, anon, authenticated;
grant execute on function public.run_jumaa_owner_subscription_maintenance() to service_role;

create or replace function public.claim_jumaa_owner_subscription_reminder(p_event_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' then
    raise exception 'This operation is restricted to the reminder service.';
  end if;

  update public.owner_subscription_reminder_events
  set status = 'processing', locked_at = now(), attempts = attempts + 1, last_error = null
  where id = p_event_id
    and (status in ('pending','failed')
      or (status = 'processing' and locked_at < now() - interval '15 minutes'));
  return found;
end;
$$;

revoke all on function public.claim_jumaa_owner_subscription_reminder(uuid) from public, anon, authenticated;
grant execute on function public.claim_jumaa_owner_subscription_reminder(uuid) to service_role;

-- Create the minute-level suspension worker when pg_cron is available.
-- The access RPC also enforces the same rule at login/navigation, so a missing
-- scheduler cannot grant an overdue account continued full access.
do $$
begin
  begin
    if not exists (select 1 from pg_extension where extname = 'pg_cron') then
      execute 'create extension if not exists pg_cron';
    end if;
  exception when others then
    raise notice 'pg_cron could not be enabled automatically: %', sqlerrm;
  end;

  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and to_regclass('cron.job') is not null then
    perform cron.unschedule(jobid) from cron.job
    where jobname = 'jumaa-owner-subscription-maintenance';
    perform cron.schedule(
      'jumaa-owner-subscription-maintenance',
      '* * * * *',
      'select public.run_jumaa_owner_subscription_maintenance();'
    );
  else
    raise notice 'Schedule run_jumaa_owner_subscription_maintenance() every minute before production launch.';
  end if;
end;
$$;
commit;
