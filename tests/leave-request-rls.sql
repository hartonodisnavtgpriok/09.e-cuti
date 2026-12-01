-- Run against the seeded test project only. Every write is rolled back.
begin;
do $$
declare
  employee_uid uuid;
  employee_nip text;
  employee_name text;
  employee_title text;
  first_nip text;
  other_uid uuid;
  first_uid uuid;
  first_name text;
  second_uid uuid;
  second_name text;
  corr_uid uuid;
  corr_name text;
  admin_uid uuid;
  draft jsonb;
  submitted jsonb;
  approved1 jsonb;
  approved2 jsonb;
  numbered jsonb;
  issued jsonb;
  returned jsonb;
  cnt integer;
begin
  select l.user_id, l.nip, e.name, e.jabatan into strict employee_uid, employee_nip, employee_name, employee_title
    from public.employee_links l
    join public.employees e on public.nip_key(e.nip) = public.nip_key(l.nip)
    join auth.users u on u.id = l.user_id
    where u.email = 'pegawai.s@example.com';
  select l.user_id into strict other_uid from public.employee_links l
    join auth.users u on u.id = l.user_id where u.email = 'pegawai.e@example.com';
  select l.user_id, s.name, s.nip into strict first_uid, first_name, first_nip from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip) and s.role = 'approver'
    join auth.users u on u.id = l.user_id where u.email = 'penyetuju.s@example.com';
  select l.user_id, s.name into strict second_uid, second_name from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip) and s.role = 'approver'
    join auth.users u on u.id = l.user_id where u.email = 'penyetuju.b@example.com';
  select l.user_id, s.name into strict corr_uid, corr_name from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip) and s.role = 'correspondence';
  select l.user_id into strict admin_uid from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip)
    where s.role = 'admin' and s.sort = 1;

  draft := jsonb_build_object('id', 'rls-synthetic', 'nip', employee_nip, 'requestedBy', employee_nip,
    'name', employee_name, 'jabatan', employee_title, 'unitCode', 'S', 'unit', 'SUBBAGIAN SDM DAN UMUM',
    'status', 'draft', 'firstApprover', first_name, 'secondApprover', second_name,
    'atasan', first_name, 'atasanNip', first_nip, 'reason', 'original');
  submitted := jsonb_set(draft, '{status}', '"pending_direct"');
  approved1 := submitted || jsonb_build_object('status', 'pending_next', 'firstApprovedBy', first_name,
    'firstApprovedAt', 1, 'firstNote', 'accepted', 'firstDecision', 'approve');
  approved2 := approved1 || jsonb_build_object('status', 'pending_correspondence',
    'secondApprovedBy', second_name, 'secondApprovedAt', 2);
  numbered := approved2 || jsonb_build_object('status', 'pending_admin_issue',
    'correspondenceOfficer', corr_name, 'letterNumber', 'KP.999/1/1/DNG.TPK/2027', 'letterNumberIssuedAt', 3);
  issued := numbered || jsonb_build_object('status', 'issued', 'issuedAt', 4);

  perform set_config('role', 'authenticated', true);
  perform set_config('request.headers', '{}', true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', employee_uid, 'role', 'authenticated')::text, true);
  if has_table_privilege('authenticated', 'public.leave_requests', 'truncate') then
    raise exception 'authenticated_can_truncate';
  end if;
  begin
    insert into public.leave_requests(id, data) values ('rls-synthetic', submitted || '{"status":"issued"}');
    raise exception 'employee_inserted_issued';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  begin
    insert into public.leave_requests(id, data) values ('rls-synthetic', submitted || '{"firstApprover":"forged"}');
    raise exception 'employee_forged_route';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  begin
    insert into public.leave_requests(id, data) values ('rls-synthetic', submitted || '{"name":"forged"}');
    raise exception 'employee_forged_identity';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  begin
    insert into public.leave_requests(id, data) values ('rls-synthetic', submitted || '{"firstApprovedBy":"forged"}');
    raise exception 'employee_forged_approval';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', draft, 'expected', null)), '[]');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', first_uid, 'role', 'authenticated')::text, true);
  select count(*) into cnt from public.leave_requests where id = 'rls-synthetic';
  if cnt <> 0 then raise exception 'draft_visible_to_approver'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', employee_uid, 'role', 'authenticated')::text, true);
  begin
    update public.leave_requests set data = issued where id = 'rls-synthetic';
    raise exception 'employee_skipped_workflow';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', submitted, 'expected', draft)), '[]');
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', submitted, 'expected', draft)), '[]');
    raise exception 'stale_write_accepted';
  exception when raise_exception then
    if sqlerrm <> 'request_changed_or_forbidden' then raise; end if;
  end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', other_uid, 'role', 'authenticated')::text, true);
  select count(*) into cnt from public.leave_requests where id = 'rls-synthetic';
  if cnt <> 0 then raise exception 'other_employee_can_read'; end if;
  update public.leave_requests set data = submitted where id = 'rls-synthetic';
  if found then raise exception 'other_employee_can_update'; end if;
  delete from public.leave_requests where id = 'rls-synthetic';
  if found then raise exception 'other_employee_can_delete'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', second_uid, 'role', 'authenticated')::text, true);
  begin
    update public.leave_requests set data = approved2 where id = 'rls-synthetic';
    raise exception 'second_approver_skipped_first';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', first_uid, 'role', 'authenticated')::text, true);
  begin
    update public.leave_requests set data = approved1 || '{"reason":"tampered"}' where id = 'rls-synthetic';
    raise exception 'first_approver_changed_reason';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;
  begin
    update public.leave_requests set data = approved1 || '{"rejectedBy":"forged","rejectedStage":"second"}'
      where id = 'rls-synthetic';
    raise exception 'first_approver_forged_other_decision';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', approved1, 'expected', submitted)), '[]');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', second_uid, 'role', 'authenticated')::text, true);
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', approved2, 'expected', approved1)), '[]');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', corr_uid, 'role', 'authenticated')::text, true);
  begin
    update public.leave_requests set data = numbered || '{"reason":"tampered"}' where id = 'rls-synthetic';
    raise exception 'correspondence_changed_reason';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', numbered, 'expected', approved2)), '[]');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', admin_uid, 'role', 'authenticated')::text, true);
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-synthetic', 'data', issued, 'expected', numbered)), '[]');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', employee_uid, 'role', 'authenticated')::text, true);
  select count(*) into cnt from public.leave_requests where id = 'rls-synthetic' and data ->> 'status' = 'issued';
  if cnt <> 1 then raise exception 'owner_cannot_read_issued'; end if;
  delete from public.leave_requests where id = 'rls-synthetic';
  if found then raise exception 'owner_deleted_issued'; end if;

  submitted := jsonb_set(submitted, '{id}', '"rls-return"');
  returned := submitted || jsonb_build_object('status', 'draft', 'returnedBy', first_name,
    'returnedAt', 5, 'returnedNote', 'recheck', 'updatedAt', 5);
  insert into public.leave_requests(id, data) values ('rls-return', submitted);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', first_uid, 'role', 'authenticated')::text, true);
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-return', 'data', returned, 'expected', submitted)), '[]');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', employee_uid, 'role', 'authenticated')::text, true);
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'rls-return', 'data', submitted, 'expected', returned)), '[]');
end
$$;
rollback;
