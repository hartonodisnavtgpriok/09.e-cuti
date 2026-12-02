-- Admin 2 test mode must never grant Admin 1 privileges.
create or replace function public.is_admin(p_sort integer default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff_members s
    where s.role = 'admin'
      and public.nip_key(s.nip) = public.nip_key(public.my_nip())
      and (p_sort is null or s.sort = p_sort)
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
  elsif p_role in ('approver', 'correspondence') then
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
