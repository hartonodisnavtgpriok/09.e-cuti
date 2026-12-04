-- Run inside a transaction after applying the calendar migration; roll back afterwards.
do $$
declare
  employee_uid uuid;
  employee_nip text;
  employee_unit text;
  other_nip text;
  admin_uid uuid;
  cnt integer;
  entry record;
begin
  select l.user_id into strict employee_uid from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip)
    where s.role = 'admin' and s.sort = 2 limit 1;
  select e.nip, e.unit_code into strict employee_nip, employee_unit
    from public.employees e
    where not exists (select 1 from public.staff_members s
      where public.nip_key(s.nip) = public.nip_key(e.nip))
      and not exists (select 1 from public.employee_links l
        where public.nip_key(l.nip) = public.nip_key(e.nip))
    limit 1;
  update public.employee_links set nip = employee_nip where user_id = employee_uid;
  select e.nip into strict other_nip from public.employees e
    where public.nip_key(e.nip) <> public.nip_key(employee_nip) limit 1;
  insert into public.leave_requests (id, data) values
    ('calendar-test-issued', jsonb_build_object('id', 'calendar-test-issued',
      'name', 'Synthetic', 'nip', other_nip, 'unitCode', employee_unit, 'unit', 'Synthetic unit',
      'type', 'Annual', 'start', '2026-03-30', 'end', '2026-04-02', 'status', 'issued',
      'reason', 'private', 'sig', 'private')),
    ('calendar-test-pending', jsonb_build_object('id', 'calendar-test-pending',
      'name', 'Pending synthetic', 'nip', other_nip, 'unitCode', employee_unit,
      'type', 'Annual', 'start', '2026-03-30', 'end', '2026-04-02', 'status', 'pending_direct'));
  perform set_config('request.headers', '{}', true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', employee_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  select count(*) into cnt from public.leave_requests where id = 'calendar-test-issued';
  if cnt <> 0 then raise exception 'calendar_changed_request_rls'; end if;
  select * into strict entry from public.calendar_leave_entries('2026-04-01', '2026-04-30')
    where name = 'Synthetic';
  if entry.end_date <> '2026-04-02' or entry.is_mine or not entry.same_unit then
    raise exception 'calendar_entry_incorrect';
  end if;
  select count(*) into cnt from public.calendar_leave_entries('2026-04-01', '2026-04-30')
    where name = 'Pending synthetic';
  if cnt <> 0 then raise exception 'pending_entry_visible'; end if;
  begin
    insert into public.calendar_holidays (holiday_date, name, kind) values ('2026-01-01', 'Forbidden', 'national');
    raise exception 'employee_can_edit_holidays';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.calendar_leave_entries('2026-01-01', '2026-12-31');
    raise exception 'unbounded_calendar_query_allowed';
  exception when raise_exception then
    if sqlerrm <> 'invalid_period' then raise; end if;
  end;
  if has_function_privilege('anon', 'public.calendar_leave_entries(date,date)', 'execute') then
    raise exception 'anonymous_calendar_access';
  end if;
  perform set_config('role', 'postgres', true);
  select l.user_id into strict admin_uid from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip)
    where s.role = 'admin' and s.sort = 1 limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', admin_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  insert into public.calendar_holidays (holiday_date, name, kind) values ('2026-01-02', 'Synthetic holiday', 'national');
  update public.calendar_holidays set name = 'Edited holiday' where name = 'Synthetic holiday';
  delete from public.calendar_holidays where name = 'Edited holiday';
  if not found then raise exception 'admin_holiday_edit_failed'; end if;
end
$$;
