-- Staff management RPCs; employee and administrator data are managed separately.

create or replace function public.admin_add_staff(
  p_role text, p_name text, p_nip text, p_title text
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(p_role, '') not in ('admin', 'correspondence', 'approver')
     or btrim(coalesce(p_name, '')) = ''
     or public.nip_key(p_nip) = '' then
    raise exception 'invalid_row';
  end if;

  if p_role = 'admin' then
    if not public.is_admin(2) then raise exception 'forbidden'; end if;
  elsif not (public.is_admin(1) or public.is_admin(2)) then
    raise exception 'forbidden';
  end if;

  if p_role in ('approver', 'correspondence') and not exists (
    select 1 from public.employees
    where public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'employee_not_found';
  end if;

  if exists (
    select 1 from public.staff_members
    where public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'nip_taken';
  end if;

  insert into public.staff_members (nip, role, name, title, sort)
  values (
    btrim(p_nip), p_role, btrim(p_name), btrim(coalesce(p_title, '')),
    (select coalesce(max(sort), 0) + 1 from public.staff_members where role = p_role)
  );
end
$$;

create or replace function public.admin_update_staff(
  p_role text, p_old_nip text, p_name text, p_nip text
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(p_role, '') not in ('admin', 'correspondence', 'approver')
     or btrim(coalesce(p_name, '')) = ''
     or public.nip_key(p_nip) = '' then
    raise exception 'invalid_row';
  end if;

  if p_role = 'admin' then
    if not public.is_admin(2) then raise exception 'forbidden'; end if;
  elsif not (public.is_admin(1) or public.is_admin(2)) then
    raise exception 'forbidden';
  end if;

  if public.nip_key(p_old_nip) <> public.nip_key(p_nip) and (
       exists (
         select 1 from public.staff_members
         where public.nip_key(nip) = public.nip_key(p_nip)
       )
       or exists (
         select 1 from public.employees
         where public.nip_key(nip) = public.nip_key(p_nip)
       )
     ) then
    raise exception 'nip_taken';
  end if;

  update public.staff_members
     set name = btrim(p_name), nip = btrim(p_nip)
   where role = p_role
     and public.nip_key(nip) = public.nip_key(p_old_nip);
  if not found then raise exception 'not_found'; end if;

  update public.staff_members
     set name = btrim(p_name)
   where public.nip_key(nip) = public.nip_key(p_old_nip);

  if public.nip_key(p_old_nip) <> public.nip_key(p_nip) then
    update public.employee_links set nip = btrim(p_nip)
     where public.nip_key(nip) = public.nip_key(p_old_nip);
    update public.staff_members set nip = btrim(p_nip)
     where public.nip_key(nip) = public.nip_key(p_old_nip);
    update public.unit_heads set nip = btrim(p_nip)
     where public.nip_key(nip) = public.nip_key(p_old_nip);
    update public.employees set nip = btrim(p_nip)
     where public.nip_key(nip) = public.nip_key(p_old_nip);
  end if;

  update public.employees
     set name = btrim(p_name), updated_at = now()
   where public.nip_key(nip) = public.nip_key(p_nip);
  update public.unit_heads set name = btrim(p_name)
   where public.nip_key(nip) = public.nip_key(p_nip);
end
$$;

create or replace function public.admin_delete_staff(p_role text, p_nip text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(p_role, '') not in ('admin', 'correspondence', 'approver') then
    raise exception 'invalid_role';
  end if;

  if p_role = 'admin' then
    if not public.is_admin(2) then raise exception 'forbidden'; end if;
  elsif not (public.is_admin(1) or public.is_admin(2)) then
    raise exception 'forbidden';
  end if;

  if p_role = 'admin' and exists (
    select 1 from public.staff_members
    where role = 'admin' and sort <= 2
      and public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'protected_admin';
  end if;

  if p_role = 'approver' and not public.is_admin(1) and exists (
    select 1 from public.staff_members
    where role = 'approver' and sort <= 11
      and public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'protected_staff';
  end if;

  if p_role = 'correspondence' and not public.is_admin(1) and exists (
    select 1 from public.staff_members
    where role = 'correspondence' and sort <= 5
      and public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'protected_staff';
  end if;

  if exists (
    select 1 from public.unit_heads
    where public.nip_key(nip) = public.nip_key(p_nip)
  ) then
    raise exception 'unit_head';
  end if;

  delete from public.staff_members
   where role = p_role and public.nip_key(nip) = public.nip_key(p_nip);
end
$$;

create or replace function public.admin_save_unit_heads(p_rows jsonb)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_nip text;
  v_name text;
  v_title text;
  v_codes text[] := array['K', 'B', 'H', 'L', 'A', 'R', 'P', 'M', 'S', 'E', 'T', 'I'];
begin
  if not (public.is_admin(1) or public.is_admin(2)) then
    raise exception 'forbidden';
  end if;

  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'invalid_unit_heads';
  end if;
  if jsonb_array_length(p_rows) <> cardinality(v_codes) then
    raise exception 'invalid_unit_heads';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_rows) as x(code text, nip text)
    where x.code is null or not (x.code = any(v_codes))
  ) or (
    select count(distinct x.code)
    from jsonb_to_recordset(p_rows) as x(code text, nip text)
  ) <> cardinality(v_codes) then
    raise exception 'invalid_unit_heads';
  end if;

  for r in
    select x.code, x.nip
    from jsonb_to_recordset(p_rows) as x(code text, nip text)
  loop
    if public.nip_key(r.nip) = '' then
      insert into public.unit_heads (code, nip, name)
      values (r.code, '', '')
      on conflict (code) do update set nip = excluded.nip, name = excluded.name;
      continue;
    end if;

    select e.nip, e.name, e.jabatan
      into v_nip, v_name, v_title
      from public.employees e
     where public.nip_key(e.nip) = public.nip_key(r.nip)
     limit 1;
    if not found then raise exception 'employee_not_found'; end if;

    if exists (
      select 1 from public.staff_members s
      where public.nip_key(s.nip) = public.nip_key(v_nip)
        and s.role <> 'approver'
    ) then
      raise exception 'staff_role_conflict';
    end if;

    insert into public.unit_heads (code, nip, name)
    values (r.code, v_nip, v_name)
    on conflict (code) do update set nip = excluded.nip, name = excluded.name;

    insert into public.staff_members (nip, role, name, title, sort)
    values (
      v_nip, 'approver', v_name, coalesce(v_title, ''),
      (select coalesce(max(sort), 0) + 1 from public.staff_members where role = 'approver')
    )
    on conflict (nip, role) do update
      set name = excluded.name, title = excluded.title;
  end loop;
end
$$;

revoke all on function public.admin_add_staff(text, text, text, text) from public, anon;
revoke all on function public.admin_update_staff(text, text, text, text) from public, anon;
revoke all on function public.admin_delete_staff(text, text) from public, anon;
revoke all on function public.admin_save_unit_heads(jsonb) from public, anon;

grant execute on function public.admin_add_staff(text, text, text, text) to authenticated;
grant execute on function public.admin_update_staff(text, text, text, text) to authenticated;
grant execute on function public.admin_delete_staff(text, text) to authenticated;
grant execute on function public.admin_save_unit_heads(jsonb) to authenticated;
