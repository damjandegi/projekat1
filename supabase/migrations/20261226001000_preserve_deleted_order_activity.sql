alter table public.order_activity alter column order_id drop not null;
alter table public.order_activity drop constraint if exists order_activity_order_id_fkey;
alter table public.order_activity
  add constraint order_activity_order_id_fkey
  foreign key (order_id) references public.orders(id) on delete set null;

alter table public.order_activity drop constraint if exists order_activity_action_check;
alter table public.order_activity
  add constraint order_activity_action_check
  check (action = any (array['created','accepted','preparing','completed','payment','cancelled','status_changed','deleted']::text[]));

create or replace function public.audit_order_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.order_activity(venue_id,order_id,user_id,action,old_value,new_value)
  values (
    old.venue_id,
    old.id,
    auth.uid(),
    'deleted',
    old.table_number,
    coalesce(old.status,'') || ' · ' || coalesce(old.total,0)::text
  );
  return old;
end;
$$;

revoke all on function public.audit_order_delete() from public, anon, authenticated;
drop trigger if exists audit_order_delete on public.orders;
create trigger audit_order_delete
before delete on public.orders
for each row execute function public.audit_order_delete();
