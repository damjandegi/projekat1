create or replace function public.delete_archived_orders(p_archive_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_venue_id uuid;
  v_ids uuid[];
  v_activity_ids uuid[];
  v_shift_ids uuid[];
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

  select coalesce(array_agg((item->>'id')::uuid), array[]::uuid[])
    into v_activity_ids
  from public.business_archives a
  cross join lateral jsonb_array_elements(coalesce(a.snapshot->'activity','[]'::jsonb)) item
  where a.id = p_archive_id;

  select coalesce(array_agg((item->>'id')::uuid), array[]::uuid[])
    into v_shift_ids
  from public.business_archives a
  cross join lateral jsonb_array_elements(coalesce(a.snapshot->'shifts','[]'::jsonb)) item
  where a.id = p_archive_id;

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
  where venue_id = v_venue_id
    and (id = any(v_activity_ids) or order_id = any(v_ids));

  delete from public.order_payments
  where venue_id = v_venue_id and order_id = any(v_ids);

  delete from public.cash_shifts
  where venue_id = v_venue_id and id = any(v_shift_ids) and closed_at is not null;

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
