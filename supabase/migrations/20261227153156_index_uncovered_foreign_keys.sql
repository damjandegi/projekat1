create index if not exists business_archives_created_by_idx on public.business_archives(created_by);
create index if not exists cash_shifts_closed_by_idx on public.cash_shifts(closed_by);
create index if not exists cash_shifts_opened_by_idx on public.cash_shifts(opened_by);
create index if not exists inventory_movements_created_by_idx on public.inventory_movements(created_by);
create index if not exists inventory_recipes_stock_fk_idx on public.inventory_recipes(venue_id, inventory_item_id);
create index if not exists order_activity_user_id_idx on public.order_activity(user_id);
create index if not exists orders_accepted_by_idx on public.orders(accepted_by);
create index if not exists orders_last_updated_by_idx on public.orders(last_updated_by);
create index if not exists venue_members_user_id_idx on public.venue_members(user_id);
