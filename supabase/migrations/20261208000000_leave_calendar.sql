begin;

create table public.calendar_holidays (
  id bigint generated always as identity primary key,
  holiday_date date not null,
  name text not null check (length(btrim(name)) between 1 and 200),
  kind text not null check (kind in ('national', 'collective'))
);
create index calendar_holidays_date_idx on public.calendar_holidays (holiday_date);
alter table public.calendar_holidays enable row level security;
revoke all on public.calendar_holidays from anon, authenticated;
grant select, insert, update, delete on public.calendar_holidays to authenticated;
grant usage, select on sequence public.calendar_holidays_id_seq to authenticated;
create policy calendar_holidays_read on public.calendar_holidays for select to authenticated
  using (public.nip_key(public.my_nip()) <> '');
create policy calendar_holidays_insert on public.calendar_holidays for insert to authenticated
  with check (public.is_admin(1));
create policy calendar_holidays_update on public.calendar_holidays for update to authenticated
  using (public.is_admin(1)) with check (public.is_admin(1));
create policy calendar_holidays_delete on public.calendar_holidays for delete to authenticated
  using (public.is_admin(1));

-- SKB 3 Menteri 2026: https://setneg.go.id/baca/index/inilah_skb_3_menteri_libur_nasional_dan_cuti_bersama_2026
insert into public.calendar_holidays (holiday_date, name, kind) values
  ('2026-01-01', 'Tahun Baru 2026 Masehi', 'national'),
  ('2026-01-16', 'Isra Mikraj Nabi Muhammad saw.', 'national'),
  ('2026-02-16', 'Tahun Baru Imlek 2577 Kongzili', 'collective'),
  ('2026-02-17', 'Tahun Baru Imlek 2577 Kongzili', 'national'),
  ('2026-03-18', 'Hari Suci Nyepi (Tahun Baru Saka 1948)', 'collective'),
  ('2026-03-19', 'Hari Suci Nyepi (Tahun Baru Saka 1948)', 'national'),
  ('2026-03-20', 'Idulfitri 1447 H', 'collective'),
  ('2026-03-21', 'Idulfitri 1447 H', 'national'),
  ('2026-03-22', 'Idulfitri 1447 H', 'national'),
  ('2026-03-23', 'Idulfitri 1447 H', 'collective'),
  ('2026-03-24', 'Idulfitri 1447 H', 'collective'),
  ('2026-04-03', 'Wafat Yesus Kristus', 'national'),
  ('2026-04-05', 'Kebangkitan Yesus Kristus (Paskah)', 'national'),
  ('2026-05-01', 'Hari Buruh Internasional', 'national'),
  ('2026-05-14', 'Kenaikan Yesus Kristus', 'national'),
  ('2026-05-15', 'Kenaikan Yesus Kristus', 'collective'),
  ('2026-05-27', 'Iduladha 1447 H', 'national'),
  ('2026-05-28', 'Iduladha 1447 H', 'collective'),
  ('2026-05-31', 'Hari Raya Waisak 2570 BE', 'national'),
  ('2026-06-01', 'Hari Lahir Pancasila', 'national'),
  ('2026-06-16', 'Tahun Baru Islam 1448 H', 'national'),
  ('2026-08-17', 'Proklamasi Kemerdekaan', 'national'),
  ('2026-08-25', 'Maulid Nabi Muhammad saw.', 'national'),
  ('2026-12-24', 'Kelahiran Yesus Kristus', 'collective'),
  ('2026-12-25', 'Kelahiran Yesus Kristus', 'national');

-- Only the calendar fields leave the server; request reasons, addresses,
-- signatures, attachments, NIPs and workflow details remain protected by RLS.
create function public.calendar_leave_entries(p_start date, p_end date)
returns table (name text, unit text, leave_type text, start_date text, end_date text,
               is_mine boolean, same_unit boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_nip text;
  v_unit text;
begin
  select public.nip_key(coalesce(t.target_nip, public.my_nip()))
    into v_nip from (select 1) x left join public.admin2_test_context() t on true;
  if auth.uid() is null or v_nip = '' then raise exception 'forbidden'; end if;
  select e.unit_code into v_unit from public.employees e where public.nip_key(e.nip) = v_nip;
  if not found then raise exception 'employee_not_found'; end if;
  if p_start is null or p_end is null or p_end < p_start or p_end > p_start + 31 then
    raise exception 'invalid_period';
  end if;
  return query
    select r.data ->> 'name', r.data ->> 'unit', r.data ->> 'type',
      r.data ->> 'start', r.data ->> 'end',
      public.nip_key(coalesce(nullif(r.data ->> 'requestedBy', ''), r.data ->> 'nip')) = v_nip,
      coalesce(nullif(r.data ->> 'unitCode', '') = v_unit, false)
    from public.leave_requests r
    where r.data ->> 'status' in ('issued', 'approved')
      and r.data ->> 'start' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      and r.data ->> 'end' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
      and r.data ->> 'start' <= p_end::text
      and r.data ->> 'end' >= p_start::text
    order by r.data ->> 'start', r.id;
end
$$;
revoke all on function public.calendar_leave_entries(date, date) from public, anon;
grant execute on function public.calendar_leave_entries(date, date) to authenticated;

commit;
