-- Relive CRM 0029: signed-out visitors could call these security definer functions directly through the API. None is
-- used before sign-in (lead capture runs as service_role). Functions used inside row level security are left alone.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname in ('lead_label', 'lead_search_text', 'pick_lead_owner', 'import_owners',
       'import_rows_put', 'link_import_owner', 'ads_report', 'funnel_report', 'team_report', 'rotation_preview',
       'lead_history', 'touch_lead_view')
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to service_role', f.sig);
    -- only ingest_lead (itself security definer) picks owners
    if f.proname = 'pick_lead_owner' then execute format('revoke execute on function %s from authenticated', f.sig);
    else execute format('grant execute on function %s to authenticated', f.sig); end if;
  end loop;
end $$;
