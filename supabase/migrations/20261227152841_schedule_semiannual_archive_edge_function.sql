create extension if not exists pg_cron;
create extension if not exists pg_net;

create or replace function public.validate_archive_cron_token(p_token text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  select p_token is not null and exists (
    select 1
    from vault.decrypted_secrets
    where name = 'archive_cron_token'
      and decrypted_secret = p_token
  );
$$;

revoke all on function public.validate_archive_cron_token(text) from public, anon, authenticated;
grant execute on function public.validate_archive_cron_token(text) to service_role;

do $$
begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'project_url') then
    perform vault.create_secret('https://yoepmgmqmoucqhdlyqaa.supabase.co', 'project_url');
  end if;
  if not exists (select 1 from vault.decrypted_secrets where name = 'archive_cron_token') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'archive_cron_token');
  end if;
end;
$$;

select cron.schedule(
  'pos-semiannual-archive',
  '0 1 1 1,7 *',
  $job$
    select net.http_post(
      url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/automatic-semiannual-archive',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-token', (select decrypted_secret from vault.decrypted_secrets where name = 'archive_cron_token')
      ),
      body := jsonb_build_object('scheduled_at', now())
    );
  $job$
);
