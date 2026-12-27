CREATE UNIQUE INDEX IF NOT EXISTS business_archives_one_semiannual_period
ON public.business_archives (venue_id, period_start)
WHERE archive_type = 'semiannual' AND period_start IS NOT NULL;
