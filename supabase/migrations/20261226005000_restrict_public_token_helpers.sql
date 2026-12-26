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
