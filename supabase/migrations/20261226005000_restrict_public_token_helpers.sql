-- Restrict helper RPCs that are not part of the public guest ordering flow.
-- is_owner() is used by an authenticated-only profiles RLS policy, so retain
-- EXECUTE for authenticated users while removing inherited public/anon access.
REVOKE EXECUTE ON FUNCTION public.is_owner() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_owner() TO authenticated;

-- The frontends use get_guest_menu/create_guest_order/create_guest_request.
-- validate_table_token() is unused and exposes internal table identifiers.
REVOKE EXECUTE ON FUNCTION public.validate_table_token(text) FROM PUBLIC, anon, authenticated;

-- Remove unused legacy RPC overloads from the public API surface.
-- Neither frontend calls these functions; staff ordering now uses the scoped
-- order/status flow, and QR guest ordering uses the dedicated token RPCs.
REVOKE EXECUTE ON FUNCTION public.current_user_role() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.create_staff_order(text, jsonb, boolean) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.create_staff_order(uuid, uuid, jsonb, boolean) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.create_table_access_token(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- Reject NULL request types explicitly. In PL/pgSQL, "NULL NOT IN (...)" is
-- NULL (not TRUE), so the previous guard could allow an empty guest request.
CREATE OR REPLACE FUNCTION public.create_guest_request(p_token text, p_request_type text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_venue_id uuid;
  v_table_id uuid;
  v_table_number text;
  v_order_id uuid;
begin
  if p_request_type is null or p_request_type not in ('racun','konobar') then
    raise exception 'Nepoznat zahtev.';
  end if;
  if p_token is null or p_token !~ '^[0-9a-fA-F]{64}$' then
    raise exception 'Neispravan QR/NFC kod.';
  end if;
  select t.venue_id,t.table_id,vt.table_number
    into v_venue_id,v_table_id,v_table_number
  from public.table_access_tokens t
  join public.venue_tables vt on vt.id=t.table_id and vt.venue_id=t.venue_id
  join public.venues v on v.id=t.venue_id
  where t.token_hash=encode(extensions.digest(p_token,'sha256'),'hex')
    and t.is_active=true and t.revoked_at is null
    and (t.expires_at is null or t.expires_at>now())
    and vt.is_active=true and v.is_active=true
  limit 1;
  if not found then raise exception 'QR/NFC kod nije validan ili je istekao.'; end if;

  insert into public.orders(venue_id,table_id,table_number,items,total,status,is_partner,request_type,updated_at)
  values(v_venue_id,v_table_id,v_table_number,'[]'::jsonb,0,'novo',false,p_request_type,now())
  returning id into v_order_id;

  insert into public.order_activity(venue_id,order_id,user_id,action,old_value,new_value)
  values(v_venue_id,v_order_id,null,'created',null,'zahtev:'||p_request_type);

  return v_order_id;
end;
$function$;
