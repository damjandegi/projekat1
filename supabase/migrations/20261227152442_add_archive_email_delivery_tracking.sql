alter table public.business_archives
  add column if not exists email_recipient text not null default 'damjandegi1@gmail.com',
  add column if not exists email_status text not null default 'not_configured',
  add column if not exists email_sent_at timestamptz,
  add column if not exists email_error text,
  add column if not exists email_provider_id text;

alter table public.business_archives
  drop constraint if exists business_archives_email_status_check;

alter table public.business_archives
  add constraint business_archives_email_status_check
  check (email_status in ('not_configured', 'pending', 'sent', 'failed'));
