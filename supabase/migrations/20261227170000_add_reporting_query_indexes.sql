create index if not exists orders_venue_created_at_idx
  on public.orders (venue_id, created_at desc);

create index if not exists order_activity_venue_created_at_idx
  on public.order_activity (venue_id, created_at desc);

create index if not exists cash_shifts_venue_opened_at_idx
  on public.cash_shifts (venue_id, opened_at desc);
