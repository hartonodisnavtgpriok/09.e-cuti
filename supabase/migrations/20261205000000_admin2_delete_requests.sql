-- Only Admin 2 may delete any request; owners may still delete their own unsent drafts.
drop policy if exists leave_requests_normal_delete on public.leave_requests;
create policy leave_requests_normal_delete on public.leave_requests for delete to authenticated
  using (
    public.is_admin(2) or (
      public.leave_request_is_owner(data) and data ->> 'status' in ('draft', 'pending_direct')
    )
  );
