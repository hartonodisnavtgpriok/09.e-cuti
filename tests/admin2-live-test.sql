-- Run only against the seeded test project. All test writes are rolled back.
begin;
do $$
declare
  v_admin2 uuid;
  v_employee uuid;
  v_admin1_nip text;
  v_employee_nip text;
  v_employee_name text;
  v_token uuid;
  v_first jsonb;
  v_second jsonb;
  v_count integer;
begin
  select l.user_id into strict v_admin2 from public.employee_links l
    join public.staff_members s on public.nip_key(s.nip) = public.nip_key(l.nip)
    where s.role = 'admin' and s.sort = 2;
  select s.nip into strict v_admin1_nip from public.staff_members s
    where s.role = 'admin' and s.sort = 1;
  select l.user_id, l.nip into v_employee, v_employee_nip
    from public.employee_links l
    where not exists (select 1 from public.staff_members s where public.nip_key(s.nip) = public.nip_key(l.nip))
    limit 1;
  if v_employee is null then raise exception 'test_employee_missing'; end if;
  select name into strict v_employee_name from public.employees
    where public.nip_key(nip) = public.nip_key(v_employee_nip);
  v_first := jsonb_build_object('id', 'live-test-sql', 'status', 'draft', 'name', v_employee_name,
    'nip', v_employee_nip, 'requestedBy', v_employee_nip);
  v_second := jsonb_set(v_first, '{status}', '"pending_direct"');

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_employee, 'role', 'authenticated', 'session_id', 'test-employee-session'
  )::text, true);
  perform set_config('request.headers', '{}', true);
  if public.is_admin() is distinct from false or public.is_admin(1) is distinct from false then
    raise exception 'employee_admin_check_failed';
  end if;
  begin
    perform public.start_admin2_test('employee', v_employee_nip);
    raise exception 'employee_can_start_test';
  exception when raise_exception then
    if sqlerrm <> 'forbidden' then raise; end if;
  end;
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'live-test-sql', 'data', v_first, 'expected', null)), '[]'
    );
    raise exception 'employee_can_write_foreign_request';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;

  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_admin2, 'role', 'authenticated', 'session_id', 'test-admin2-session'
  )::text, true);
  if public.is_admin(1) is distinct from false or public.is_admin(2) is distinct from true then
    raise exception 'admin2_base_role_failed';
  end if;
  v_token := public.start_admin2_test('admin', v_admin1_nip);
  if public.is_admin(1) is distinct from false then raise exception 'header_required'; end if;
  perform set_config('request.headers', jsonb_build_object('x-ecuti-test', v_token)::text, true);
  if public.is_admin(1) is distinct from true then raise exception 'admin1_mode_failed'; end if;
  perform public.admin_save_roster('[]', array[]::text[]);
  begin
    perform public.admin_save_roster_and_balances(
      '[{"orig_nip":"","nip":"live-test-atomic","name":"Synthetic","jabatan":"","unit_code":"S","atasan_code":"S"}]',
      array[]::text[],
      '[{"nip":"live-test-atomic","data":{},"updated_at":"2026-01-01T00:00:00Z"},{"nip":"live-test-atomic","data":{},"updated_at":"2026-01-01T00:00:00Z"}]',
      array[]::text[], true
    );
    raise exception 'invalid_batch_was_accepted';
  exception when cardinality_violation then null;
  end;
  if exists (select 1 from public.employees where nip = 'live-test-atomic') then
    raise exception 'roster_was_not_rolled_back';
  end if;
  insert into public.leave_balances (nip, data) values ('live-test-sql', '{"n":5}');
  update public.leave_balances set data = '{"n":6}' where nip = 'live-test-sql';
  delete from public.leave_balances where nip = 'live-test-sql';
  select count(*) into v_count from public.admin_action_audit
    where actor_uid = v_admin2 and test_role = 'admin' and test_nip = v_admin1_nip
      and table_name = 'leave_balances' and record_key ->> 'nip' = 'live-test-sql';
  if v_count <> 3 then raise exception 'balance_audit_failed'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_admin2, 'role', 'authenticated', 'session_id', 'other-admin2-session'
  )::text, true);
  if public.is_admin(1) is distinct from false then raise exception 'token_not_bound_to_session'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_admin2, 'role', 'authenticated', 'session_id', 'test-admin2-session'
  )::text, true);
  perform public.stop_admin2_test(v_token);
  if public.is_admin(1) is distinct from false then raise exception 'stop_did_not_revoke'; end if;

  v_token := public.start_admin2_test('employee', v_employee_nip);
  perform set_config('request.headers', jsonb_build_object('x-ecuti-test', v_token)::text, true);
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'live-test-sql',
        'data', v_first || jsonb_build_object('nip', v_admin1_nip, 'requestedBy', v_admin1_nip), 'expected', null)), '[]'
    );
    raise exception 'test_identity_can_create_foreign_request';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'live-test-sql',
        'data', v_first || '{"name":"Nama orang lain"}'::jsonb, 'expected', null)), '[]'
    );
    raise exception 'test_identity_can_forge_name';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_insert' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'live-test-sql', 'data', v_first, 'expected', null)), '[]'
  );
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'live-test-sql',
        'data', v_second || jsonb_build_object('nip', v_admin1_nip, 'requestedBy', v_admin1_nip), 'expected', v_first)), '[]'
    );
    raise exception 'test_identity_can_change_draft_owner';
  exception when raise_exception then
    if sqlerrm <> 'forbidden_request_update' then raise; end if;
  end;
  perform public.save_leave_request_changes(
    jsonb_build_array(jsonb_build_object('id', 'live-test-sql', 'data', v_second, 'expected', v_first)), '[]'
  );
  begin
    perform public.save_leave_request_changes(
      jsonb_build_array(jsonb_build_object('id', 'live-test-sql', 'data', v_first, 'expected', v_first)), '[]'
    );
    raise exception 'stale_write_was_accepted';
  exception when raise_exception then
    if sqlerrm <> 'request_changed_or_forbidden' then raise; end if;
  end;
  select count(*) into v_count from public.admin_action_audit
    where actor_uid = v_admin2 and test_role = 'employee' and test_nip = v_employee_nip
      and table_name = 'leave_requests' and record_key ->> 'id' = 'live-test-sql';
  if v_count <> 2 then raise exception 'request_audit_failed'; end if;
  perform public.save_leave_request_changes(
    '[]', jsonb_build_array(jsonb_build_object('id', 'live-test-sql', 'expected', v_second))
  );

  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', v_employee, 'role', 'authenticated', 'session_id', 'test-employee-session'
  )::text, true);
  if exists (select 1 from public.admin2_test_context()) then raise exception 'token_not_bound_to_actor'; end if;
  select count(*) into v_count from public.admin_action_audit;
  if v_count <> 0 then raise exception 'audit_visible_to_employee'; end if;
end
$$;
rollback;
