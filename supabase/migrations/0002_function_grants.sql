revoke all on all functions in schema private from public, anon;
grant execute on all functions in schema private to authenticated;
-- Only the app's own functions are callable, by signed-in people only (never anything else
-- that happens to live in the public schema).
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname = any (array['username_available','my_friends','incoming_requests','outgoing_requests',
        'send_friend_request','respond_friend_request','remove_friend','block_user','unblock_user','my_blocked',
        'create_invite','redeem_invite','feed','user_postcards','create_postcard','delete_postcard','set_reaction',
        'activity','report_content','delete_my_account_prepare','delete_my_account']) then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;

