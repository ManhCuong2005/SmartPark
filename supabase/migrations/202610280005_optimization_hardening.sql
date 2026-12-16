-- Migration 005: Performance indexes, InitPlan RLS hardening, deadlock-safe locking,
-- bounded snapshots, no-show cleanup decoupling, and schema integrity improvements.
begin;
set local search_path = public, extensions;

-- 1. Missing hot-path, FK, and RLS indexes
create index if not exists notifications_user_created on public.notifications(user_id, created_at desc);
create index if not exists notifications_user_unread on public.notifications(user_id) where not read;
create index if not exists bookings_vehicle_id on public.bookings(vehicle_id);
create index if not exists bookings_lot_created on public.bookings(lot_id, created_at desc);
create index if not exists bookings_confirmed_starts_at on public.bookings(starts_at) where status = 'confirmed';
create index if not exists bookings_lot_confirmed_starts_at on public.bookings(lot_id, starts_at) where status = 'confirmed';
create index if not exists bookings_slot_active_range on public.bookings(slot_id, starts_at, ends_at) where status in ('confirmed', 'parked');
create index if not exists lot_staff_user_active on public.lot_staff(user_id, lot_id) where active;
create index if not exists lot_staff_user_id on public.lot_staff(user_id);
create index if not exists parking_lots_owner_id on public.parking_lots(owner_id);
create index if not exists profiles_lower_email on public.profiles(lower(email));
create index if not exists payments_paid_at on public.payments(paid_at desc);
create index if not exists payments_received_by on public.payments(received_by);
create index if not exists incident_reports_booking_id on public.incident_reports(booking_id) where booking_id is not null;
create index if not exists incident_reports_reporter_id on public.incident_reports(reporter_id);
create index if not exists incident_reports_lot_open on public.incident_reports(lot_id, created_at desc) where status <> 'resolved';
create index if not exists operation_receipts_created_at on public.operation_receipts(created_at);

-- 2. Prevent 32-bit integer overflow on parking fees and sync auth email updates
alter table public.bookings alter column amount type bigint;
alter table public.payments alter column amount type bigint;

create or replace function public.handle_user_email_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.email is distinct from old.email then
    update public.profiles set email = coalesce(new.email, '') where id = new.id;
  end if;
  return new;
end $$;

drop trigger if exists smartpark_user_email_sync on auth.users;
create trigger smartpark_user_email_sync
  after update of email on auth.users
  for each row execute function public.handle_user_email_update();

-- 3. InitPlan-friendly RLS helper functions (evaluated once per statement instead of per row)
create or replace function public.owned_lot_ids() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(id), '{}'::uuid[])
  from public.parking_lots
  where owner_id = (select auth.uid())
$$;

create or replace function public.worked_lot_ids() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(lot_id), '{}'::uuid[])
  from (
    select id as lot_id from public.parking_lots where owner_id = (select auth.uid())
    union
    select lot_id from public.lot_staff where user_id = (select auth.uid()) and active
  ) t
$$;

create or replace function public.owns_lot(p_lot uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(
    select 1 from public.parking_lots where id = p_lot and owner_id = (select auth.uid())
  )
$$;

create or replace function public.works_lot(p_lot uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(
    select 1 from public.parking_lots where id = p_lot and owner_id = (select auth.uid())
  ) or exists(
    select 1 from public.lot_staff where lot_id = p_lot and user_id = (select auth.uid()) and active
  )
$$;

-- 4. Rewrite RLS policies using (select auth.uid()) + InitPlan lot ID arrays
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated using (
  id = (select auth.uid())
  or (
    cardinality((select public.owned_lot_ids())) > 0
    and exists (
      select 1 from public.lot_staff s
      where s.user_id = profiles.id and s.lot_id = any((select public.owned_lot_ids())::uuid[])
    )
  )
  or (
    cardinality((select public.worked_lot_ids())) > 0
    and exists (
      select 1 from public.bookings b
      where b.customer_id = profiles.id and b.lot_id = any((select public.worked_lot_ids())::uuid[])
    )
  )
);

drop policy if exists lots_read on public.parking_lots;
create policy lots_read on public.parking_lots for select to authenticated using (
  enabled or id = any((select public.worked_lot_ids())::uuid[])
);

drop policy if exists slots_read on public.parking_slots;
create policy slots_read on public.parking_slots for select to authenticated using (
  lot_id = any((select public.worked_lot_ids())::uuid[])
  or exists (select 1 from public.parking_lots l where l.id = lot_id and l.enabled)
);

drop policy if exists staff_read on public.lot_staff;
create policy staff_read on public.lot_staff for select to authenticated using (
  user_id = (select auth.uid()) or lot_id = any((select public.owned_lot_ids())::uuid[])
);

drop policy if exists vehicles_read on public.vehicles;
create policy vehicles_read on public.vehicles for select to authenticated using (
  user_id = (select auth.uid())
  or (
    cardinality((select public.worked_lot_ids())) > 0
    and exists (
      select 1 from public.bookings b
      where b.vehicle_id = vehicles.id and b.lot_id = any((select public.worked_lot_ids())::uuid[])
    )
  )
);

drop policy if exists bookings_read on public.bookings;
create policy bookings_read on public.bookings for select to authenticated using (
  customer_id = (select auth.uid()) or lot_id = any((select public.worked_lot_ids())::uuid[])
);

drop policy if exists events_read on public.parking_events;
create policy events_read on public.parking_events for select to authenticated using (
  exists (
    select 1 from public.bookings b
    where b.id = booking_id
      and (b.customer_id = (select auth.uid()) or b.lot_id = any((select public.worked_lot_ids())::uuid[]))
  )
);

drop policy if exists payments_read on public.payments;
create policy payments_read on public.payments for select to authenticated using (
  exists (
    select 1 from public.bookings b
    where b.id = booking_id
      and (b.customer_id = (select auth.uid()) or b.lot_id = any((select public.owned_lot_ids())::uuid[]))
  )
);

drop policy if exists notifications_read on public.notifications;
create policy notifications_read on public.notifications for select to authenticated using (
  user_id = (select auth.uid())
);

drop policy if exists favorites_read on public.favorites;
create policy favorites_read on public.favorites for select to authenticated using (
  user_id = (select auth.uid())
);

drop policy if exists incident_reports_read on public.incident_reports;
create policy incident_reports_read on public.incident_reports for select to authenticated using (
  lot_id = any((select public.worked_lot_ids())::uuid[])
);

drop policy if exists evidence_own_insert on storage.objects;
create policy evidence_own_insert on storage.objects for insert to authenticated with check (
  bucket_id = 'parking-evidence' and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists evidence_own_read on storage.objects;
create policy evidence_own_read on storage.objects for select to authenticated using (
  bucket_id = 'parking-evidence' and (storage.foldername(name))[1] = (select auth.uid())::text
);

-- 5. Reduce trigger fan-out: only bump slot revision when slot/status/interval actually changes
drop trigger if exists smartpark_slot_availability on public.bookings;
create trigger smartpark_slot_availability
  after insert on public.bookings
  for each row execute function public.signal_slot_availability();

drop trigger if exists smartpark_slot_availability_update on public.bookings;
create trigger smartpark_slot_availability_update
  after update on public.bookings
  for each row
  when (
    old.slot_id is distinct from new.slot_id
    or old.status is distinct from new.status
    or old.starts_at is distinct from new.starts_at
    or old.ends_at is distinct from new.ends_at
  )
  execute function public.signal_slot_availability();

-- 6. Hardened, sargable, deadlock-safe cancel_no_shows (for pg_cron or authorized staff/owner)
create or replace function public.cancel_no_shows(p_lot_id uuid default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  v_count integer := 0;
begin
  -- When invoked by an authenticated JWT caller, require lot scope and lot permission.
  if actor is not null then
    if p_lot_id is null or not public.works_lot(p_lot_id) then
      raise exception 'FORBIDDEN' using errcode = '42501';
    end if;
  end if;

  with overdue as (
    select b.id
    from public.bookings b
    where b.status = 'confirmed'
      and b.starts_at <= now() - interval '1 hour'
      and (p_lot_id is null or b.lot_id = p_lot_id)
    order by b.slot_id, b.id
    for update skip locked
  )
  update public.bookings b
  set status = 'cancelled', version = b.version + 1
  from overdue o
  where b.id = o.id;

  get diagnostics v_count = row_count;
  return v_count;
end $$;

-- 7. Set-based CTE slot_availability & current_slots (eliminates correlated EXISTS per slot)
create or replace function public.slot_availability(p_lot_id uuid, p_start timestamptz, p_end timestamptz)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED' using errcode = '42501'; end if;
  if p_end <= p_start or p_end - p_start > interval '7 days' then raise exception 'INVALID_TIME'; end if;
  if not exists(
    select 1 from public.parking_lots where id = p_lot_id and (enabled or id = any(public.worked_lot_ids()))
  ) then
    raise exception 'LOT_UNAVAILABLE';
  end if;

  return coalesce((
    with busy_slots as (
      select distinct b.slot_id
      from public.bookings b
      where b.lot_id = p_lot_id
        and b.status in ('confirmed', 'parked')
        and (
          (b.status = 'confirmed'
            and b.starts_at > now() - interval '1 hour'
            and tstzrange(b.starts_at, b.ends_at, '[)') && tstzrange(p_start, p_end, '[)'))
          or
          (b.status = 'parked'
            and tstzrange(b.starts_at, greatest(b.ends_at, now()), '[)') && tstzrange(p_start, p_end, '[)'))
        )
    )
    select jsonb_agg(
      jsonb_build_object(
        'id', s.id,
        'code', s.code,
        'lot_id', s.lot_id,
        'enabled', s.enabled,
        'occupied', (not s.enabled) or (bs.slot_id is not null)
      )
      order by s.code
    )
    from public.parking_slots s
    left join busy_slots bs on bs.slot_id = s.id
    where s.lot_id = p_lot_id
  ), '[]'::jsonb);
end $$;

create or replace function public.current_slots() returns jsonb
language sql stable security definer set search_path = '' as $$
  with visible_lots as (
    select l.id
    from public.parking_lots l
    where (select auth.uid()) is not null
      and (l.enabled or l.id = any((select public.worked_lot_ids())::uuid[]))
  ),
  busy_slots as (
    select distinct b.slot_id
    from public.bookings b
    join visible_lots vl on vl.id = b.lot_id
    where b.status = 'parked'
       or (
         b.status = 'confirmed'
         and b.starts_at <= now()
         and b.starts_at > now() - interval '1 hour'
         and b.ends_at > now()
       )
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', s.id,
        'lot_id', s.lot_id,
        'code', s.code,
        'enabled', s.enabled,
        'occupied', (not s.enabled) or (bs.slot_id is not null)
      )
      order by s.code
    ),
    '[]'::jsonb
  )
  from public.parking_slots s
  join visible_lots vl on vl.id = s.lot_id
  left join busy_slots bs on bs.slot_id = s.id
$$;

-- 8. Bounded park_snapshot() so historical growth cannot OOM or timeout Postgres/clients
create or replace function public.park_snapshot() returns jsonb
language sql stable security invoker set search_path = '' as $$
select jsonb_build_object(
  'profiles', coalesce((select jsonb_agg(to_jsonb(t)) from public.profiles t), '[]'::jsonb),
  'lots', coalesce((select jsonb_agg(to_jsonb(t)) from public.parking_lots t), '[]'::jsonb),
  'slots', public.current_slots(),
  'memberships', coalesce((select jsonb_agg(to_jsonb(t)) from public.lot_staff t), '[]'::jsonb),
  'vehicles', coalesce((select jsonb_agg(to_jsonb(t)) from public.vehicles t where not deleted), '[]'::jsonb),
  'bookings', coalesce((
    select jsonb_agg(to_jsonb(t) order by t.created_at desc)
    from (
      (select * from public.bookings where status in ('confirmed', 'parked'))
      union all
      (select * from public.bookings where status not in ('confirmed', 'parked') order by created_at desc limit 500)
    ) t
  ), '[]'::jsonb),
  'payments', coalesce((
    select jsonb_agg(to_jsonb(t) order by t.paid_at desc)
    from (select * from public.payments order by paid_at desc limit 500) t
  ), '[]'::jsonb),
  'notifications', coalesce((
    select jsonb_agg(to_jsonb(t) order by t.created_at desc)
    from (select * from public.notifications order by created_at desc limit 100) t
  ), '[]'::jsonb),
  'favorites', coalesce((select jsonb_agg(to_jsonb(t)) from public.favorites t), '[]'::jsonb),
  'incidents', coalesce((
    select jsonb_agg(to_jsonb(t) order by t.created_at desc)
    from (
      (select * from public.incident_reports where status <> 'resolved')
      union all
      (select * from public.incident_reports where status = 'resolved' order by created_at desc limit 200)
    ) t
  ), '[]'::jsonb),
  'server_time', now()
)
$$;

-- 9. Optimized apply_operation:
--    - No global cancel_no_shows() on every write; cleans only expired no-shows on the locked slot during booking.create
--    - Consistent lock hierarchy: always lock parking_slots BEFORE bookings (prevents deadlocks)
--    - Late check-in checks full [b.starts_at, new_end) range for both slot and vehicle
--    - notifications.read updates only unread rows (AND NOT read)
--    - vehicle.save default reset uses partial index (AND NOT deleted)
create or replace function public.apply_operation(p_operation_id uuid, p_kind text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  previous public.operation_receipts;
  result jsonb;
  b public.bookings;
  v public.vehicles;
  s public.parking_slots;
  l public.parking_lots;
  item_id uuid;
  target_slot_id uuid;
  observed timestamptz;
  rate integer;
  minutes bigint;
  fee bigint;
  new_end timestamptz;
begin
  if actor is null then raise exception 'AUTH_REQUIRED' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(actor::text || p_operation_id::text, 0));
  select * into previous from public.operation_receipts where actor_id = actor and operation_id = p_operation_id;
  if found then
    if previous.kind <> p_kind or previous.payload <> p_payload then raise exception 'OPERATION_ID_REUSED'; end if;
    return previous.result;
  end if;

  if p_kind = 'booking.create' then
    item_id := (p_payload->>'id')::uuid;
    select * into v from public.vehicles where id = (p_payload->>'vehicle_id')::uuid and user_id = actor and not deleted;
    if not found then raise exception 'VEHICLE_NOT_FOUND'; end if;
    select * into s from public.parking_slots where id = (p_payload->>'slot_id')::uuid for update;
    if not found or not s.enabled then raise exception 'SLOT_UNAVAILABLE'; end if;
    select * into l from public.parking_lots where id = s.lot_id;
    if not l.enabled then raise exception 'LOT_UNAVAILABLE'; end if;
    if (p_payload->>'starts_at')::timestamptz < now() - interval '5 minutes'
      or (p_payload->>'ends_at')::timestamptz <= (p_payload->>'starts_at')::timestamptz
      or (p_payload->>'ends_at')::timestamptz - (p_payload->>'starts_at')::timestamptz > interval '7 days'
    then
      raise exception 'INVALID_TIME';
    end if;

    -- Clean up expired no-shows only on this already-locked slot (zero global scan, zero lock-order inversion).
    update public.bookings
    set status = 'cancelled', version = version + 1
    where slot_id = s.id
      and status = 'confirmed'
      and starts_at <= now() - interval '1 hour';

    if exists (
      select 1 from public.bookings cur
      where cur.slot_id = s.id and cur.status = 'parked'
        and tstzrange(cur.starts_at, greatest(cur.ends_at, now()), '[)')
            && tstzrange((p_payload->>'starts_at')::timestamptz, (p_payload->>'ends_at')::timestamptz, '[)')
    ) then
      raise exception 'SLOT_UNAVAILABLE';
    end if;

    rate := case when v.kind = 'motorcycle' then l.motorcycle_rate else l.car_rate end;
    insert into public.bookings(id, customer_id, vehicle_id, lot_id, slot_id, plate, starts_at, ends_at, hourly_rate, free_minutes)
    values(
      item_id, actor, v.id, l.id, s.id, v.plate,
      (p_payload->>'starts_at')::timestamptz,
      (p_payload->>'ends_at')::timestamptz,
      rate, l.free_minutes
    )
    returning * into b;
    insert into public.notifications(user_id, title, body)
    values(actor, 'Đặt chỗ thành công', l.name || ' · ' || s.code);
    result := to_jsonb(b);

  elsif p_kind in ('booking.cancel', 'staff.check_in', 'staff.check_out') then
    -- Canonical lock order: lock parking_slots BEFORE bookings to prevent deadlocks with booking.create.
    select slot_id into target_slot_id from public.bookings where id = (p_payload->>'booking_id')::uuid;
    if not found then raise exception 'TICKET_NOT_FOUND'; end if;
    perform 1 from public.parking_slots where id = target_slot_id for update;
    select * into b from public.bookings where id = (p_payload->>'booking_id')::uuid for update;
    if not found then raise exception 'TICKET_NOT_FOUND'; end if;

    if p_kind = 'booking.cancel' then
      if b.customer_id <> actor
        and not public.owns_lot(b.lot_id)
        and not (public.works_lot(b.lot_id) and now() >= b.starts_at + interval '1 hour')
      then
        raise exception 'FORBIDDEN' using errcode = '42501';
      end if;
    else
      if not public.works_lot(b.lot_id) then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
      if p_payload->>'qr_token' is distinct from b.qr_token then raise exception 'INVALID_QR'; end if;
    end if;

    if b.version is distinct from (p_payload->>'expected_version')::integer then raise exception 'VERSION_CONFLICT'; end if;

    if p_kind = 'booking.cancel' then
      if b.status <> 'confirmed' or (b.customer_id = actor and now() >= b.starts_at) then
        raise exception 'INVALID_STATE';
      end if;
      update public.bookings set status = 'cancelled', version = version + 1 where id = b.id returning * into b;
    else
      observed := (p_payload->>'occurred_at')::timestamptz;
      if observed is null or observed > now() + interval '5 minutes' or observed < now() - interval '24 hours' then
        raise exception 'CLOCK_REVIEW_REQUIRED';
      end if;
      if regexp_replace(upper(p_payload->>'plate'), '[^A-Z0-9]', '', 'g') is distinct from b.plate then
        raise exception 'PLATE_MISMATCH';
      end if;

      if p_kind = 'staff.check_in' then
        if b.status <> 'confirmed' or observed < b.starts_at - interval '15 minutes' or observed > b.starts_at + interval '1 hour' then
          raise exception 'INVALID_STATE';
        end if;
        if not exists(select 1 from public.parking_slots where id = b.slot_id and enabled) then
          raise exception 'SLOT_UNAVAILABLE';
        end if;
        if observed >= b.ends_at then
          new_end := observed + interval '1 hour';
          -- Check the full extended range [b.starts_at, new_end) against both slot and vehicle exclusion rules.
          if exists(
            select 1 from public.bookings other
            where other.id <> b.id
              and (other.slot_id = b.slot_id or other.vehicle_id = b.vehicle_id)
              and other.status in ('confirmed', 'parked')
              and tstzrange(other.starts_at, other.ends_at, '[)') && tstzrange(b.starts_at, new_end, '[)')
          ) then
            raise exception 'SLOT_UNAVAILABLE';
          end if;
          update public.bookings set status = 'parked', checked_in_at = observed, ends_at = new_end, version = version + 1 where id = b.id returning * into b;
        else
          update public.bookings set status = 'parked', checked_in_at = observed, version = version + 1 where id = b.id returning * into b;
        end if;
      else
        if b.status <> 'parked' or observed < b.checked_in_at then raise exception 'INVALID_STATE'; end if;
        minutes := ceil(extract(epoch from (observed - b.checked_in_at)) / 60)::bigint;
        fee := case when minutes <= b.free_minutes then 0 else ceil(minutes / 60.0)::bigint * b.hourly_rate end;
        update public.bookings set status = 'completed', checked_out_at = observed, amount = fee, version = version + 1 where id = b.id returning * into b;
        insert into public.payments(booking_id, amount, received_by, paid_at) values(b.id, fee, actor, observed);
      end if;
      insert into public.parking_events(id, booking_id, actor_id, kind, plate, occurred_at)
      values(p_operation_id, b.id, actor, substring(p_kind from 7), b.plate, observed);
    end if;

    insert into public.notifications(user_id, title, body)
    values(
      b.customer_id,
      case b.status when 'cancelled' then 'Đã hủy đặt chỗ' when 'parked' then 'Xe đã vào bãi' else 'Xe đã ra bãi' end,
      b.plate
    );
    result := to_jsonb(b);

  elsif p_kind = 'vehicle.save' then
    item_id := (p_payload->>'id')::uuid;
    perform pg_advisory_xact_lock(hashtextextended(actor::text, 1));
    select * into v from public.vehicles where id = item_id for update;
    if found and v.user_id <> actor then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
    if found and v.version is distinct from (p_payload->>'expected_version')::integer then raise exception 'VERSION_CONFLICT'; end if;
    if found and exists(select 1 from public.bookings where vehicle_id = v.id and status in ('confirmed', 'parked'))
      and (v.plate <> p_payload->>'plate' or v.kind <> p_payload->>'kind' or coalesce((p_payload->>'deleted')::boolean, false))
    then
      raise exception 'VEHICLE_IN_USE';
    end if;
    if coalesce((p_payload->>'is_default')::boolean, false) then
      update public.vehicles
      set is_default = false, version = version + 1
      where user_id = actor and is_default and not deleted and id <> item_id;
    end if;
    insert into public.vehicles(id, user_id, label, plate, kind, is_default, deleted)
    values(
      item_id, actor, p_payload->>'label', p_payload->>'plate', p_payload->>'kind',
      coalesce((p_payload->>'is_default')::boolean, false),
      coalesce((p_payload->>'deleted')::boolean, false)
    )
    on conflict(id) do update set
      label = excluded.label,
      plate = excluded.plate,
      kind = excluded.kind,
      is_default = excluded.is_default,
      deleted = excluded.deleted,
      version = vehicles.version + 1
    returning * into v;
    result := to_jsonb(v);

  elsif p_kind = 'favorite.set' then
    if not exists(select 1 from public.parking_lots where id = (p_payload->>'lot_id')::uuid and enabled) then
      raise exception 'LOT_UNAVAILABLE';
    end if;
    if (p_payload->>'enabled')::boolean then
      insert into public.favorites(user_id, lot_id) values(actor, (p_payload->>'lot_id')::uuid) on conflict do nothing;
    else
      delete from public.favorites where user_id = actor and lot_id = (p_payload->>'lot_id')::uuid;
    end if;
    result := jsonb_build_object('ok', true);

  elsif p_kind = 'profile.update' then
    if length(trim(coalesce(p_payload->>'name', ''))) = 0 then raise exception 'INVALID_NAME'; end if;
    update public.profiles
    set name = left(trim(p_payload->>'name'), 100), phone = left(coalesce(p_payload->>'phone', ''), 30)
    where id = actor;
    result := jsonb_build_object('ok', true);

  elsif p_kind = 'notifications.read' then
    update public.notifications set read = true where user_id = actor and not read;
    result := jsonb_build_object('ok', true);

  else
    raise exception 'UNKNOWN_OPERATION';
  end if;

  insert into public.operation_receipts(actor_id, operation_id, kind, payload, result)
  values(actor, p_operation_id, p_kind, p_payload, result);
  return result;
end $$;

-- 10. Set-based manage_lot, guarded manage_staff, consistent report_incident, and receipt pruning helper
create or replace function public.manage_lot(
  p_id uuid, p_name text, p_area text, p_enabled boolean, p_capacity integer,
  p_latitude double precision default null, p_longitude double precision default null, p_expected_version integer default 0
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  l public.parking_lots;
  current_count integer;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles where id = auth.uid() and role = 'owner') then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  if p_capacity not between 1 and 500 then raise exception 'INVALID_CAPACITY'; end if;
  select * into l from public.parking_lots where id = p_id for update;
  if found then
    if l.owner_id <> auth.uid() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
    if l.version is distinct from p_expected_version then raise exception 'VERSION_CONFLICT'; end if;
    select count(*) into current_count from public.parking_slots where lot_id = p_id;
    if p_capacity < current_count then raise exception 'USE_SLOT_MANAGEMENT_TO_DISABLE'; end if;
    update public.parking_lots
    set name = p_name, area = p_area, enabled = p_enabled, latitude = p_latitude, longitude = p_longitude, version = version + 1
    where id = p_id;
  else
    insert into public.parking_lots(id, owner_id, name, area, enabled, latitude, longitude)
    values(p_id, auth.uid(), p_name, p_area, p_enabled, p_latitude, p_longitude);
    current_count := 0;
  end if;
  if p_capacity > current_count then
    insert into public.parking_slots(lot_id, code)
    select p_id, 'A' || lpad(g::text, 3, '0')
    from generate_series(current_count + 1, p_capacity) as g;
  end if;
  return p_id;
end $$;

create or replace function public.manage_staff(p_lot_id uuid, p_email text, p_shift text, p_active boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare person uuid;
begin
  if not public.owns_lot(p_lot_id) then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  select id into person from public.profiles where lower(email) = lower(trim(p_email));
  if person is null then raise exception 'USER_MUST_REGISTER_FIRST'; end if;
  insert into public.lot_staff(lot_id, user_id, shift, active) values(p_lot_id, person, p_shift, p_active)
  on conflict(lot_id, user_id) do update set shift = excluded.shift, active = excluded.active;
  if p_active then
    update public.profiles set role = 'staff' where id = person and role = 'customer';
  end if;
end $$;

create or replace function public.report_incident(p_lot_id uuid, p_booking_id uuid, p_category text, p_description text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare actor uuid := auth.uid(); result public.incident_reports;
begin
  if actor is null then raise exception 'AUTH_REQUIRED' using errcode = '42501'; end if;
  if not public.works_lot(p_lot_id) then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_category not in ('wrong_slot', 'ticket_mismatch', 'vehicle_damage', 'equipment', 'safety', 'other')
    or length(trim(coalesce(p_description, ''))) not between 3 and 2000
  then
    raise exception 'INVALID_REPORT';
  end if;
  if p_booking_id is not null and not exists(select 1 from public.bookings where id = p_booking_id and lot_id = p_lot_id) then
    raise exception 'TICKET_NOT_FOUND';
  end if;
  insert into public.incident_reports(lot_id, reporter_id, booking_id, category, description)
  values(p_lot_id, actor, p_booking_id, p_category, trim(p_description))
  returning * into result;
  return to_jsonb(result);
end $$;

create or replace function public.prune_old_receipts(p_older_than interval default interval '30 days')
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  delete from public.operation_receipts where created_at < now() - p_older_than;
  get diagnostics v_count = row_count;
  return v_count;
end $$;

-- 11. Tighten function execute privileges (revoke public/anon everywhere)
revoke execute on function public.handle_user_email_update() from public, anon, authenticated;
revoke execute on function public.prune_old_receipts(interval) from public, anon, authenticated;
revoke execute on function public.cancel_no_shows(uuid) from public, anon;
revoke execute on function public.owned_lot_ids(), public.worked_lot_ids() from public, anon;
grant execute on function public.owned_lot_ids(), public.worked_lot_ids(), public.cancel_no_shows(uuid) to authenticated;

commit;
