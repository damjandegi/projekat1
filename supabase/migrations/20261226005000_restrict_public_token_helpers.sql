-- Restrict helper RPCs that are not part of the public guest ordering flow.
-- is_owner() is used by an authenticated-only profiles RLS policy, so retain
-- EXECUTE for authenticated users while removing inherited public/anon access.
REVOKE EXECUTE ON FUNCTION public.is_owner() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_owner() TO authenticated;

-- The frontends use get_guest_menu/create_guest_order/create_guest_request.
-- validate_table_token() is unused and exposes internal table identifiers.
REVOKE EXECUTE ON FUNCTION public.validate_table_token(text) FROM PUBLIC, anon, authenticated;
