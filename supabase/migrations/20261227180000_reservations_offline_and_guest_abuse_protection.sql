-- Rezervacije, offline idempotentne porudžbine i zaštita od zloupotrebe QR/NFC tokena.
-- Primena na produkcionoj bazi: 2026-12-27.

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

create or replace function private.is_venue_member(p_venue_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.venue_members vm where vm.venue_id=p_venue_id and vm.user_id=(select auth.uid()) and vm.is_active=true); $$;
revoke all on function private.is_venue_member(uuid) from public, anon;
grant execute on function private.is_venue_member(uuid) to authenticated;

create table if not exists public.reservations (
 id uuid primary key default gen_random_uuid(),
 venue_id uuid not null references public.venues(id) on delete cascade,
 table_id uuid,
 guest_name text not null check(length(trim(guest_name)) between 2 and 120),
 phone text check(phone is null or length(phone)<=40),
 party_size integer not null check(party_size between 1 and 30),
 starts_at timestamptz not null,
 duration_minutes integer not null default 90 check(duration_minutes between 30 and 240),
 notes text check(notes is null or length(notes)<=1000),
 status text not null default 'pending' check(status in ('pending','confirmed','seated','completed','cancelled','no_show')),
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 constraint reservations_table_same_venue_fk foreign key(venue_id,table_id) references public.venue_tables(venue_id,id)
);
create index if not exists reservations_venue_starts_at_idx on public.reservations(venue_id,starts_at desc);
create index if not exists reservations_table_starts_at_idx on public.reservations(table_id,starts_at) where table_id is not null;
alter table public.reservations enable row level security;
revoke all on public.reservations from anon;
grant select,insert,update on public.reservations to authenticated;
drop policy if exists reservations_member_select on public.reservations;
create policy reservations_member_select on public.reservations for select to authenticated using((select private.is_venue_member(venue_id)));
drop policy if exists reservations_member_insert on public.reservations;
create policy reservations_member_insert on public.reservations for insert to authenticated with check((select private.is_venue_member(venue_id)) and (created_by is null or created_by=(select auth.uid())));
drop policy if exists reservations_member_update on public.reservations;
create policy reservations_member_update on public.reservations for update to authenticated using((select private.is_venue_member(venue_id))) with check((select private.is_venue_member(venue_id)));

create or replace function private.prevent_reservation_overlap()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 if new.table_id is null or new.status in ('cancelled','no_show','completed') then return new; end if;
 perform pg_advisory_xact_lock(hashtextextended(new.table_id::text,0));
 if exists(select 1 from public.reservations r where r.table_id=new.table_id and r.id is distinct from new.id and r.status not in ('cancelled','no_show','completed') and tstzrange(r.starts_at,r.starts_at+make_interval(mins=>r.duration_minutes),'[)') && tstzrange(new.starts_at,new.starts_at+make_interval(mins=>new.duration_minutes),'[)')) then
  raise exception 'Taj sto je već rezervisan u tom terminu. Izaberi drugi sto ili vreme.';
 end if;
 return new;
end; $$;
revoke all on function private.prevent_reservation_overlap() from public,anon,authenticated;
drop trigger if exists reservations_prevent_overlap on public.reservations;
create trigger reservations_prevent_overlap before insert or update of table_id,starts_at,duration_minutes,status on public.reservations for each row execute function private.prevent_reservation_overlap();

create or replace function private.touch_reservation_updated_at()
returns trigger language plpgsql set search_path = ''
as $$ begin new.updated_at=now(); return new; end; $$;
drop trigger if exists reservations_touch_updated_at on public.reservations;
create trigger reservations_touch_updated_at before update on public.reservations for each row execute function private.touch_reservation_updated_at();

create table if not exists public.guest_action_events(id bigint generated always as identity primary key,token_hash text not null,action text not null check(action in ('order','waiter_request')),created_at timestamptz not null default now());
create index if not exists guest_action_events_rate_idx on public.guest_action_events(token_hash,action,created_at desc);
alter table public.guest_action_events enable row level security;
revoke all on public.guest_action_events from public,anon,authenticated;
create table if not exists public.guest_order_requests(request_id uuid primary key,token_hash text not null,payload_hash text not null,order_id uuid not null references public.orders(id) on delete cascade,created_at timestamptz not null default now());
create index if not exists guest_order_requests_created_at_idx on public.guest_order_requests(created_at);
alter table public.guest_order_requests enable row level security;
revoke all on public.guest_order_requests from public,anon,authenticated;

create or replace function private.check_guest_rate_limit(p_token_hash text,p_action text,p_limit integer,p_window interval)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_token_hash||':'||p_action,0));
 select count(*) into v_count from public.guest_action_events e where e.token_hash=p_token_hash and e.action=p_action and e.created_at>now()-p_window;
 if v_count>=p_limit then raise exception 'Previše zahteva sa ovog stola. Sačekajte malo pa pokušajte ponovo.'; end if;
 insert into public.guest_action_events(token_hash,action) values(p_token_hash,p_action);
 if random()<0.02 then delete from public.guest_action_events where created_at<now()-interval '24 hours'; end if;
end; $$;
revoke all on function private.check_guest_rate_limit(text,text,integer,interval) from public,anon,authenticated;

create or replace function private.create_guest_order_core(p_token text,p_items jsonb,p_request_id uuid,p_expected_total numeric)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
 v_venue_id uuid; v_table_id uuid; v_table_number text; v_token_hash text; v_payload_hash text;
 v_existing_hash text; v_existing_order uuid; v_item jsonb; v_item_id uuid; v_item_name text;
 v_item_price numeric; v_quantity integer; v_total numeric:=0; v_clean_items jsonb:='[]'::jsonb;
 v_order_id uuid; v_count integer;
begin
 if p_request_id is null then raise exception 'Nedostaje identifikator porudžbine.'; end if;
 if p_token is null or p_token !~ '^[0-9a-fA-F]{64}$' then raise exception 'Neispravan QR/NFC kod.'; end if;
 v_token_hash:=encode(extensions.digest(p_token,'sha256'),'hex');
 perform pg_advisory_xact_lock(hashtextextended(v_token_hash||':'||p_request_id::text,0));
 v_payload_hash:=encode(extensions.digest(p_items::text||':'||coalesce(p_expected_total::text,'legacy'),'sha256'),'hex');
 select r.payload_hash,r.order_id into v_existing_hash,v_existing_order from public.guest_order_requests r where r.request_id=p_request_id;
 if found then
  if v_existing_hash<>v_payload_hash then raise exception 'Identifikator je već iskorišćen za drugu porudžbinu.'; end if;
  return v_existing_order;
 end if;
 select t.venue_id,t.table_id,vt.table_number into v_venue_id,v_table_id,v_table_number
 from public.table_access_tokens t join public.venue_tables vt on vt.id=t.table_id and vt.venue_id=t.venue_id join public.venues v on v.id=t.venue_id
 where t.token_hash=v_token_hash and t.is_active=true and t.revoked_at is null and (t.expires_at is null or t.expires_at>now()) and vt.is_active=true and v.is_active=true limit 1;
 if not found then raise exception 'QR/NFC kod nije validan ili je istekao.'; end if;
 if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'Neispravna porudžbina.'; end if;
 v_count:=jsonb_array_length(p_items); if v_count<1 or v_count>50 then raise exception 'Neispravan broj artikala.'; end if;
 for v_item in select value from jsonb_array_elements(p_items) loop
  if jsonb_typeof(v_item)<>'object' or coalesce(v_item->>'id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' or coalesce(v_item->>'quantity','') !~ '^[0-9]{1,2}$' then raise exception 'Neispravan artikal ili količina.'; end if;
  v_item_id:=(v_item->>'id')::uuid; v_quantity:=(v_item->>'quantity')::integer;
  if v_quantity<1 or v_quantity>99 then raise exception 'Neispravna količina.'; end if;
  select mi.name,mi.price into v_item_name,v_item_price from public.menu_items mi where mi.id=v_item_id and mi.venue_id=v_venue_id and mi.is_available=true;
  if not found then raise exception 'Artikal više nije dostupan.'; end if;
  v_total:=v_total+v_item_price*v_quantity;
  v_clean_items:=v_clean_items||jsonb_build_array(jsonb_build_object('id',v_item_id,'name',v_item_name,'price',v_item_price,'quantity',v_quantity));
 end loop;
 if p_expected_total is not null and round(v_total,2)<>round(p_expected_total,2) then raise exception 'Cena menija se promenila dok ste bili offline. Osvežite meni i pošaljite porudžbinu ponovo.'; end if;
 perform private.check_guest_rate_limit(v_token_hash,'order',5,interval '2 minutes');
 insert into public.orders(venue_id,table_id,table_number,items,total,status,is_partner,payment_method,created_at,updated_at)
 values(v_venue_id,v_table_id,v_table_number,v_clean_items,v_total,'novo',false,null,now(),now()) returning id into v_order_id;
 insert into public.order_activity(venue_id,order_id,user_id,action,old_value,new_value) values(v_venue_id,v_order_id,null,'created',null,'novo');
 insert into public.guest_order_requests(request_id,token_hash,payload_hash,order_id) values(p_request_id,v_token_hash,v_payload_hash,v_order_id);
 return v_order_id;
end; $$;
revoke all on function private.create_guest_order_core(text,jsonb,uuid,numeric) from public,anon,authenticated;

create or replace function public.create_guest_order_offline(p_token text,p_items jsonb,p_request_id uuid,p_expected_total numeric)
returns uuid language sql security definer set search_path = ''
as $$ select private.create_guest_order_core(p_token,p_items,p_request_id,p_expected_total); $$;
revoke all on function public.create_guest_order_offline(text,jsonb,uuid,numeric) from public;
grant execute on function public.create_guest_order_offline(text,jsonb,uuid,numeric) to anon,authenticated;

create or replace function public.create_guest_order(p_token text,p_items jsonb)
returns uuid language sql security definer set search_path = ''
as $$ select private.create_guest_order_core(p_token,p_items,extensions.gen_random_uuid(),null); $$;
revoke all on function public.create_guest_order(text,jsonb) from public;
grant execute on function public.create_guest_order(text,jsonb) to anon,authenticated;

create or replace function public.create_guest_request(p_token text,p_request_type text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_venue_id uuid; v_table_id uuid; v_table_number text; v_token_hash text; v_order_id uuid;
begin
 if p_request_type is null or p_request_type not in ('racun','konobar') then raise exception 'Nepoznat zahtev.'; end if;
 if p_token is null or p_token !~ '^[0-9a-fA-F]{64}$' then raise exception 'Neispravan QR/NFC kod.'; end if;
 v_token_hash:=encode(extensions.digest(p_token,'sha256'),'hex');
 select t.venue_id,t.table_id,vt.table_number into v_venue_id,v_table_id,v_table_number from public.table_access_tokens t join public.venue_tables vt on vt.id=t.table_id and vt.venue_id=t.venue_id join public.venues v on v.id=t.venue_id where t.token_hash=v_token_hash and t.is_active=true and t.revoked_at is null and (t.expires_at is null or t.expires_at>now()) and vt.is_active=true and v.is_active=true limit 1;
 if not found then raise exception 'QR/NFC kod nije validan ili je istekao.'; end if;
 perform private.check_guest_rate_limit(v_token_hash,'waiter_request',3,interval '5 minutes');
 insert into public.orders(venue_id,table_id,table_number,items,total,status,is_partner,request_type,updated_at) values(v_venue_id,v_table_id,v_table_number,'[]'::jsonb,0,'novo',false,p_request_type,now()) returning id into v_order_id;
 insert into public.order_activity(venue_id,order_id,user_id,action,old_value,new_value) values(v_venue_id,v_order_id,null,'created',null,'zahtev:'||p_request_type);
 return v_order_id;
end; $$;
revoke all on function public.create_guest_request(text,text) from public;
grant execute on function public.create_guest_request(text,text) to anon,authenticated;
