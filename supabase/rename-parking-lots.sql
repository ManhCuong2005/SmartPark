-- Chạy trong Supabase SQL Editor. Chỉ cập nhật các bãi còn tiền tố cũ.
update public.parking_lots
set name = btrim(substr(name, length('[DEMO] SmartPark ') + 1)),
    area = regexp_replace(area, ' — địa điểm mô phỏng$', ''),
    version = version + 1
where name ilike '[DEMO] SmartPark %'
  and btrim(substr(name, length('[DEMO] SmartPark ') + 1)) <> ''
returning id, name, area;
