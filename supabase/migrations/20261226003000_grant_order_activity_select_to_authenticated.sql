-- Allow signed-in venue members to read order activity.
-- Row-level security remains enabled and the existing venue-members SELECT policy
-- restricts which activity rows each user can see.
GRANT SELECT ON TABLE public.order_activity TO authenticated;
