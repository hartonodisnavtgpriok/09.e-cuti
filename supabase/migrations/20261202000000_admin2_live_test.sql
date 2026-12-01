-- Live test sessions are tied to both the authenticated Admin 2 session and
-- an in-memory browser token. The selected identity is not an Auth session.
begin;

create table if not exists public.admin2_test_sessions (
  token uuid primary key default gen_random_uuid(),
  actor_uid uuid not null,
  auth_session text not null,
  target_role text not null check (target_role in ('employee', 'approver', 'correspondence', 'admin')),
  target_nip text not null,
  expires_at timestamptz not null default (now() + interval '8 hours')
);

alter table public.admin2_test_sessions enable row level security;
revoke all on public.admin2_test_sessions from public, anon, authenticated;

create or replace function public.admin2_test_context()
returns table(target_role text, target_nip text)
language sql stable security definer set search_path = '' as $$
  select t.target_role, t.target_nip
  from public.admin2_test_sessions t
  where t.actor_uid = auth.uid()
    and t.auth_session = auth.jwt() ->> 'session_id'
    and t.token::text = coalesce(
      nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-ecuti-test', ''
    )
    and t.expires_at > now()
    and exists (
      select 1 from public.staff_members s
      join public.employee_links l on public.nip_key(l.nip) = public.nip_key(s.nip)
      where l.user_id = auth.uid() and s.role = 'admin' and s.sort = 2
    )
    and (
      (t.target_role = 'employee' and exists (
        select 1 from public.employees e where public.nip_key(e.nip) = public.nip_key(t.target_nip)
      ))
      or (t.target_role <> 'employee' and exists (
        select 1 from public.staff_members s
        where s.role = t.target_role and public.nip_key(s.nip) = public.nip_key(t.target_nip)
      ))
    )
$$;

create or replace function public.is_admin(p_sort integer default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff_members s
    where s.role = 'admin'
      and public.nip_key(s.nip) = public.nip_key(public.my_nip())
      and (p_sort is null or s.sort = p_sort)
  ) or (
    coalesce(p_sort = 1, false) and exists (
      select 1 from public.admin2_test_context() t
      join public.staff_members s
        on s.role = 'admin' and s.sort = 1
       and public.nip_key(s.nip) = public.nip_key(t.target_nip)
      where t.target_role = 'admin'
    )
  )
$$;

create or replace function public.start_admin2_test(p_role text, p_nip text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_token uuid;
  v_session text := auth.jwt() ->> 'session_id';
  v_count integer;
begin
  if auth.uid() is null or not public.is_admin(2) or coalesce(v_session, '') = '' then
    raise exception 'forbidden';
  end if;
  if p_role = 'employee' then
    select count(*) into v_count from public.employees e
    where public.nip_key(e.nip) = public.nip_key(p_nip);
  elsif p_role in ('approver', 'correspondence', 'admin') then
    select count(*) into v_count from public.staff_members s
    where s.role = p_role and public.nip_key(s.nip) = public.nip_key(p_nip);
  else
    raise exception 'invalid_role';
  end if;
  if public.nip_key(p_nip) = '' or v_count <> 1 then raise exception 'identity_not_found'; end if;
  delete from public.admin2_test_sessions where actor_uid = auth.uid() and expires_at <= now();
  insert into public.admin2_test_sessions (actor_uid, auth_session, target_role, target_nip)
  values (auth.uid(), v_session, p_role, p_nip)
  returning token into v_token;
  return v_token;
end
$$;

create or replace function public.stop_admin2_test(p_token uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from public.admin2_test_sessions
  where token = p_token and actor_uid = auth.uid() and auth_session = auth.jwt() ->> 'session_id';
end
$$;

revoke all on function public.admin2_test_context(), public.start_admin2_test(text, text),
  public.stop_admin2_test(uuid) from public, anon;
grant execute on function public.admin2_test_context(), public.start_admin2_test(text, text),
  public.stop_admin2_test(uuid) to authenticated;

-- Admin 2 can read the shared queue and modify it only during an active test.
drop policy if exists leave_requests_admin2_select on public.leave_requests;
create policy leave_requests_admin2_select on public.leave_requests for select to authenticated
  using (public.is_admin(2));
drop policy if exists leave_requests_admin2_insert on public.leave_requests;
create policy leave_requests_admin2_insert on public.leave_requests for insert to authenticated
  with check (public.is_admin(2) and exists (select 1 from public.admin2_test_context()));
drop policy if exists leave_requests_admin2_update on public.leave_requests;
create policy leave_requests_admin2_update on public.leave_requests for update to authenticated
  using (public.is_admin(2) and exists (select 1 from public.admin2_test_context()))
  with check (public.is_admin(2) and exists (select 1 from public.admin2_test_context()));
drop policy if exists leave_requests_admin2_delete on public.leave_requests;
create policy leave_requests_admin2_delete on public.leave_requests for delete to authenticated
  using (public.is_admin(2) and exists (select 1 from public.admin2_test_context()));

drop policy if exists leave_balances_admin_insert on public.leave_balances;
create policy leave_balances_admin_insert on public.leave_balances for insert to authenticated
  with check (public.is_admin(1));
drop policy if exists leave_balances_admin_update on public.leave_balances;
create policy leave_balances_admin_update on public.leave_balances for update to authenticated
  using (public.is_admin(1)) with check (public.is_admin(1));
drop policy if exists leave_balances_admin_delete on public.leave_balances;
create policy leave_balances_admin_delete on public.leave_balances for delete to authenticated
  using (public.is_admin(1));

create or replace function public.admin_save_roster_and_balances(
  p_roster_rows jsonb, p_delete_nips text[], p_balance_rows jsonb,
  p_stale_nips text[], p_update_roster boolean
) returns void language plpgsql security invoker set search_path = '' as $$
begin
  if not public.is_admin(1) then raise exception 'forbidden'; end if;
  if jsonb_typeof(p_roster_rows) is distinct from 'array'
     or jsonb_typeof(p_balance_rows) is distinct from 'array'
     or p_update_roster is null then raise exception 'invalid_changes'; end if;
  if p_update_roster then
    perform public.admin_save_roster(p_roster_rows, p_delete_nips);
  end if;
  delete from public.leave_balances where nip = any(coalesce(p_stale_nips, array[]::text[]));
  insert into public.leave_balances (nip, data, updated_at)
    select b.nip, b.data, b.updated_at
    from jsonb_to_recordset(p_balance_rows) as b(nip text, data jsonb, updated_at timestamptz)
  on conflict (nip) do update set data = excluded.data, updated_at = excluded.updated_at;
end
$$;
revoke all on function public.admin_save_roster_and_balances(jsonb, text[], jsonb, text[], boolean)
  from public, anon;
grant execute on function public.admin_save_roster_and_balances(jsonb, text[], jsonb, text[], boolean)
  to authenticated;

-- A single transaction with optimistic concurrency prevents stale queues from
-- silently overwriting decisions made in another session.
create or replace function public.save_leave_request_changes(p_changes jsonb, p_deletes jsonb)
returns void language plpgsql security invoker set search_path = '' as $$
declare
  v_item jsonb;
  v_id text;
  v_result text;
begin
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_typeof(p_deletes) is distinct from 'array' then
    raise exception 'invalid_changes';
  end if;
  for v_item in select value from jsonb_array_elements(p_changes) loop
    v_id := v_item ->> 'id';
    if coalesce(v_id, '') = '' or jsonb_typeof(v_item -> 'data') is distinct from 'object'
       or v_item -> 'data' ->> 'id' is distinct from v_id or not (v_item ? 'expected') then
      raise exception 'invalid_request';
    end if;
    if v_item -> 'expected' = 'null'::jsonb then
      insert into public.leave_requests (id, data) values (v_id, v_item -> 'data');
    else
      update public.leave_requests set data = v_item -> 'data'
      where id = v_id and data is not distinct from v_item -> 'expected'
      returning id into v_result;
      if not found then raise exception 'request_changed_or_forbidden'; end if;
    end if;
  end loop;
  for v_item in select value from jsonb_array_elements(p_deletes) loop
    v_id := v_item ->> 'id';
    if coalesce(v_id, '') = '' or not (v_item ? 'expected') then raise exception 'invalid_request'; end if;
    delete from public.leave_requests
    where id = v_id and data is not distinct from v_item -> 'expected'
    returning id into v_result;
    if not found then raise exception 'request_changed_or_forbidden'; end if;
  end loop;
end
$$;
revoke all on function public.save_leave_request_changes(jsonb, jsonb) from public, anon;
grant execute on function public.save_leave_request_changes(jsonb, jsonb) to authenticated;

create table if not exists public.admin_action_audit (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  actor_uid uuid not null,
  actor_nip text,
  test_role text,
  test_nip text,
  table_name text not null,
  operation text not null,
  record_key jsonb not null,
  previous_key jsonb,
  old_status text,
  new_status text
);
alter table public.admin_action_audit add column if not exists actor_nip text;
alter table public.admin_action_audit add column if not exists previous_key jsonb;
alter table public.admin_action_audit enable row level security;
revoke all on public.admin_action_audit from public, anon, authenticated;
grant select on public.admin_action_audit to authenticated;
drop policy if exists admin_action_audit_admin2_select on public.admin_action_audit;
create policy admin_action_audit_admin2_select on public.admin_action_audit for select to authenticated
  using (public.is_admin(2));

create or replace function public.audit_admin_action()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_old jsonb;
  v_new jsonb;
  v_record jsonb;
  v_role text;
  v_nip text;
begin
  if auth.uid() is null then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;
  select t.target_role, t.target_nip into v_role, v_nip from public.admin2_test_context() t;
  if not public.is_admin(2) and v_role is null then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;
  if tg_op <> 'INSERT' then v_old := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then v_new := to_jsonb(new); end if;
  v_record := coalesce(v_new, v_old);
  insert into public.admin_action_audit
    (actor_uid, actor_nip, test_role, test_nip, table_name, operation, record_key, previous_key, old_status, new_status)
  values (
    auth.uid(), public.my_nip(), v_role, v_nip, tg_table_name, tg_op,
    jsonb_strip_nulls(jsonb_build_object(
      'id', v_record -> 'id', 'nip', v_record -> 'nip', 'role', v_record -> 'role',
      'user_id', v_record -> 'user_id', 'key', v_record -> 'key', 'code', v_record -> 'code'
    )),
    case when v_old is null then null else jsonb_strip_nulls(jsonb_build_object(
      'id', v_old -> 'id', 'nip', v_old -> 'nip', 'role', v_old -> 'role',
      'user_id', v_old -> 'user_id', 'key', v_old -> 'key', 'code', v_old -> 'code'
    )) end,
    coalesce(v_old ->> 'status', v_old -> 'data' ->> 'status'),
    coalesce(v_new ->> 'status', v_new -> 'data' ->> 'status')
  );
  if tg_op = 'DELETE' then return old; else return new; end if;
end
$$;
revoke all on function public.audit_admin_action() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array['leave_requests', 'leave_balances', 'employees', 'staff_members',
    'unit_heads', 'employee_links', 'registration_requests', 'app_settings'] loop
    execute format('drop trigger if exists audit_admin_action on public.%I', t);
    execute format(
      'create trigger audit_admin_action before insert or update or delete on public.%I for each row execute function public.audit_admin_action()',
      t
    );
  end loop;
end
$$;

commit;
