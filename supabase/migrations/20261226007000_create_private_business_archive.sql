-- Durable archive metadata and private PDF storage.
create table if not exists public.business_archives (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references public.venues(id) on delete restrict,
  archive_type text not null default 'orders'
    check (archive_type in ('orders','semiannual')),
  period_start timestamptz,
  period_end timestamptz,
  pdf_path text not null,
  order_count integer not null default 0 check (order_count >= 0),
  payment_count integer not null default 0 check (payment_count >= 0),
  activity_count integer not null default 0 check (activity_count >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  snapshot jsonb not null default '{}'::jsonb
);

create index if not exists business_archives_venue_created_idx
  on public.business_archives (venue_id, created_at desc);

alter table public.business_archives enable row level security;

drop policy if exists "Managers can view venue archives" on public.business_archives;
create policy "Managers can view venue archives"
  on public.business_archives for select to authenticated
  using (public.has_venue_role(venue_id, array['owner','admin']::text[]));

drop policy if exists "Managers can create venue archives" on public.business_archives;
create policy "Managers can create venue archives"
  on public.business_archives for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and public.has_venue_role(venue_id, array['owner','admin']::text[])
  );

grant select, insert on public.business_archives to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pos-archives', 'pos-archives', false, 52428800, array['application/pdf'])
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Managers can upload venue archive PDFs" on storage.objects;
create policy "Managers can upload venue archive PDFs"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'pos-archives'
    and exists (
      select 1 from public.venue_members vm
      where vm.venue_id::text = (storage.foldername(name))[1]
        and vm.user_id = (select auth.uid())
        and vm.is_active = true
        and vm.role in ('owner','admin')
    )
  );

drop policy if exists "Managers can read venue archive PDFs" on storage.objects;
create policy "Managers can read venue archive PDFs"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'pos-archives'
    and exists (
      select 1 from public.venue_members vm
      where vm.venue_id::text = (storage.foldername(name))[1]
        and vm.user_id = (select auth.uid())
        and vm.is_active = true
        and vm.role in ('owner','admin')
    )
  );
