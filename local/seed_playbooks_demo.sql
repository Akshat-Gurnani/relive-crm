-- Local demo only: switches the follow-up playbooks on and puts some of the demo leads into plans that are due today,
-- so the Today screen, the lead pages and the alerts have something to show. Never load into production.
-- Log in as priya@relive.test (agent) or manager.lko@relive.test (her team leader). Password: demo1234.
do $$
declare
  priya uuid := (select id from profiles where full_name = 'Priya Singh');
  rohan uuid := (select id from profiles where full_name = 'Rohan Verma');
  mohit uuid := (select id from profiles where full_name = 'Mohit Rastogi');
  seema uuid := (select id from profiles where full_name = 'Seema Kapoor');
  migsun uuid := (select id from projects where name = 'Migsun Lucknow Central');
  open_leads uuid[]; rohan_leads uuid[]; v uuid; p uuid; nl uuid; today date := (now() at time zone 'Asia/Kolkata')::date;
  ph text;
begin
  update app_settings set value = value || jsonb_build_object('enabled', true, 'since', now() - interval '2 days') where key = 'playbooks';
  -- team leaders and phone numbers, which the playbooks need for escalations and message sign-offs
  update profiles set manager_id = mohit where role = 'agent' and team_id = (select id from teams where name = 'Lucknow Sales');
  update profiles set manager_id = seema where role = 'agent' and team_id = (select id from teams where name = 'Noida Sales');
  update profiles set phone = '+9155501' || lpad((row_number)::text, 5, '0')
    from (select id pid, row_number() over (order by full_name) from profiles) x where profiles.id = x.pid and profiles.phone is null;

  select array_agg(l.id order by l.created_at) into open_leads
    from leads l join stages s on s.id = l.stage_id
   where l.assigned_to = priya and s.name in ('New', 'Yet To Talk', 'Follow-up');
  select array_agg(l.id order by l.created_at) into rohan_leads
    from leads l join stages s on s.id = l.stage_id
   where l.assigned_to = rohan and s.name in ('New', 'Yet To Talk', 'Follow-up');

  -- the new lead status: switched on, and Priya's demo leads moved onto it (real leads from switch-on join on their own)
  update app_settings set value = value || jsonb_build_object('enabled', true,
    'since', (select min(created_at) from leads where id = any(open_leads[1:9]))) where key = 'status_model';
  update leads set status_v2 = true where id = any(open_leads[1:9]);

  perform set_config('request.jwt.claim.sub', priya::text, true);

  -- 1. a brand-new Meta lead: "call now"
  insert into people(phone_e164, full_name, city) values ('+915550199001', 'Tanvi Mehrotra', 'Lucknow') returning id into p;
  insert into leads(person_id, project_id, stage_id, assigned_to, source_id, provider, platform)
  values (p, migsun, (select id from stages where name = 'New'), priya, (select id from sources where name = 'Facebook Lead Ads'), 'meta', 'ig') returning id into nl;

  -- 2. never reached: two missed calls, third attempt due in about 3 hours
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[1], 'code', 'NP'));
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[1], 'code', 'BUSY'));

  -- 3. asked for a call back in 90 minutes
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[2], 'code', 'CALL_AT', 'chosen_at', date_trunc('minute', now()) + interval '90 minutes',
    'notes', 'In a meeting, asked to call back after lunch', 'budget_band', '50 L to 1 Cr', 'purpose', 'Self use'));

  -- 4. wants details: send the kit now
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[3], 'code', 'WANTS_DETAILS', 'notes', 'Wants brochure and price list for 2 BHK before deciding'));

  -- 5. visit fixed for tomorrow 11 am
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[4], 'code', 'VISIT_FIXED',
    'chosen_at', ((today + 1) + time '11:00') at time zone 'Asia/Kolkata', 'notes', 'Coming with spouse, needs pickup'));

  -- 6. out of town, back tomorrow
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[5], 'code', 'AWAY_UNTIL',
    'chosen_at', ((today + 1) + time '09:00') at time zone 'Asia/Kolkata', 'notes', 'In Delhi for work, back tomorrow'));

  -- 7. discussing with family (first step pulled into today for the demo)
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[6], 'code', 'FAMILY', 'notes', 'Likes the project, father decides'));
  update tasks set due_at = now() + interval '4 hours' where lead_id = open_leads[6] and auto and status = 'open';

  -- 8. price objection: send options in budget
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[7], 'code', 'PRICE', 'notes', 'Max 60 lakh, our 2 BHK is above that', 'budget_band', '50 L to 1 Cr'));

  -- 9. visited yesterday and liked it; thank-you sent; the cost sheet is now overdue
  insert into site_visits(lead_id, project_id, scheduled_at, status, kind, created_by)
  values (open_leads[8], migsun, now() - interval '1 day', 'planned', 'site_visit', priya) returning id into v;
  perform public.record_visit_outcome(jsonb_build_object('visit_id', v, 'code', 'V_LIKED', 'feedback', 'Liked the 2 BHK on the 6th floor, asked for the cost sheet and payment plan'));
  update tasks set status = 'done' where lead_id = open_leads[8] and auto and status = 'open';
  update tasks set due_at = now() - interval '30 minutes' where lead_id = open_leads[8] and auto and status = 'open';

  -- 10. interested, no date: the follow-up call is 3 hours overdue (triggers an overdue alert below)
  perform public.record_outcome(jsonb_build_object('lead_id', open_leads[9], 'code', 'THINKING', 'notes', 'Comparing with two other projects'));
  update tasks set due_at = now() - interval '3 hours', reminded_at = now() where lead_id = open_leads[9] and auto and status = 'open';

  -- 11. a site visit planned for 3 hours from now (planned on the visits tab, not through an outcome)
  insert into site_visits(lead_id, project_id, scheduled_at, status, kind, created_by)
  values (open_leads[10], migsun, date_trunc('minute', now()) + interval '3 hours', 'planned', 'site_visit', priya);

  -- 12. two calls made in the last hour with no outcome recorded
  select phone_e164 into ph from people where id = (select person_id from leads where id = open_leads[11]);
  perform public.log_call(jsonb_build_object('phone', ph, 'direction', 'outgoing', 'duration_seconds', 140, 'provider', 'android',
    'started_at', now() - interval '20 minutes', 'device_call_id', 'demo-pending-1'));
  select phone_e164 into ph from people where id = (select person_id from leads where id = open_leads[12]);
  perform public.log_call(jsonb_build_object('phone', ph, 'direction', 'outgoing', 'duration_seconds', 0, 'provider', 'android',
    'started_at', now() - interval '50 minutes', 'device_call_id', 'demo-pending-2'));

  -- Rohan (same team): a visited lead whose thank-you he missed, and a team-leader closing call for Mohit
  perform set_config('request.jwt.claim.sub', rohan::text, true);
  if rohan_leads is not null then
    insert into site_visits(lead_id, project_id, scheduled_at, status, kind, created_by)
    values (rohan_leads[1], migsun, now() - interval '8 hours', 'planned', 'site_visit', rohan) returning id into v;
    perform public.record_visit_outcome(jsonb_build_object('visit_id', v, 'code', 'V_PRICE', 'feedback', 'Liked the location, says the price is 8 lakh over budget'));
    update tasks set due_at = now() - interval '5 hours', reminded_at = now() where lead_id = rohan_leads[1] and auto and status = 'open';
    insert into site_visits(lead_id, project_id, scheduled_at, status, kind, created_by)
    values (rohan_leads[2], migsun, now() - interval '5 days', 'planned', 'site_visit', rohan) returning id into v;
    perform public.record_visit_outcome(jsonb_build_object('visit_id', v, 'code', 'V_FAMILY', 'feedback', 'Wife liked it, parents to visit before deciding'));
    perform private.pb_start(rohan_leads[2], 'visit_done', 4, now());
    update tasks set due_at = now() + interval '2 hours' where lead_id = rohan_leads[2] and auto and status = 'open';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);

  -- the base demo calls predate the playbooks: give them outcomes so only the two calls above are waiting
  update calls set outcome_code = case when status = 'connected' then 'THINKING' else 'NP' end, outcome_at = started_at
   where outcome_code is null and coalesce(provider_call_id, '') not like 'demo-pending%';

  -- the minute job: overdue alerts and the missing-outcome alert
  perform public.run_playbooks();
  perform public.run_playbooks();
end $$;
