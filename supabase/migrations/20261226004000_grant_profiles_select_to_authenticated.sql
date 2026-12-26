-- Permit profile lookups by signed-in users. Existing RLS policies still
-- restrict rows to the user's own profile or managers of the venue.
GRANT SELECT ON TABLE public.profiles TO authenticated;
