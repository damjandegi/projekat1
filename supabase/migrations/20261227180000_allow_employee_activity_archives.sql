alter table public.business_archives drop constraint if exists business_archives_archive_type_check;
alter table public.business_archives add constraint business_archives_archive_type_check check (archive_type = any (array['orders'::text, 'semiannual'::text, 'activity'::text]));
