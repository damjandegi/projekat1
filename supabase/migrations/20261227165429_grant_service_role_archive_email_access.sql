grant select on table public.business_archives to service_role;

grant update (email_status, email_error, email_sent_at, email_provider_id)
  on table public.business_archives to service_role;

grant select on table public.venue_members to service_role;
