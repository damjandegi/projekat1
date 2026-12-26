-- Remove TRUNCATE privileges from public application roles.
-- TRUNCATE bypasses row-level security and is not required by the POS frontend.
REVOKE TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;

-- Keep future public tables protected from accidental default grants.
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE TRUNCATE ON TABLES FROM anon, authenticated;
