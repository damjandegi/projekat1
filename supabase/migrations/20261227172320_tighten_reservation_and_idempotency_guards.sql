-- Bind idempotency keys to the originating table token and make reservation ownership immutable.
do $$
declare
  v_definition text;
  v_old text := 'v_payload_hash := encode(extensions.digest(p_items::text || '':'' || coalesce(p_expected_total::text, ''legacy''), ''sha256''), ''hex'');';
  v_new text := 'v_payload_hash := encode(extensions.digest(v_token_hash || '':'' || p_items::text || '':'' || coalesce(p_expected_total::text, ''legacy''), ''sha256''), ''hex'');';
begin
  select pg_get_functiondef('private.create_guest_order_core(text,jsonb,uuid,numeric)'::regprocedure) into v_definition;
  if position(v_old in v_definition)=0 then raise exception 'Expected idempotency hash expression not found; aborting migration.'; end if;
  execute replace(v_definition,v_old,v_new);
end $$;

create or replace function private.touch_reservation_updated_at()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.venue_id is distinct from old.venue_id or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
    raise exception 'Osnovni podaci rezervacije ne mogu se menjati.';
  end if;
  new.updated_at=now();
  return new;
end; $$;

create index if not exists guest_order_requests_order_id_idx on public.guest_order_requests(order_id);
create index if not exists reservations_created_by_idx on public.reservations(created_by);
create index if not exists reservations_venue_table_idx on public.reservations(venue_id,table_id);
