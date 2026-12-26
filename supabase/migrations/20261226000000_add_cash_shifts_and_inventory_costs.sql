alter table public.inventory_items
  add column if not exists cost_price numeric(12,4),
  add constraint inventory_items_cost_price_nonnegative
    check (cost_price is null or cost_price >= 0);

create table if not exists public.cash_shifts (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references public.venues(id) on delete cascade,
  opened_by uuid not null references auth.users(id),
  closed_by uuid references auth.users(id),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  opening_cash numeric(12,2) not null default 0 check (opening_cash >= 0),
  cash_sales numeric(12,2),
  expected_cash numeric(12,2),
  counted_cash numeric(12,2),
  difference numeric(12,2),
  status text not null default 'open' check (status in ('open','closed')),
  notes text,
  constraint cash_shifts_close_fields_check check (
    (status = 'open' and closed_at is null and closed_by is null and counted_cash is null)
    or
    (status = 'closed' and closed_at is not null and closed_by is not null and counted_cash is not null)
  )
);

create unique index if not exists cash_shifts_one_open_per_venue
  on public.cash_shifts(venue_id) where status = 'open';

alter table public.cash_shifts enable row level security;
revoke all on public.cash_shifts from anon, authenticated;
grant select on public.cash_shifts to authenticated;

drop policy if exists "Venue members can view cash shifts" on public.cash_shifts;
create policy "Venue members can view cash shifts"
  on public.cash_shifts for select to authenticated
  using (public.has_venue_role(venue_id, array['owner','admin','staff']::text[]));

create or replace function public.open_cash_shift(p_venue_id uuid, p_opening_cash numeric default 0)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shift_id uuid;
begin
  if auth.uid() is null then raise exception 'Morate biti prijavljeni'; end if;
  if p_opening_cash is null or p_opening_cash < 0 then raise exception 'Početni iznos ne može biti negativan'; end if;
  if not public.has_venue_role(p_venue_id, array['owner','admin','staff']::text[]) then
    raise exception 'Nemate dozvolu za otvaranje smene';
  end if;

  insert into public.cash_shifts(venue_id, opened_by, opening_cash)
  values (p_venue_id, auth.uid(), round(p_opening_cash,2))
  returning id into v_shift_id;

  return v_shift_id;
exception
  when unique_violation then
    raise exception 'Za ovaj lokal već postoji otvorena smena';
end;
$$;

create or replace function public.close_cash_shift(p_shift_id uuid, p_counted_cash numeric, p_notes text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_shift public.cash_shifts%rowtype;
  v_sales numeric(12,2);
  v_expected numeric(12,2);
begin
  if auth.uid() is null then raise exception 'Morate biti prijavljeni'; end if;
  if p_counted_cash is null or p_counted_cash < 0 then raise exception 'Prebrojani iznos ne može biti negativan'; end if;

  select * into v_shift from public.cash_shifts where id = p_shift_id for update;
  if not found then raise exception 'Smena nije pronađena'; end if;
  if not public.has_venue_role(v_shift.venue_id, array['owner','admin','staff']::text[]) then
    raise exception 'Nemate dozvolu za zatvaranje smene';
  end if;
  if v_shift.status <> 'open' then raise exception 'Smena je već zatvorena'; end if;

  select coalesce(sum(p.amount),0)::numeric(12,2)
    into v_sales
  from public.order_payments p
  where p.venue_id = v_shift.venue_id
    and p.payment_method = 'kes'
    and p.created_at >= v_shift.opened_at
    and p.created_at <= now();

  v_expected := round(v_shift.opening_cash + v_sales,2);

  update public.cash_shifts
  set closed_by = auth.uid(),
      closed_at = now(),
      cash_sales = v_sales,
      expected_cash = v_expected,
      counted_cash = round(p_counted_cash,2),
      difference = round(p_counted_cash - v_expected,2),
      status = 'closed',
      notes = nullif(trim(coalesce(p_notes,'')),'')
  where id = p_shift_id;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'cash_sales', v_sales,
    'expected_cash', v_expected,
    'counted_cash', round(p_counted_cash,2),
    'difference', round(p_counted_cash - v_expected,2)
  );
end;
$$;

revoke all on function public.open_cash_shift(uuid,numeric) from public, anon;
revoke all on function public.close_cash_shift(uuid,numeric,text) from public, anon;
grant execute on function public.open_cash_shift(uuid,numeric) to authenticated;
grant execute on function public.close_cash_shift(uuid,numeric,text) to authenticated;
