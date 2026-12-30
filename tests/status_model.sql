\set ON_ERROR_STOP on
-- 0028: lead status model for new leads. Uses helpers and fixtures from behaviour.sql and playbooks.sql.
reset role;
select as_user(null);
create or replace function t_true(label text, cond boolean) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL % : condition was %', label, cond; end if;
  raise notice 'ok   %', label;
end $$;
create or replace function stage_of(p uuid) returns text language sql stable as $$ select s.name from leads l join stages s on s.id = l.stage_id where l.id = p $$;

select t_true('Qualified sits between Follow-up and Site Visit Scheduled',
  (select position from stages where name = 'Follow-up') < (select position from stages where name = 'Qualified')
  and (select position from stages where name = 'Qualified') < (select position from stages where name = 'Site Visit Scheduled'));

-- switched off: new leads stay on the old rules
insert into people(id, phone_e164, full_name) values ('d0280000-0000-0000-0000-000000000001', '+917628000001', 'Old Rules');
insert into leads(id, person_id, stage_id, assigned_to) values ('e0280000-0000-0000-0000-000000000001', 'd0280000-0000-0000-0000-000000000001',
  (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
select t_eq('off: lead not on the new model', (select status_v2 from leads where id = 'e0280000-0000-0000-0000-000000000001'), false);

update app_settings set value = jsonb_build_object('enabled', true, 'since', now() - interval '1 minute') where key = 'status_model';
update app_settings set value = value || '{"enabled":true,"work_start":"00:00","work_end":"23:59"}' where key = 'playbooks';
update profiles set manager_id = '11111111-0000-0000-0000-000000000002' where id = '11111111-0000-0000-0000-000000000003';

insert into people(id, phone_e164, full_name) values
  ('d0280000-0000-0000-0000-000000000002', '+917628000002', 'Neha Lead'),
  ('d0280000-0000-0000-0000-000000000003', '+917628000003', 'Ravi Lead'),
  ('d0280000-0000-0000-0000-000000000004', '+917628000004', 'Imported Lead'),
  ('d0280000-0000-0000-0000-000000000005', '+917628000005', 'Visit Lead');
insert into leads(id, person_id, project_id, stage_id, assigned_to, budget_band) values
  ('e0280000-0000-0000-0000-000000000002', 'd0280000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000001', (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003', null),
  ('e0280000-0000-0000-0000-000000000003', 'd0280000-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000001', (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003', '50 L to 1 Cr'),
  ('e0280000-0000-0000-0000-000000000005', 'd0280000-0000-0000-0000-000000000005', 'bbbbbbbb-0000-0000-0000-000000000001', (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003', null);
insert into leads(id, person_id, stage_id, assigned_to, import_ref) values
  ('e0280000-0000-0000-0000-000000000004', 'd0280000-0000-0000-0000-000000000004', (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003', 'cratio-1');
select t_eq('on: new lead joins the model', (select status_v2 from leads where id = 'e0280000-0000-0000-0000-000000000002'), true);
select t_eq('imported lead stays on the old rules', (select status_v2 from leads where id = 'e0280000-0000-0000-0000-000000000004'), false);
select t_eq('a form budget alone does not make an untouched lead Qualified', stage_of('e0280000-0000-0000-0000-000000000003'), 'New');

-- automatic moves from outcomes
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select record_outcome('{"lead_id":"e0280000-0000-0000-0000-000000000002","code":"NP"}');
select t_eq('first unanswered call: New -> Yet To Talk', stage_of('e0280000-0000-0000-0000-000000000002'), 'Yet To Talk');
select record_outcome('{"lead_id":"e0280000-0000-0000-0000-000000000002","code":"THINKING"}');
select t_eq('first connected call: -> Follow-up', stage_of('e0280000-0000-0000-0000-000000000002'), 'Follow-up');
select record_outcome('{"lead_id":"e0280000-0000-0000-0000-000000000002","code":"THINKING","location_pref":"Gomti Nagar"}');
select t_eq('one of the three known after contact: -> Qualified', stage_of('e0280000-0000-0000-0000-000000000002'), 'Qualified');
select record_outcome('{"lead_id":"e0280000-0000-0000-0000-000000000003","code":"WANTS_DETAILS"}');
select t_eq('connected with a budget already known: straight to Qualified', stage_of('e0280000-0000-0000-0000-000000000003'), 'Qualified');
select record_outcome(jsonb_build_object('lead_id', 'e0280000-0000-0000-0000-000000000005', 'code', 'VISIT_FIXED', 'chosen_at', now() + interval '2 days'));
select t_eq('visit fixed on a New lead: the visit is planned first, then Site Visit Scheduled', stage_of('e0280000-0000-0000-0000-000000000005'), 'Site Visit Scheduled');

-- moving by hand: forward needs proof
insert into people(id, phone_e164, full_name) values ('d0280000-0000-0000-0000-000000000006', '+917628000006', 'Manual Lead');
reset role; select as_user(null);
insert into leads(id, person_id, project_id, stage_id, assigned_to) values ('e0280000-0000-0000-0000-000000000006', 'd0280000-0000-0000-0000-000000000006',
  'bbbbbbbb-0000-0000-0000-000000000001', (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003');
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_fails('Qualified needs budget, type or location', $$update leads set stage_id = (select id from stages where name = 'Qualified') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select t_rows('agent fills property type: lead lifts to Qualified', $$update leads set property_type = 'Plot' where id = 'e0280000-0000-0000-0000-000000000006'$$, 1);
select t_eq('now Qualified', stage_of('e0280000-0000-0000-0000-000000000006'), 'Qualified');
select t_fails('Site Visit Scheduled needs a planned visit', $$update leads set stage_id = (select id from stages where name = 'Site Visit Scheduled') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select t_fails('Site Visit Done needs a recorded visit', $$update leads set stage_id = (select id from stages where name = 'Site Visit Done') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select t_fails('Negotiation needs the unit or cost sheet', $$update leads set stage_id = (select id from stages where name = 'Negotiation') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select t_rows('with the shortlisted unit, Negotiation is allowed', $$update leads set shortlisted_unit = 'Plot 14, 1,200 sq ft', stage_id = (select id from stages where name = 'Negotiation') where id = 'e0280000-0000-0000-0000-000000000006'$$, 1);
select t_eq('status: negotiating is hot', (select heat from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000006'), 'hot');
select t_fails('agent cannot move a lead backwards', $$update leads set stage_id = (select id from stages where name = 'Follow-up') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select t_rows('Lost needs no proof beyond the reason', $$update leads set stage_id = (select id from stages where name = 'Lost'), lost_reason_id = (select id from lost_reasons limit 1) where id = 'e0280000-0000-0000-0000-000000000005'$$, 1);
select as_user('11111111-0000-0000-0000-000000000001');
select t_rows('admin can move a lead backwards', $$update leads set stage_id = (select id from stages where name = 'Qualified') where id = 'e0280000-0000-0000-0000-000000000006'$$, 1);
select t_eq('admin move back is kept', stage_of('e0280000-0000-0000-0000-000000000006'), 'Qualified');
select t_rows('admin can move a Qualified lead with a known field back to Follow-up', $$update leads set stage_id = (select id from stages where name = 'Follow-up') where id = 'e0280000-0000-0000-0000-000000000006'$$, 1);
select t_eq('it stays in Follow-up (no automatic lift over the admin)', stage_of('e0280000-0000-0000-0000-000000000006'), 'Follow-up');
select as_user('11111111-0000-0000-0000-000000000003');
select t_rows('agent edit lifts it again to Qualified', $$update leads set location_pref = 'Gomti Nagar' where id = 'e0280000-0000-0000-0000-000000000006'$$, 1);
select t_fails('agent cannot move a Qualified lead back to Follow-up', $$update leads set stage_id = (select id from stages where name = 'Follow-up') where id = 'e0280000-0000-0000-0000-000000000006'$$);
select as_user('11111111-0000-0000-0000-000000000001');

-- old-rule leads are untouched by the checks
select as_user('11111111-0000-0000-0000-000000000003');
select t_rows('old lead: agent can still skip ahead without proof', $$update leads set stage_id = (select id from stages where name = 'Site Visit Done') where id = 'e0280000-0000-0000-0000-000000000001'$$, 1);
select t_rows('old lead: agent can still move back', $$update leads set stage_id = (select id from stages where name = 'Follow-up') where id = 'e0280000-0000-0000-0000-000000000001'$$, 1);

-- the status line
select t_eq('status: stage', (select stage from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000002'), 'Qualified');
select t_eq('status: fit counts known answers', (select fit_known from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000002'), 1);
select t_eq('status: spoken to with a plan running is warm', (select heat from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000002'), 'warm');
select t_eq('status: next step exists and is not late', (select health from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000002'), 'on_track');
reset role; select as_user(null);
update tasks set due_at = now() - interval '1 hour' where lead_id = 'e0280000-0000-0000-0000-000000000002' and status = 'open';
select t_eq('status: late next step is overdue', (select health from lead_status where lead_id = 'e0280000-0000-0000-0000-000000000002'), 'overdue');

-- reports
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000001');
select t_true('funnel: every new-model lead counts as New', (select reached from status_funnel() where stage = 'New') >= 4);
select t_true('funnel: Qualified counts leads that reached it or beyond', (select reached from status_funnel() where stage = 'Qualified') >= 3);
select t_true('funnel never grows down the stages', (select bool_and(ok) from (select reached <= lag(reached, 1, reached) over (order by stage_position) ok from status_funnel() where stage <> 'Booked') x));
select t_true('health report lists the agent', (select count(*) from status_health() where owner = '11111111-0000-0000-0000-000000000003') = 1);
select t_true('situations report has rows', (select count(*) from status_situations()) > 0);
select as_user('11111111-0000-0000-0000-000000000005');
select t_eq('another team sees none of these leads in the status view', (select count(*) from lead_status where lead_id::text like 'e0280000%'), 0::bigint);
reset role; select as_user(null);
update app_settings set value = value || '{"enabled":false}' where key = 'status_model';
update app_settings set value = value || '{"enabled":false}' where key = 'playbooks';
\echo ALL STATUS MODEL TESTS PASSED
