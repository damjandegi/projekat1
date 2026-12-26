create or replace function public.audit_order_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.venue_id is not null then
    insert into public.order_activity(venue_id,order_id,user_id,action,old_value,new_value)
    values (
      old.venue_id,
      old.id,
      auth.uid(),
      'deleted',
      old.table_number,
      coalesce(old.status,'') || ' · ' || coalesce(old.total,0)::text
    );
  end if;
  return old;
end;
$$;
revoke all on function public.audit_order_delete() from public, anon, authenticated;