alter table public.guest_action_events
 drop constraint if exists guest_action_events_action_check;
alter table public.guest_action_events
 add constraint guest_action_events_action_check check(action in ('order','waiter_request','menu'));

do $$
declare v_definition text; v_old text; v_new text;
begin
 select pg_get_functiondef('public.get_guest_menu(text)'::regprocedure) into v_definition;
 v_old := '  if v_venue_id is null then' || chr(10) ||
          '    raise exception ''Nevažeći ili istekao QR/NFC token.'';' || chr(10) ||
          '  end if;' || chr(10) ||
          '  return query';
 v_new := '  if v_venue_id is null then' || chr(10) ||
          '    raise exception ''Nevažeći ili istekao QR/NFC token.'';' || chr(10) ||
          '  end if;' || chr(10) ||
          '  perform private.check_guest_rate_limit(encode(extensions.digest(p_token, ''sha256''), ''hex''), ''menu'', 120, interval ''5 minutes'');' || chr(10) ||
          '  return query';
 if position(v_old in v_definition)=0 then raise exception 'Could not locate guest menu token validation block.'; end if;
 execute replace(v_definition,v_old,v_new);
end $$;