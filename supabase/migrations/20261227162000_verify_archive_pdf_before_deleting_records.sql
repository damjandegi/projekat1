-- Require a real private PDF and a complete, count-matched snapshot before any archived rows can be deleted.
CREATE OR REPLACE FUNCTION public.delete_archived_orders(p_archive_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_venue_id uuid;
  v_pdf_path text;
  v_snapshot jsonb;
  v_ids uuid[] := array[]::uuid[];
  v_activity_ids uuid[] := array[]::uuid[];
  v_shift_ids uuid[] := array[]::uuid[];
  v_expected integer := 0;
  v_found integer := 0;
  v_deleted integer := 0;
begin
  if (select auth.uid()) is null then
    raise exception 'Potrebna je prijava.';
  end if;

  select a.venue_id, a.pdf_path, a.snapshot
    into v_venue_id, v_pdf_path, v_snapshot
  from public.business_archives a
  where a.id = p_archive_id;

  if v_venue_id is null then
    raise exception 'Arhiva nije pronađena.';
  end if;

  if not public.has_venue_role(v_venue_id, array['owner','admin']::text[]) then
    raise exception 'Nemate dozvolu za arhiviranje podataka.';
  end if;

  if v_pdf_path is null
     or split_part(v_pdf_path, '/', 1) <> v_venue_id::text
     or not exists (
       select 1
       from storage.objects so
       where so.bucket_id = 'pos-archives'
         and so.name = v_pdf_path
     ) then
    raise exception 'PDF arhiva nije pronađena u privatnom skladištu. Ništa nije obrisano.';
  end if;

  if jsonb_typeof(v_snapshot->'orders') <> 'array'
     or jsonb_typeof(v_snapshot->'payments') <> 'array'
     or jsonb_typeof(v_snapshot->'activity') <> 'array'
     or jsonb_typeof(v_snapshot->'shifts') <> 'array' then
    raise exception 'Arhivski zapis nije potpun. Ništa nije obrisano.';
  end if;

  if jsonb_array_length(v_snapshot->'orders') <> (
       select a.order_count from public.business_archives a where a.id = p_archive_id
     )
     or jsonb_array_length(v_snapshot->'payments') <> (
       select a.payment_count from public.business_archives a where a.id = p_archive_id
     )
     or jsonb_array_length(v_snapshot->'activity') <> (
       select a.activity_count from public.business_archives a where a.id = p_archive_id
     ) then
    raise exception 'Broj zapisa u arhivi se ne poklapa sa evidencijom. Ništa nije obrisano.';
  end if;

  select coalesce(array_agg((item->>'id')::uuid), array[]::uuid[]), count(*)::integer
    into v_ids, v_expected
  from jsonb_array_elements(v_snapshot->'orders') item;

  select coalesce(array_agg((item->>'id')::uuid), array[]::uuid[])
    into v_activity_ids
  from jsonb_array_elements(v_snapshot->'activity') item;

  select coalesce(array_agg((item->>'id')::uuid), array[]::uuid[])
    into v_shift_ids
  from jsonb_array_elements(v_snapshot->'shifts') item;

  if v_expected = 0 and cardinality(v_activity_ids) = 0 and cardinality(v_shift_ids) = 0 then
    raise exception 'Arhiva nema podataka za čišćenje.';
  end if;

  select count(*)::integer into v_found
  from public.orders o
  where o.id = any(v_ids)
    and o.venue_id = v_venue_id
    and o.status = 'zavrseno'
    and o.request_type is null;

  if v_found <> v_expected and v_found <> 0 then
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

  if v_found = v_expected and v_deleted <> v_expected then
    raise exception 'Broj obrisanih porudžbina nije očekivan. Transakcija je poništena.';
  end if;

  return v_deleted;
end;
$function$;
