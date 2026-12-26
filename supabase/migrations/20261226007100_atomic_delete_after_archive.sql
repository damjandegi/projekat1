create or replace function public.delete_archived_orders(p_archive_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_venue_id uuid;
  v_ids uuid[];
  v_expected integer;
  v_found integer;
  v_deleted integer;
begin
  if (select auth.uid()) is null then
    raise exception 'Potrebna je prijava.';
  end if;

  select a.venue_id,
         array_agg((item->>'id')::uuid),
         count(*)::integer
    into v_venue_id, v_ids, v_expected
  from public.business_archives a
  cross join lateral jsonb_array_elements(coalesce(a.snapshot->'orders','[]'::jsonb)) item
  where a.id = p_archive_id
    and a.created_by = (select auth.uid())
  group by a.venue_id;

  if v_venue_id is null or coalesce(v_expected,0) = 0 then
    raise exception 'Arhiva nije pronađena ili nema porudžbina.';
  end if;

  if not public.has_venue_role(v_venue_id, array['owner','admin']::text[]) then
    raise exception 'Nemate dozvolu za arhiviranje porudžbina.';
  end if;

  select count(*)::integer into v_found
  from public.orders o
  where o.id = any(v_ids)
    and o.venue_id = v_venue_id
    and o.status = 'zavrseno'
    and o.request_type is null;

  if v_found <> v_expected then
    raise exception 'Porudžbine su se promenile. Ništa nije obrisano; osvežite stranicu.';
  end if;

  delete from public.order_activity
  where venue_id = v_venue_id and order_id = any(v_ids);

  delete from public.order_payments
  where venue_id = v_venue_id and order_id = any(v_ids);

  delete from public.orders
  where venue_id = v_venue_id and id = any(v_ids)
    and status = 'zavrseno' and request_type is null;

  get diagnostics v_deleted = row_count;

  if v_deleted <> v_expected then
    raise exception 'Broj obrisanih porudžbina nije očekivan. Transakcija je poništena.';
  end if;

  return v_deleted;
end;
$function$;

revoke execute on function public.delete_archived_orders(uuid) from public, anon;
grant execute on function public.delete_archived_orders(uuid) to authenticated;

create or replace function public.audit_order_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.venue_id is not null
     and not exists (
       select 1
       from public.business_archives a
       where a.venue_id = old.venue_id
         and exists (
           select 1
           from jsonb_array_elements(coalesce(a.snapshot->'orders','[]'::jsonb)) item
           where item->>'id' = old.id::text
         )
     ) then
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
$function$;
