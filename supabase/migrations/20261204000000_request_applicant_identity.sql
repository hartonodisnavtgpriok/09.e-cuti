begin;

create or replace function public.enforce_request_applicant_identity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_nip text;
begin
  if auth.uid() is null then return new; end if;

  if tg_op = 'INSERT' or (old.data ->> 'status' = 'draft'
      and new.data ->> 'status' in ('draft', 'pending_direct')) then
    select target_nip into v_nip from public.admin2_test_context();
    v_nip := public.nip_key(coalesce(v_nip, public.my_nip()));

    if v_nip = '' or not exists (
      select 1 from public.employees e
      where public.nip_key(e.nip) = v_nip
        and public.nip_key(new.data ->> 'nip') = v_nip
        and public.nip_key(new.data ->> 'requestedBy') = v_nip
        and new.data ->> 'name' = e.name
    ) or (tg_op = 'UPDATE' and public.nip_key(
      coalesce(nullif(old.data ->> 'requestedBy', ''), old.data ->> 'nip')
    ) <> v_nip) then
      if tg_op = 'INSERT' then raise exception 'forbidden_request_insert'; end if;
      raise exception 'forbidden_request_update';
    end if;
  end if;
  return new;
end
$$;

drop trigger if exists enforce_request_applicant_identity on public.leave_requests;
create trigger enforce_request_applicant_identity
  before insert or update on public.leave_requests
  for each row execute function public.enforce_request_applicant_identity();

commit;
