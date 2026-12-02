begin;

-- Attachments are rendered by approvers, so only inert base64 data URLs are accepted.
create or replace function public.validate_leave_request_attachments()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_att jsonb := new.data -> 'attachments';
  v_item jsonb;
begin
  if v_att is null or v_att = 'null'::jsonb then return new; end if;
  if jsonb_typeof(v_att) <> 'array' then raise exception 'invalid_attachments'; end if;
  for v_item in select value from jsonb_array_elements(v_att) loop
    if jsonb_typeof(v_item) <> 'object'
       or jsonb_typeof(v_item -> 'name') is distinct from 'string'
       or jsonb_typeof(v_item -> 'data') is distinct from 'string'
       or not (
         (v_item ->> 'type' = 'image'
           and v_item ->> 'data' ~ '^data:image/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$')
         or (v_item ->> 'type' = 'pdf'
           and v_item ->> 'data' ~ '^data:application/pdf;base64,[A-Za-z0-9+/=]+$')
       ) then
      raise exception 'invalid_attachments';
    end if;
  end loop;
  return new;
end
$$;

drop trigger if exists validate_leave_request_attachments on public.leave_requests;
create trigger validate_leave_request_attachments
  before insert or update on public.leave_requests
  for each row execute function public.validate_leave_request_attachments();

-- Push notifications may only target people connected to a request the caller can see.
create or replace function public.can_notify_user(p_target uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v_nip text;
begin
  if auth.uid() is null or p_target is null then return false; end if;
  if p_target = auth.uid() or public.is_admin(2) then return true; end if;
  select public.nip_key(l.nip) into v_nip from public.employee_links l where l.user_id = p_target;
  if coalesce(v_nip, '') = '' then return false; end if;
  return exists (
    select 1 from public.leave_requests r
    where public.leave_request_visible(r.data)
      and (
        public.nip_key(coalesce(nullif(r.data ->> 'requestedBy', ''), r.data ->> 'nip')) = v_nip
        or (r.data ->> 'status' <> 'draft' and exists (
          select 1 from public.staff_members s
          where public.nip_key(s.nip) = v_nip
            and (s.role in ('correspondence', 'admin')
              or (s.role = 'approver' and s.name in (r.data ->> 'firstApprover', r.data ->> 'secondApprover')))
        ))
      )
  );
end
$$;
revoke all on function public.can_notify_user(uuid) from public, anon;
grant execute on function public.can_notify_user(uuid) to authenticated;

commit;
