alter table public.partner_action_events drop constraint if exists partner_action_events_action_check;
update public.partner_action_events set action='pin_failed' where action='pin_attempt';
alter table public.partner_action_events add constraint partner_action_events_action_check check(action='pin_failed');

drop function if exists public.consume_partner_pin_attempt(text);
drop function if exists private.consume_partner_pin_attempt(text);

create or replace function private.register_partner_pin_attempt(p_ip_hash text,p_failed boolean)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare v_count integer;
begin
 if p_ip_hash is null or p_ip_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid rate limit key.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_ip_hash,0));
 select count(*) into v_count from public.partner_action_events where ip_hash=p_ip_hash and action='pin_failed' and created_at>now()-interval '15 minutes';
 if v_count>=5 then return false; end if;
 if p_failed then insert into public.partner_action_events(ip_hash,action) values(p_ip_hash,'pin_failed'); end if;
 if random()<0.02 then delete from public.partner_action_events where created_at<now()-interval '24 hours'; end if;
 return true;
end; $$;
revoke all on function private.register_partner_pin_attempt(text,boolean) from public,anon,authenticated;

create or replace function public.register_partner_pin_attempt(p_ip_hash text,p_failed boolean)
returns boolean language sql security definer set search_path = ''
as $$ select private.register_partner_pin_attempt(p_ip_hash,p_failed); $$;
revoke all on function public.register_partner_pin_attempt(text,boolean) from public,anon,authenticated;
grant execute on function public.register_partner_pin_attempt(text,boolean) to service_role;