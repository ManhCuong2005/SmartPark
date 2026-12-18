\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email) values
 ('18000000-0000-0000-0000-000000000001','guest-customer@test.invalid'),
 ('18000000-0000-0000-0000-000000000002','gate-worker@test.invalid'),
 ('18000000-0000-0000-0000-000000000004','gate-owner@test.invalid');
update public.profiles set role='owner' where id='18000000-0000-0000-0000-000000000004';
insert into public.parking_lots(id,owner_id,name,car_capacity,motorcycle_capacity) values
 ('28000000-0000-0000-0000-000000000001','18000000-0000-0000-0000-000000000004','Gate',1,1);
insert into public.gate_staff values('18000000-0000-0000-0000-000000000002','28000000-0000-0000-0000-000000000001');
insert into public.vehicles(id,user_id,label,plate,kind) values
 ('58000000-0000-0000-0000-000000000001','18000000-0000-0000-0000-000000000001','Car','43A98111','car');
insert into public.bookings(id,customer_id,vehicle_id,lot_id,plate,vehicle_kind,starts_at,ends_at,hourly_rate,free_minutes) values
 ('68000000-0000-0000-0000-000000000001','18000000-0000-0000-0000-000000000001','58000000-0000-0000-0000-000000000001',
 '28000000-0000-0000-0000-000000000001','43A98111','car',now(),now()+interval '1 hour',15000,0);
select set_config('request.jwt.claim.sub','18000000-0000-0000-0000-000000000002',true);
set local role authenticated;
do $$ declare p jsonb:='{"lot_id":"28000000-0000-0000-0000-000000000001","plate":"43-B1 298.12","vehicle_kind":"motorcycle","direction":"entry"}';
 q jsonb; op uuid:=gen_random_uuid(); r jsonb;
begin
 perform public.test_assert(not public.is_admin() and jsonb_array_length(public.park_snapshot()->'gate_staff')=1,'staff assignment');
 perform public.test_assert(not exists(select from public.bookings where plate='43A98111'),'no booking list');
 -- Only ENTRY_REQUIRED allows a single-camera scan to proceed to entry.
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.preview',p||'{"direction":"exit"}');
  raise exception 'unexpected open visit';
 exception when raise_exception then if sqlerrm<>'ENTRY_REQUIRED' then raise; end if;
 end;
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.preview',p||'{"lot_id":"28000000-0000-0000-0000-000000000099"}');
  raise exception 'wrong lot'; exception when insufficient_privilege then null;
 end;
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 perform public.test_assert(q->>'plate'='43B129812' and q->>'method'='cash','normalized guest');
 p:=p||jsonb_build_object('quote',q);
 r:=public.apply_operation(op,'gate.commit',p);
 perform public.test_assert(r=public.apply_operation(op,'gate.commit',p),'retry entry');
 perform public.test_assert(public.capacity_snapshot() @> '[{"lot_id":"28000000-0000-0000-0000-000000000001","kind":"motorcycle","remaining":0}]','guest consumes space');
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.commit',p);
  raise exception 'duplicate'; exception when raise_exception then if sqlerrm<>'ALREADY_PARKED' then raise; end if;
 end;
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.preview',p||'{"plate":"43B129813"}');
  raise exception 'over capacity'; exception when raise_exception then if sqlerrm<>'CAPACITY_FULL' then raise; end if;
 end;
 p:=p||'{"direction":"exit"}';
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 perform public.test_assert(q->>'fee'='5000','guest one hour minimum');
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q));
  raise exception 'missing cash'; exception when raise_exception then if sqlerrm<>'GATE_CASH_REQUIRED' then raise; end if;
 end;
 p:=p||jsonb_build_object('quote',q,'cash_received',true);
 op:=gen_random_uuid();
 r:=public.apply_operation(op,'gate.commit',p);
 perform public.test_assert(r=public.apply_operation(op,'gate.commit',p),'retry cash');
 perform public.test_assert(public.capacity_snapshot() @> '[{"lot_id":"28000000-0000-0000-0000-000000000001","kind":"motorcycle","remaining":1}]','guest exits');
 p:='{"lot_id":"28000000-0000-0000-0000-000000000001","plate":"43A98111","direction":"entry","vehicle_kind":"motorcycle"}';
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.preview',p||'{"direction":"exit"}');
  raise exception 'confirmed booking treated as parked';
 exception when raise_exception then if sqlerrm<>'ENTRY_REQUIRED' then raise; end if;
 end;
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 perform public.test_assert(q->>'method'='wallet' and q->>'vehicle_kind'='car','booked type wins');
 perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q));
 p:=p||'{"direction":"exit"}';
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q||'{"fee":0}'));
  raise exception 'wrong fee'; exception when raise_exception then if sqlerrm<>'GATE_CHANGED' then raise; end if;
 end;
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q));
  raise exception 'empty wallet'; exception when raise_exception then if sqlerrm<>'INSUFFICIENT_BALANCE' then raise; end if;
 end;
end $$;
reset role;
select public.test_assert((select count(*)=1 from public.gate_visits where plate='43B129812' and cash_amount=5000 and checked_out_at is not null),'single guest receipt');
select set_config('request.jwt.claim.sub','18000000-0000-0000-0000-000000000004',true);
select public.admin_adjust_wallet(gen_random_uuid(),'18000000-0000-0000-0000-000000000001',50000,'Gate test');
set local role authenticated;
do $$ declare p jsonb:='{"lot_id":"28000000-0000-0000-0000-000000000001","plate":"43A98111","direction":"exit"}'; op uuid:=gen_random_uuid(); r jsonb;
begin
 p:=p||jsonb_build_object('quote',public.apply_operation(gen_random_uuid(),'gate.preview',p));
 r:=public.apply_operation(op,'gate.commit',p);
 perform public.test_assert(r=public.apply_operation(op,'gate.commit',p) and r->>'fee'='15000','one debit on retry');
end $$;
reset role;
select public.test_assert(smartpark_private.wallet_balance('18000000-0000-0000-0000-000000000001')=35000,'pay later debited once');
insert into public.bookings(id,customer_id,vehicle_id,lot_id,plate,vehicle_kind,starts_at,ends_at,hourly_rate,free_minutes,prepaid,paid_until,amount)
values ('68000000-0000-0000-0000-000000000002','18000000-0000-0000-0000-000000000001','58000000-0000-0000-0000-000000000001',
 '28000000-0000-0000-0000-000000000001','43A98111','car',now(),now()+interval '1 hour',15000,0,true,now()+interval '1 hour',15000);
select set_config('request.jwt.claim.sub','18000000-0000-0000-0000-000000000002',true);
set local role authenticated;
do $$ declare p jsonb:='{"lot_id":"28000000-0000-0000-0000-000000000001","plate":"43A98111","direction":"entry"}'; q jsonb;
begin
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q));
 p:=p||'{"direction":"exit"}';
 q:=public.apply_operation(gen_random_uuid(),'gate.preview',p);
 perform public.test_assert(q->>'fee'='0' and q->>'method'='prepaid','no further charge on paid visit');
 perform public.apply_operation(gen_random_uuid(),'gate.commit',p||jsonb_build_object('quote',q));
end $$;
reset role;
select public.test_assert(smartpark_private.wallet_balance('18000000-0000-0000-0000-000000000001')=35000,'prepaid exit does not debit again');
delete from public.gate_staff where user_id=auth.uid();
set local role authenticated;
do $$ begin
 begin
  perform public.apply_operation(gen_random_uuid(),'gate.commit','{"lot_id":"28000000-0000-0000-0000-000000000001","plate":"43A98111","direction":"entry"}');
  raise exception 'revoked operator retained access'; exception when insufficient_privilege then null;
 end;
end $$;
rollback;
