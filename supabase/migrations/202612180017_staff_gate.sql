-- Staffed gate. Guest plates never become vehicles or wallet owners.
begin;
create table public.gate_staff (
  user_id uuid not null references public.profiles(id) on delete cascade,
  lot_id uuid not null references public.parking_lots(id) on delete cascade,
  primary key(user_id,lot_id)
);
alter table public.gate_staff enable row level security;
revoke all on public.gate_staff from public,anon,authenticated;
grant select on public.gate_staff to authenticated;
create policy own_assignments on public.gate_staff for select to authenticated using(user_id=auth.uid());

create or replace function public.works_lot(p_lot uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select (public.is_admin() and public.owns_lot(p_lot)) or exists(
   select 1 from public.gate_staff where user_id=auth.uid() and lot_id=p_lot)
$$;

-- An assignment grants gate operations, not access to customer lists or payments.
alter policy bookings_read on public.bookings using(customer_id=auth.uid() or public.owns_lot(lot_id));
alter policy vehicles_read on public.vehicles using(user_id=auth.uid() or exists(
  select 1 from public.bookings b where b.vehicle_id=vehicles.id and public.owns_lot(b.lot_id)));
alter policy payments_read on public.payments using(exists(
  select 1 from public.bookings b where b.id=booking_id and (b.customer_id=auth.uid() or public.owns_lot(b.lot_id))));

create or replace function public.park_snapshot_rows() returns jsonb language sql volatile security invoker set search_path='' as $$
 select public.snapshot_capacity_rows() || jsonb_build_object(
  'gate_staff',coalesce((select jsonb_agg(to_jsonb(g)) from public.gate_staff g where g.user_id=auth.uid()),'[]'::jsonb),
  'reports',coalesce((select jsonb_agg(to_jsonb(r) order by created_at desc) from public.parking_reports r),'[]'::jsonb),
  'report_events',coalesce((select jsonb_agg(to_jsonb(e) order by created_at) from public.report_events e),'[]'::jsonb))
$$;

create table public.gate_visits (
  id uuid primary key default gen_random_uuid(),
  lot_id uuid not null references public.parking_lots(id),
  plate text not null check(plate ~ '^[0-9]{2}[A-Z]{1,2}[0-9]{4,6}$'),
  vehicle_kind text not null check(vehicle_kind in ('car','motorcycle')),
  hourly_rate integer not null check(hourly_rate>=0),
  checked_in_at timestamptz not null default now(),
  admitted_by uuid not null references public.profiles(id),
  checked_out_at timestamptz,
  collected_by uuid references public.profiles(id),
  cash_amount integer check(cash_amount>=0),
  check(checked_out_at>=checked_in_at),
  check(num_nonnulls(checked_out_at,collected_by,cash_amount) in (0,3))
);
create unique index gate_one_visit on public.gate_visits(plate) where checked_out_at is null;
create index gate_occupancy on public.gate_visits(lot_id,vehicle_kind) where checked_out_at is null;
alter table public.gate_visits enable row level security;
revoke all on public.gate_visits from public,anon,authenticated;
grant select on public.gate_visits to authenticated;
create policy owner_visits on public.gate_visits for select to authenticated using(public.owns_lot(lot_id));
create trigger gate_capacity after insert or update or delete on public.gate_visits
 for each row execute function smartpark_private.signal_capacity();

-- A walk-in has no promised departure. Count it until its actual exit.
alter function smartpark_private.capacity_used(uuid,text,timestamptz,timestamptz,uuid) rename to booked_capacity_used;
create function smartpark_private.capacity_used(p_lot uuid,p_kind text,p_start timestamptz,p_end timestamptz,p_exclude uuid default null)
returns integer language sql stable set search_path='' as $$
 select smartpark_private.booked_capacity_used(p_lot,p_kind,p_start,p_end,p_exclude)
  + (select count(*)::integer from public.gate_visits where lot_id=p_lot and vehicle_kind=p_kind and checked_out_at is null)
$$;
alter function smartpark_private.plate_busy(text,timestamptz,timestamptz,uuid) rename to booked_plate_busy;
create function smartpark_private.plate_busy(p_plate text,p_start timestamptz,p_end timestamptz,p_exclude uuid default null)
returns boolean language sql stable set search_path='' as $$
 select smartpark_private.booked_plate_busy(p_plate,p_start,p_end,p_exclude)
  or exists(select 1 from public.gate_visits where plate=p_plate and checked_out_at is null)
$$;

alter function public.apply_operation(uuid,text,jsonb) rename to apply_directional_operation;
revoke execute on function public.apply_directional_operation(uuid,text,jsonb) from public,anon,authenticated;
create function public.apply_operation(p_operation_id uuid,p_kind text,p_payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 actor uuid:=auth.uid(); target uuid; normalized text; entering boolean; vehicle text;
 l public.parking_lots; b public.bookings; visit public.gate_visits; previous public.operation_receipts;
 customer uuid; rate integer; fee integer:=0; cap integer; method text; quote jsonb; result jsonb; command jsonb;
begin
 if actor is null then raise exception 'AUTH_REQUIRED' using errcode='42501'; end if;
 if p_operation_id is null or p_kind is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'INVALID_REQUEST'; end if;
 if p_kind not in ('gate.preview','gate.commit') then
  if p_kind in ('kiosk.open','kiosk.scan') and not (public.is_admin() and public.owns_lot((p_payload->>'lot_id')::uuid))
   then raise exception 'FORBIDDEN' using errcode='42501'; end if;
  return public.apply_directional_operation(p_operation_id,p_kind,p_payload);
 end if;
 target:=(p_payload->>'lot_id')::uuid;
 normalized:=smartpark_private.plate(p_payload->>'plate');
 if not (public.is_admin() and public.owns_lot(target)) then
  perform 1 from public.gate_staff where user_id=actor and lot_id=target for share;
  if not found then raise exception 'FORBIDDEN' using errcode='42501'; end if;
 end if;
 if normalized !~ '^[0-9]{2}[A-Z]{1,2}[0-9]{4,6}$' then raise exception 'INVALID_PLATE'; end if;
 if coalesce(p_payload->>'direction','') not in ('entry','exit') then raise exception 'INVALID_KIOSK_DIRECTION'; end if;
 entering:=p_payload->>'direction'='entry';
 perform pg_advisory_xact_lock(hashtextextended(actor::text||p_operation_id::text,0));
 select * into previous from public.operation_receipts where actor_id=actor and operation_id=p_operation_id;
 if found then
  if previous.kind<>p_kind or previous.payload<>p_payload then raise exception 'OPERATION_ID_REUSED'; end if;
  return previous.result;
 end if;
 -- Match wallet checkout's customer -> plate -> lot order. Re-read after locking.
 if entering then
  perform pg_advisory_xact_lock(hashtextextended(actor::text,1));
 else
  select customer_id into customer from public.bookings where lot_id=target and plate=normalized and status='parked';
  if customer is not null then perform pg_advisory_xact_lock(hashtextextended(customer::text,1)); end if;
 end if;
 perform pg_advisory_xact_lock(hashtextextended(normalized,3));
 select * into l from public.parking_lots where id=target for update;
 if not found or (entering and not l.enabled) then raise exception 'LOT_UNAVAILABLE'; end if;
 select * into visit from public.gate_visits where plate=normalized and checked_out_at is null for update;
 if visit.id is not null and visit.lot_id<>target then raise exception 'VEHICLE_TIME_CONFLICT'; end if;
 if entering and (visit.id is not null or exists(select 1 from public.bookings where plate=normalized and status='parked')) then
  raise exception 'ALREADY_PARKED';
 end if;
 if visit.id is null then
  begin
   select * into strict b from public.bookings where lot_id=target and plate=normalized and
    ((entering and status='confirmed' and starts_at<=now() and ends_at>now()) or (not entering and status='parked')) for update;
  exception when too_many_rows then raise exception 'PLATE_AMBIGUOUS';
   when no_data_found then
    if not entering then raise exception 'ENTRY_REQUIRED'; end if;
    if exists(select 1 from public.bookings where plate=normalized and status='confirmed' and ends_at>now()) then
      raise exception 'GATE_BOOKING_MISMATCH';
    end if;
  end;
 end if;
 if b.id is not null then
  vehicle:=b.vehicle_kind; rate:=b.hourly_rate;
  method:=case when b.prepaid then 'prepaid' else 'wallet' end;
  if not entering then
   if customer is distinct from b.customer_id then raise exception 'VERSION_CONFLICT'; end if;
   if b.prepaid and b.paid_until is null then raise exception 'PAYMENT_REVIEW_REQUIRED'; end if;
   if not b.prepaid or now()>b.paid_until then
    fee:=smartpark_private.parking_fee(case when b.prepaid then b.paid_until else b.checked_in_at end,now(),rate);
   end if;
  end if;
 else
  method:='cash';
  if entering then
   vehicle:=p_payload->>'vehicle_kind';
   if coalesce(vehicle,'') not in ('car','motorcycle') then raise exception 'GATE_KIND_REQUIRED'; end if;
   cap:=case vehicle when 'car' then l.car_capacity else l.motorcycle_capacity end;
   rate:=case vehicle when 'car' then l.car_rate else l.motorcycle_rate end;
   if smartpark_private.capacity_used(target,vehicle,now(),now()+interval '1 microsecond')>=cap then raise exception 'CAPACITY_FULL'; end if;
  else
   vehicle:=visit.vehicle_kind; rate:=visit.hourly_rate;
   fee:=smartpark_private.parking_fee(visit.checked_in_at,now(),rate);
  end if;
 end if;
 quote:=jsonb_build_object('lot_id',target,'plate',normalized,'direction',p_payload->>'direction',
   'vehicle_kind',vehicle,'rate',rate,'method',method,'fee',fee,'id',coalesce(b.id,visit.id),'version',b.version,
   'checked_in_at',coalesce(b.checked_in_at,visit.checked_in_at),'ends_at',b.ends_at);
 if p_kind='gate.preview' then return quote; end if;
 if quote is distinct from p_payload->'quote' then raise exception 'GATE_CHANGED'; end if;
 if b.id is not null then
  command:=jsonb_build_object('booking_id',b.id,'plate',normalized,'expected_version',b.version,'occurred_at',now());
  if entering then
   perform public.apply_capacity_operation(p_operation_id,'staff.check_in',command);
  else
   perform smartpark_private.wallet_checkout(p_operation_id,command);
  end if;
  -- Store only the receipt shown to the operator.
  result:=quote||jsonb_build_object('recorded_at',now());
  update public.operation_receipts set kind=p_kind,payload=p_payload,result=quote||jsonb_build_object('recorded_at',now())
   where actor_id=actor and operation_id=p_operation_id;
 else
  if entering then
   insert into public.gate_visits(lot_id,plate,vehicle_kind,hourly_rate,admitted_by)
    values(target,normalized,vehicle,rate,actor) returning * into visit;
  else
   if p_payload->'cash_received' is distinct from 'true'::jsonb then raise exception 'GATE_CASH_REQUIRED'; end if;
   update public.gate_visits set checked_out_at=now(),collected_by=actor,cash_amount=fee where id=visit.id;
  end if;
  result:=quote||jsonb_build_object('recorded_at',now(),'id',visit.id);
  insert into public.operation_receipts(actor_id,operation_id,kind,payload,result) values(actor,p_operation_id,p_kind,p_payload,result);
 end if;
 return result;
end $$;
revoke execute on all functions in schema smartpark_private from public,anon,authenticated;
revoke execute on function public.apply_operation(uuid,text,jsonb) from public,anon;
grant execute on function public.apply_operation(uuid,text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
