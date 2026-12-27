create table if not exists public.partner_action_events (
 id bigint generated always as identity primary key,
 ip_hash text not null,
 action text not null check(action in ('pin_failed')),
 created_at timestamptz not null default now()
);
create index if not exists partner_action_events_ip_action_idx
 on public.partner_action_events(ip_hash,action,created_at desc);
alter table public.partner_action_events enable row level security;
revoke all on public.partner_action_events from public,anon,authenticated;
grant select,insert,delete on public.partner_action_events to service_role;
grant usage,select on sequence public.partner_action_events_id_seq to service_role;