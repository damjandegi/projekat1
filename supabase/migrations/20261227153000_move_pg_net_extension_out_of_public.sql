-- pg_net request queue was checked and contained no pending requests before this move.
drop extension if exists pg_net;
create extension pg_net with schema extensions;
