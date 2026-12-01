-- Normal accounts use their server-linked NIP; the existing Admin 2 test
-- session policies remain independent of these normal-account policies.
begin;

revoke truncate on public.leave_requests from anon, authenticated;

-- Applicants need the NIPs of their visible unit heads for notifications.
drop policy if exists staff_members_select on public.staff_members;
create policy staff_members_select on public.staff_members for select to authenticated
  using (
    public.is_staff() or public.nip_key(nip) = public.nip_key(public.my_nip())
    or (role = 'approver' and exists (
      select 1 from public.unit_heads h where public.nip_key(h.nip) = public.nip_key(staff_members.nip)
        and public.nip_key(h.nip) <> ''
    ))
  );

create or replace function public.leave_request_is_owner(p_data jsonb)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.nip_key(public.my_nip()) <> ''
    and public.nip_key(coalesce(nullif(p_data ->> 'requestedBy', ''), p_data ->> 'nip'))
        = public.nip_key(public.my_nip())
$$;

create or replace function public.leave_request_valid_identity(p_data jsonb)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.employees e
    where public.nip_key(e.nip) <> ''
      and public.nip_key(e.nip) = public.nip_key(public.my_nip())
      and public.nip_key(p_data ->> 'nip') = public.nip_key(e.nip)
      and public.nip_key(p_data ->> 'requestedBy') = public.nip_key(e.nip)
      and p_data ->> 'name' = e.name
      and p_data ->> 'jabatan' = e.jabatan
      and p_data ->> 'unitCode' = e.unit_code
      and p_data ->> 'unit' = coalesce((jsonb_build_object(
        'S', 'SUBBAGIAN SDM DAN UMUM', 'T', 'UNIT PENGEMBANGAN USAHA',
        'E', 'SUBBAGIAN PERENCANAAN DAN KEUANGAN', 'I', 'SATUAN PEMERIKSAAN INTERN',
        'P', 'SEKSI LAYANAN ALUR PELAYARAN', 'M', 'SEKSI LAYANAN TELKOMPEL',
        'R', 'SEKSI LAYANAN SBNP', 'A', 'SEKSI LAYANAN ARMADA',
        'B', 'BAGIAN KEUANGAN DAN UMUM', 'H', 'BIDANG LAYANAN ALUR PELAYARAN DAN TELKOMPEL',
        'L', 'BIDANG LAYANAN SBNP DAN ARMADA', 'K', 'DISTRIK NAVIGASI TIPE B TANJUNG PRIOK'
      )) ->> e.unit_code, e.unit_code, '')
  )
$$;

create or replace function public.leave_request_approver_name()
returns text language sql stable security definer set search_path = '' as $$
  select s.name
  from public.staff_members s
  where s.role = 'approver'
    and public.nip_key(public.my_nip()) <> ''
    and public.nip_key(s.nip) = public.nip_key(public.my_nip())
    and (select count(*) from public.staff_members x
         where x.role = 'approver' and x.name = s.name) = 1
$$;

create or replace function public.leave_request_is_correspondence()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.staff_members s where s.role = 'correspondence'
      and public.nip_key(public.my_nip()) <> ''
      and public.nip_key(s.nip) = public.nip_key(public.my_nip())
  )
$$;

create or replace function public.leave_request_visible(p_data jsonb)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.leave_request_is_owner(p_data)
    or public.is_admin(1)
    or (
      public.leave_request_approver_name() is not null
      and (
        (p_data ->> 'status' <> 'draft' and public.leave_request_approver_name() in
          (p_data ->> 'firstApprover', p_data ->> 'secondApprover'))
        or p_data ->> 'returnedBy' = public.leave_request_approver_name()
      )
    )
    or (
      public.leave_request_is_correspondence()
      and p_data ->> 'status' in ('pending_correspondence', 'pending_admin_issue', 'issued')
    )
$$;

create or replace function public.leave_request_valid_route(p_data jsonb)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  e public.employees%rowtype;
  h jsonb;
  n jsonb;
  v_first text := '';
  v_second text := '';
  v_code text;
  v_up text;
  v_me text := public.nip_key(public.my_nip());
  v_is_head boolean;
begin
  select * into e from public.employees where public.nip_key(nip) = v_me;
  if not found or v_me = '' then return false; end if;
  select coalesce(jsonb_object_agg(code, name), '{}'::jsonb),
         coalesce(jsonb_object_agg(code, nip), '{}'::jsonb)
    into h, n from public.unit_heads;
  v_code := e.unit_code;
  v_up := case v_code when 'S' then 'B' when 'E' then 'B' when 'T' then 'B'
    when 'I' then 'K' when 'P' then 'H' when 'M' then 'H'
    when 'R' then 'L' when 'A' then 'L' when 'H' then 'K'
    when 'L' then 'K' when 'B' then 'K' else null end;
  v_is_head := public.nip_key(n ->> v_code) <> '' and public.nip_key(n ->> v_code) = v_me;

  if public.nip_key(n ->> 'K') = v_me then
    return false;
  elsif e.jabatan ~* '^(Nakhoda\s+Kapal|Manager\s+Bengkel)\M' then
    v_first := coalesce(h ->> 'K', '');
  elsif e.jabatan ~* '^(Manager\s+(VTS|SROP)|Kasrop)\M' then
    v_first := coalesce(nullif(h ->> v_code, ''), h ->> v_up, '');
    v_second := coalesce(h ->> 'K', '');
  elsif exists (
    select 1 from jsonb_each_text(n) x where x.key in ('B', 'H', 'L', 'T', 'I')
      and public.nip_key(x.value) <> '' and public.nip_key(x.value) = v_me
  ) then
    v_first := coalesce(h ->> 'K', '');
  elsif v_code in ('S', 'E') then
    if v_is_head or coalesce(h ->> v_code, '') = '' then
      v_first := coalesce(nullif(h ->> 'B', ''), h ->> 'K', '');
      v_second := case when coalesce(h ->> 'B', '') <> '' then coalesce(h ->> 'K', '') else '' end;
    else
      v_first := coalesce(h ->> v_code, '');
      v_second := coalesce(nullif(h ->> 'B', ''), h ->> 'K', '');
    end if;
  elsif v_code in ('T', 'I') then
    v_first := coalesce(nullif(h ->> v_code, ''), h ->> 'K', '');
    v_second := case when coalesce(h ->> v_code, '') <> '' then coalesce(h ->> 'K', '') else '' end;
  elsif v_code in ('P', 'M', 'R', 'A') then
    if v_is_head then
      v_first := coalesce(h ->> case when v_code in ('P', 'M') then 'H' else 'L' end, '');
      v_second := coalesce(h ->> 'K', '');
    else
      v_first := coalesce(nullif(h ->> v_code, ''),
        h ->> case when v_code in ('P', 'M') then 'H' else 'L' end, '');
      v_second := coalesce(h ->> 'B', '');
    end if;
  elsif v_code in ('B', 'H', 'L') then
    v_first := coalesce(h ->> v_code, '');
    v_second := coalesce(h ->> 'K', '');
  else
    v_first := coalesce(h ->> e.atasan_code, '');
  end if;

  return v_first <> ''
    and p_data ->> 'firstApprover' = v_first
    and coalesce(p_data ->> 'secondApprover', '') = v_second
    and p_data ->> 'atasan' = v_first
    and public.nip_key(p_data ->> 'atasanNip') = public.nip_key(
      (select s.nip from public.staff_members s where s.role = 'approver' and s.name = v_first limit 1))
    and (select count(*) = 1 from public.staff_members where role = 'approver' and name = v_first)
    and (v_second = '' or
      (select count(*) = 1 from public.staff_members where role = 'approver' and name = v_second));
end
$$;

revoke all on function public.leave_request_is_owner(jsonb),
  public.leave_request_valid_identity(jsonb), public.leave_request_approver_name(), public.leave_request_is_correspondence(),
  public.leave_request_visible(jsonb), public.leave_request_valid_route(jsonb) from public, anon;
grant execute on function public.leave_request_is_owner(jsonb),
  public.leave_request_valid_identity(jsonb), public.leave_request_approver_name(), public.leave_request_is_correspondence(),
  public.leave_request_visible(jsonb), public.leave_request_valid_route(jsonb) to authenticated;

drop policy if exists leave_requests_normal_select on public.leave_requests;
create policy leave_requests_normal_select on public.leave_requests for select to authenticated
  using (public.leave_request_visible(data));
drop policy if exists leave_requests_normal_insert on public.leave_requests;
create policy leave_requests_normal_insert on public.leave_requests for insert to authenticated
  with check (public.leave_request_is_owner(data));
drop policy if exists leave_requests_normal_update on public.leave_requests;
create policy leave_requests_normal_update on public.leave_requests for update to authenticated
  using (public.leave_request_visible(data))
  with check (public.leave_request_visible(data));
drop policy if exists leave_requests_normal_delete on public.leave_requests;
create policy leave_requests_normal_delete on public.leave_requests for delete to authenticated
  using (public.is_admin(1) or (
    public.leave_request_is_owner(data) and data ->> 'status' in ('draft', 'pending_direct')
  ));

-- RLS controls which rows can be reached; this trigger controls old-to-new
-- transitions and prevents direct REST writes from bypassing the workflow.
create or replace function public.enforce_leave_request_workflow()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_actor text := public.leave_request_approver_name();
  v_corr text;
  v_old jsonb;
  v_new jsonb := new.data;
  v_input_keys text[] := array[
    'id', 'name', 'type', 'start', 'end', 'reason', 'nip', 'masa', 'jabatan',
    'alamat', 'telp', 'atasan', 'atasanNip', 'sig', 'signatureProvided', 'unit',
    'unitCode', 'firstApprover', 'firstApproverPosition', 'secondApprover',
    'secondApproverPosition', 'status', 'createdAt', 'updatedAt', 'requestedBy', 'attachments'
  ];
  v_keys text[];
begin
  if auth.uid() is null or public.is_admin(1)
     or (public.is_admin(2) and exists (select 1 from public.admin2_test_context())) then
    return new;
  end if;
  if jsonb_typeof(v_new) is distinct from 'object' or v_new ->> 'id' is distinct from new.id then
    raise exception 'invalid_request';
  end if;

  if tg_op = 'INSERT' then
    if public.leave_request_valid_identity(v_new)
       and v_new ->> 'status' in ('draft', 'pending_direct')
       and v_new - v_input_keys = '{}'::jsonb
       and (v_new ->> 'status' = 'draft' or public.leave_request_valid_route(v_new)) then
      return new;
    end if;
    raise exception 'forbidden_request_insert';
  end if;

  v_old := old.data;
  if old.id is distinct from new.id then raise exception 'forbidden_request_update'; end if;
  if public.leave_request_is_owner(v_old) and v_old ->> 'status' = 'draft'
     and public.leave_request_valid_identity(v_new)
     and v_new ->> 'status' in ('draft', 'pending_direct')
     and (v_new - v_input_keys) <@ (v_old - v_input_keys)
     and (v_new ->> 'status' = 'draft' or public.leave_request_valid_route(v_new)) then
    return new;
  end if;

  if v_actor is not null and v_old ->> 'status' = 'pending_direct'
     and v_old ->> 'firstApprover' = v_actor then
    if v_new ->> 'status' = (case when coalesce(v_old ->> 'secondApprover', '') <> ''
          then 'pending_next' else 'pending_correspondence' end)
       and v_new ->> 'firstApprovedBy' = v_actor and v_new ? 'firstApprovedAt' then
      v_keys := array['status', 'firstNote', 'firstDecision', 'firstApprovedAt', 'firstApprovedBy',
        'originalStart', 'originalEnd', 'start', 'end', 'datesChangedBy',
        'firstApproverPosition', 'secondApproverPosition'];
      if v_old - v_keys = v_new - v_keys then return new; end if;
    elsif v_new ->> 'status' = 'draft' and v_new ->> 'returnedBy' = v_actor and v_new ? 'returnedAt' then
      v_keys := array['status', 'returnedBy', 'returnedAt', 'returnedNote', 'updatedAt',
        'firstApproverPosition', 'secondApproverPosition'];
      if v_old - v_keys = v_new - v_keys then return new; end if;
    elsif v_new ->> 'status' = 'rejected' and v_new ->> 'rejectedBy' = v_actor
       and v_new ->> 'rejectedStage' = 'first' and v_new ? 'rejectedAt' then
      v_keys := array['status', 'rejectedBy', 'rejectedStage', 'rejectedAt',
        'firstApproverPosition', 'secondApproverPosition'];
      if v_old - v_keys = v_new - v_keys then return new; end if;
    end if;
  end if;

  if v_actor is not null and v_old ->> 'status' = 'pending_next'
     and v_old ->> 'secondApprover' = v_actor then
    if v_new ->> 'status' = 'pending_correspondence'
       and v_new ->> 'secondApprovedBy' = v_actor and v_new ? 'secondApprovedAt' then
      v_keys := array['status', 'secondApprovedAt', 'secondApprovedBy',
        'firstApproverPosition', 'secondApproverPosition'];
      if v_old - v_keys = v_new - v_keys then return new; end if;
    elsif v_new ->> 'status' = 'rejected' and v_new ->> 'rejectedBy' = v_actor
       and v_new ->> 'rejectedStage' = 'second' and v_new ? 'rejectedAt' then
      v_keys := array['status', 'rejectedBy', 'rejectedStage', 'rejectedAt',
        'firstApproverPosition', 'secondApproverPosition'];
      if v_old - v_keys = v_new - v_keys then return new; end if;
    end if;
  end if;

  if public.leave_request_is_correspondence() and v_old ->> 'status' = 'pending_correspondence' then
    select name into v_corr from public.staff_members
      where role = 'correspondence' and public.nip_key(nip) = public.nip_key(public.my_nip());
    v_keys := array['status', 'letterNumberPart', 'letterNumber', 'letterNumberIssuedAt',
      'correspondenceOfficer', 'firstApproverPosition', 'secondApproverPosition'];
    if v_old - v_keys = v_new - v_keys
       and v_new ->> 'status' = 'pending_admin_issue'
       and v_new ->> 'correspondenceOfficer' = v_corr
       and coalesce(v_new ->> 'letterNumber', '') <> ''
       and v_new ? 'letterNumberIssuedAt' then return new; end if;
  end if;
  raise exception 'forbidden_request_update';
end
$$;
revoke all on function public.enforce_leave_request_workflow() from public, anon, authenticated;
drop trigger if exists enforce_leave_request_workflow on public.leave_requests;
create trigger enforce_leave_request_workflow
  before insert or update on public.leave_requests
  for each row execute function public.enforce_leave_request_workflow();

commit;
