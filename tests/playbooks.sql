\set ON_ERROR_STOP on
-- 0027: follow-up playbooks. Uses fixtures and helpers from behaviour.sql (and t_rows from app_actions.sql).
reset role;
select as_user(null);
create or replace function t_rows(label text, stmt text, expected bigint) returns void language plpgsql as $$
declare n bigint;
begin
  execute stmt; get diagnostics n = row_count;
  if n is distinct from expected then raise exception 'FAIL % : % row(s) affected, expected %', label, n, expected; end if;
  raise notice 'ok   %', label;
end $$;
create or replace function t_true(label text, cond boolean) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FAIL % : condition was %', label, cond; end if;
  raise notice 'ok   %', label;
end $$;
create or replace function ist(t timestamptz) returns timestamp language sql immutable as $$ select t at time zone 'Asia/Kolkata' $$;

-- ---------------------------------------------------------------- due-time rules (independent of the clock)
update app_settings set value = value || '{"work_start":"10:00","work_end":"20:00"}' where key = 'playbooks';
select t_eq('late evening moves to next morning',
  ist(private.pb_due('2026-11-16 22:15+05:30', '0', null, true)), '2026-11-17 10:00'::timestamp);
select t_eq('early morning moves to 10 am',
  ist(private.pb_due('2026-11-16 07:00+05:30', '0', null, true)), '2026-11-16 10:00'::timestamp);
select t_eq('inside hours unchanged',
  ist(private.pb_due('2026-11-16 12:00+05:30', '30 minutes', null, true)), '2026-11-16 12:30'::timestamp);
select t_eq('clock time on the next day',
  ist(private.pb_due('2026-11-16 21:40+05:30', '1 day', '10:30', false)), '2026-11-17 10:30'::timestamp);
select t_eq('day before at 6 pm',
  ist(private.pb_due('2026-11-20 11:00+05:30', '-1 day', '18:00', false)), '2026-11-19 18:00'::timestamp);
select t_eq('an hour before, no clamp',
  ist(private.pb_due('2026-11-20 09:00+05:30', '-1 hour', null, false)), '2026-11-20 08:00'::timestamp);

-- ---------------------------------------------------------------- switched off: nothing is planned
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000009', '+917627000009', 'Off Lead');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000009', 'd0270000-0000-0000-0000-000000000009', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
select t_eq('disabled: no plan for a new lead', (select count(*) from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000009'), 0::bigint);
select t_eq('disabled: no task', (select count(*) from tasks where lead_id = 'e0270000-0000-0000-0000-000000000009'), 0::bigint);

-- switch on, with all-day working hours so the tests do not depend on the time they run
update app_settings set value = value || '{"enabled":true,"work_start":"00:00","work_end":"23:59"}' where key = 'playbooks';
update profiles set manager_id = '11111111-0000-0000-0000-000000000002' where id in ('11111111-0000-0000-0000-000000000003', '11111111-0000-0000-0000-000000000004');

-- ---------------------------------------------------------------- new lead
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000001', '+917627000001', 'Asha');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000001', 'd0270000-0000-0000-0000-000000000001', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
create temp table pb(lead uuid);
insert into pb values ('e0270000-0000-0000-0000-000000000001');
grant select on pb to authenticated;
select t_eq('new lead gets a plan', (select situation from lead_plans where lead_id = (select lead from pb)), 'new_lead');
select t_eq('one open auto task for the owner', (select count(*) from tasks where lead_id = (select lead from pb) and auto and status = 'open' and assigned_to = '11111111-0000-0000-0000-000000000003'), 1::bigint);
select t_true('call task due now', (select due_at between now() - interval '1 minute' and now() + interval '1 minute' from tasks where lead_id = (select lead from pb) and status = 'open'));
select t_eq('follow-up marked as automatic', (select followup_source from leads where id = (select lead from pb)), 'playbook');
select t_eq('no "new task" alert for an auto task', (select count(*) from notifications where kind = 'task_assigned' and lead_id = (select lead from pb)), 0::bigint);
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000010', '+917627000010', 'Imported');
insert into leads(id, person_id, stage_id, assigned_to, import_ref) values
  ('e0270000-0000-0000-0000-000000000010', 'd0270000-0000-0000-0000-000000000010', (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003', 'cratio-x');
select t_eq('imported lead is left alone', (select count(*) from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000010'), 0::bigint);

insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000011', '+917627000011', 'Given date'),
  ('d0270000-0000-0000-0000-000000000012', '+917627000012', 'Already spoken');
insert into leads(id, person_id, stage_id, assigned_to, next_followup_at) values
  ('e0270000-0000-0000-0000-000000000011', 'd0270000-0000-0000-0000-000000000011', (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003', date_trunc('minute', now()) + interval '2 days');
select t_eq('follow-up given at creation is kept as the agent''s', (select followup_source from leads where id = 'e0270000-0000-0000-0000-000000000011'), 'agent');
select t_eq('first call due at the given date', (select due_at from tasks where lead_id = 'e0270000-0000-0000-0000-000000000011' and status = 'open'), date_trunc('minute', now()) + interval '2 days');
insert into leads(id, person_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000012', 'd0270000-0000-0000-0000-000000000012', (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003');
select t_eq('lead created at Follow-up gets no "call now" step', (select count(*) from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000012'), 0::bigint);

-- ---------------------------------------------------------------- not picked, twice
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select log_call('{"phone":"7627000001","direction":"outgoing","duration_seconds":0,"provider":"android","device_call_id":"pb1"}');
select t_eq('call waits for an outcome', (select count(*) from pending_outcomes() where lead_id = (select lead from pb)), 1::bigint);
select t_eq('suggested outcome for an unanswered call', (select suggested_code from pending_outcomes() where lead_id = (select lead from pb)), 'NP');
select t_eq('NP -> never reached, step 1', (record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'NP')) ->> 'situation'), 'no_answer_new');
select t_eq('outcome saved on the synced call', (select outcome_code from calls where provider_call_id = 'pb1'), 'NP');
select t_eq('call no longer pending', (select count(*) from pending_outcomes() where lead_id = (select lead from pb)), 0::bigint);
reset role; select as_user(null);
select t_true('retry due in 30 minutes', (select due_at between now() + interval '29 minutes' and now() + interval '31 minutes' from tasks where lead_id = (select lead from pb) and status = 'open'));
select t_eq('first task cancelled, not done', (select count(*) from tasks where lead_id = (select lead from pb) and status = 'cancelled'), 1::bigint);
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'BUSY'));
reset role; select as_user(null);
select t_eq('second miss -> step 2', (select step from lead_plans where lead_id = (select lead from pb)), 2);
select t_true('step 2 due in 3 hours', (select due_at between now() + interval '179 minutes' and now() + interval '181 minutes' from tasks where lead_id = (select lead from pb) and status = 'open'));
select t_eq('two misses counted', (select misses from lead_plans where lead_id = (select lead from pb)), 2);
select t_eq('call activity kept when no synced call', (select count(*) from activities where lead_id = (select lead from pb) and type = 'call' and outcome = 'Busy or rejected'), 1::bigint);

-- ---------------------------------------------------------------- connected: call back at a set time, with qualification
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_fails('call-back needs a time', format($$select record_outcome('{"lead_id":"%s","code":"CALL_AT"}')$$, (select lead from pb)));
select t_fails('unknown outcome rejected', format($$select record_outcome('{"lead_id":"%s","code":"MAYBE"}')$$, (select lead from pb)));
select t_fails('time in the past rejected', format($$select record_outcome('{"lead_id":"%s","code":"CALL_AT","chosen_at":"%s"}')$$, (select lead from pb), now() - interval '2 hours'));
create temp table pb_t(at timestamptz);
insert into pb_t values (date_trunc('minute', now()) + interval '1 day 2 hours');
select t_eq('CALL_AT -> call_at', (record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'CALL_AT',
   'chosen_at', (select at from pb_t), 'notes', 'busy in a meeting, call tomorrow', 'budget_band', '50 L to 1 Cr', 'purpose', 'Investment')) ->> 'situation'), 'call_at');
reset role; select as_user(null);
select t_eq('task due at the chosen time', (select due_at from tasks where lead_id = (select lead from pb) and status = 'open'), (select at from pb_t));
select t_eq('stage moved New -> Follow-up', (select s.name from leads l join stages s on s.id = l.stage_id where l.id = (select lead from pb)), 'Follow-up');
select t_eq('budget saved', (select budget_band from leads where id = (select lead from pb)), '50 L to 1 Cr');
select t_eq('purpose saved', (select purpose from leads where id = (select lead from pb)), 'Investment');
select t_eq('remark kept as a note', (select count(*) from lead_notes where lead_id = (select lead from pb) and body like 'Call back at a set time: busy%'), 1::bigint);
select t_eq('now marked as reached', (select ever_connected from lead_plans where lead_id = (select lead from pb)), true);
select t_eq('misses reset', (select misses from lead_plans where lead_id = (select lead from pb)), 0);

-- missed after having spoken: the other retry track
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_eq('NP after contact -> stopped answering', (record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'NP')) ->> 'situation'), 'no_answer');

-- ---------------------------------------------------------------- visit fixed, far ahead
delete from pb_t;
insert into pb_t values (((((now() at time zone 'Asia/Kolkata')::date + 3) + time '11:00') at time zone 'Asia/Kolkata'));
select t_eq('VISIT_FIXED -> visit_fixed', (record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'VISIT_FIXED', 'chosen_at', (select at from pb_t))) ->> 'situation'), 'visit_fixed');
reset role; select as_user(null);
select t_eq('visit row planned', (select count(*) from site_visits where lead_id = (select lead from pb) and status = 'planned' and scheduled_at = (select at from pb_t)), 1::bigint);
select t_eq('stage -> Site Visit Scheduled', (select s.name from leads l join stages s on s.id = l.stage_id where l.id = (select lead from pb)), 'Site Visit Scheduled');
select t_eq('first step: confirm the day before at 6 pm', (select ist(due_at) from tasks where lead_id = (select lead from pb) and status = 'open'),
  ((select ist(at) from pb_t)::date - 1) + time '18:00');
-- a missed confirmation call keeps the visit plan
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select record_outcome(jsonb_build_object('lead_id', (select lead from pb), 'code', 'NP'));
reset role; select as_user(null);
select t_eq('visit plan kept after a missed confirmation', (select situation from lead_plans where lead_id = (select lead from pb)), 'visit_fixed');
select t_eq('confirmation task still open', (select count(*) from tasks where lead_id = (select lead from pb) and status = 'open' and plan_situation = 'visit_fixed'), 1::bigint);

-- marking a task done moves to the next step
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_rows('agent marks the confirmation done', format($$update tasks set status = 'done' where lead_id = %L and status = 'open'$$, (select lead from pb)), 1);
reset role; select as_user(null);
select t_eq('moved to step 2 (location pin)', (select step from lead_plans where lead_id = (select lead from pb)), 2);
select t_eq('step 2 is 2 hours before the visit', (select due_at from tasks where lead_id = (select lead from pb) and status = 'open'), (select at - interval '2 hours' from pb_t));

-- ---------------------------------------------------------------- visit outcome
create temp table pb_v as select id from site_visits where lead_id = (select lead from pb) and status = 'planned';
grant select on pb_v, pb_t to authenticated;
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_fails('visit done needs feedback', format($$select record_visit_outcome('{"visit_id":"%s","code":"V_LIKED","feedback":"ok"}')$$, (select id from pb_v)));
select t_fails('a call code is not a visit code', format($$select record_visit_outcome('{"visit_id":"%s","code":"NP"}')$$, (select id from pb_v)));
select t_eq('V_LIKED -> visit_done', (record_visit_outcome(jsonb_build_object('visit_id', (select id from pb_v), 'code', 'V_LIKED',
  'feedback', 'Liked the 3 BHK on the 4th floor, worried about possession date')) ->> 'situation'), 'visit_done');
reset role; select as_user(null);
select t_eq('visit marked done', (select status from site_visits where id = (select id from pb_v)), 'done');
select t_eq('feedback stored on the visit', (select feedback from site_visits where id = (select id from pb_v)), 'Liked the 3 BHK on the 4th floor, worried about possession date');
select t_eq('stage -> Site Visit Done', (select s.name from leads l join stages s on s.id = l.stage_id where l.id = (select lead from pb)), 'Site Visit Done');
select t_true('thank-you due in an hour', (select due_at between now() + interval '59 minutes' and now() + interval '61 minutes' from tasks where lead_id = (select lead from pb) and status = 'open'));
-- step 4 goes to the team leader
update lead_plans set step = 3 where lead_id = (select lead from pb);
update tasks set plan_step = 3 where lead_id = (select lead from pb) and status = 'open';
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_rows('agent completes step 3', format($$update tasks set status = 'done' where lead_id = %L and status = 'open'$$, (select lead from pb)), 1);
reset role; select as_user(null);
select t_eq('team leader call assigned to the manager', (select assigned_to from tasks where lead_id = (select lead from pb) and status = 'open'), '11111111-0000-0000-0000-000000000002'::uuid);
select t_eq('lead stays with the agent', (select assigned_to from leads where id = (select lead from pb)), '11111111-0000-0000-0000-000000000003'::uuid);

-- ---------------------------------------------------------------- escalations
update tasks set due_at = now() - interval '3 hours', reminded_at = now() where lead_id = (select lead from pb) and status = 'open';
select run_playbooks();
select t_eq('overdue: assignee told', (select count(*) from notifications where kind = 'task_overdue' and lead_id = (select lead from pb)), 1::bigint);
select run_playbooks();
select t_eq('overdue alert sent only once', (select count(*) from notifications where kind = 'task_overdue' and lead_id = (select lead from pb)), 1::bigint);
-- visited lead: team leader after 4 hours (the manager owns this task, so their own manager is told; Manager A has none)
update tasks set assigned_to = '11111111-0000-0000-0000-000000000003', due_at = now() - interval '5 hours' where lead_id = (select lead from pb) and status = 'open';
select run_playbooks();
select t_eq('visited lead escalates to team leader after 4 hours', (select count(*) from notifications where kind = 'task_overdue_team' and lead_id = (select lead from pb) and user_id = '11111111-0000-0000-0000-000000000002'), 1::bigint);

-- ---------------------------------------------------------------- closing outcome, reassignment, manual follow-up, lost
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000002', '+917627000002', 'Bina');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000002', 'd0270000-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000005');
select t_fails('agent from another team cannot record on this lead', $$select record_outcome('{"lead_id":"e0270000-0000-0000-0000-000000000002","code":"NP"}')$$);
select as_user('11111111-0000-0000-0000-000000000003');
select t_eq('WANTS_DETAILS -> send the kit first', (record_outcome('{"lead_id":"e0270000-0000-0000-0000-000000000002","code":"WANTS_DETAILS"}') -> 'next_task' ->> 'title'), 'Send the project kit');
-- agent sets a follow-up by hand: it becomes theirs and the open task moves with it
select t_rows('agent moves the follow-up', $$update leads set next_followup_at = now() + interval '5 hours' where id = 'e0270000-0000-0000-0000-000000000002'$$, 1);
reset role; select as_user(null);
select t_eq('follow-up now marked as the agent''s', (select followup_source from leads where id = 'e0270000-0000-0000-0000-000000000002'), 'agent');
select t_eq('open task moved to the new time', (select due_at from tasks where lead_id = 'e0270000-0000-0000-0000-000000000002' and status = 'open'),
  (select next_followup_at from leads where id = 'e0270000-0000-0000-0000-000000000002'));
-- reassignment: the task follows the lead
update leads set assigned_to = '11111111-0000-0000-0000-000000000004' where id = 'e0270000-0000-0000-0000-000000000002';
select t_eq('task follows the new owner', (select assigned_to from tasks where lead_id = 'e0270000-0000-0000-0000-000000000002' and status = 'open'), '11111111-0000-0000-0000-000000000004'::uuid);
-- not interested: plan closed, lost suggested
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000004');
select t_eq('NOT_INT suggests the lost reason', (record_outcome('{"lead_id":"e0270000-0000-0000-0000-000000000002","code":"NOT_INT"}') ->> 'suggest_lost'), 'Not interested');
reset role; select as_user(null);
select t_eq('plan closed', (select status from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000002'), 'closed');
select t_eq('no open auto tasks after closing', (select count(*) from tasks where lead_id = 'e0270000-0000-0000-0000-000000000002' and auto and status = 'open'), 0::bigint);

-- moving the visited lead to Lost ends its plan
update leads set stage_id = (select id from stages where name = 'Lost'), lost_reason_id = (select id from lost_reasons where name = 'Pricing issue')
 where id = (select lead from pb);
select t_eq('lost lead: plan closed', (select status from lead_plans where lead_id = (select lead from pb)), 'closed');
select t_eq('lost lead: tasks cancelled', (select count(*) from tasks where lead_id = (select lead from pb) and auto and status = 'open'), 0::bigint);
select t_eq('lost lead: automatic follow-up cleared', (select next_followup_at from leads where id = (select lead from pb)), null::timestamptz);

-- ---------------------------------------------------------------- visit planned in the existing screen, and a soon visit
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000003', '+917627000003', 'Chetan');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000003', 'd0270000-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003');
insert into site_visits(lead_id, project_id, scheduled_at, status) values
  ('e0270000-0000-0000-0000-000000000003', 'bbbbbbbb-0000-0000-0000-000000000001', now() + interval '30 minutes', 'planned');
select t_eq('visit in 30 minutes skips past steps to logging the outcome', (select plan_step from tasks where lead_id = 'e0270000-0000-0000-0000-000000000003' and status = 'open'), 4);
update site_visits set status = 'no_show' where lead_id = 'e0270000-0000-0000-0000-000000000003';
select t_eq('no-show from the existing screen -> reschedule plan', (select situation from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000003'), 'visit_noshow');

-- ---------------------------------------------------------------- old app: picklist outcome on a call activity
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000004', '+917627000004', 'Deepa');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000004', 'd0270000-0000-0000-0000-000000000004', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select log_call('{"phone":"7627000004","direction":"outgoing","duration_seconds":0,"provider":"android","device_call_id":"pb4"}');
select t_rows('old form saves an activity', $$insert into activities(lead_id, type, outcome, assigned_to, created_by, completed_at) values ('e0270000-0000-0000-0000-000000000004', 'call', 'No answer', auth.uid(), auth.uid(), now())$$, 1);
reset role; select as_user(null);
select t_eq('old outcome mapped onto the call', (select outcome_code from calls where provider_call_id = 'pb4'), 'NP');
select t_eq('old outcome drives the plan', (select situation from lead_plans where lead_id = 'e0270000-0000-0000-0000-000000000004'), 'no_answer_new');

-- ---------------------------------------------------------------- calls with no outcome are chased
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select log_call('{"phone":"7627000003","direction":"outgoing","duration_seconds":95,"provider":"android","device_call_id":"pb5"}');
reset role; select as_user(null);
-- calls from before the switch-on date are never chased; pretend it was switched on a week ago
update app_settings set value = value || jsonb_build_object('since', now() - interval '7 days') where key = 'playbooks';
update calls set started_at = now() - interval '45 minutes' where provider_call_id = 'pb5';
select run_playbooks();
select t_eq('agent told about a call with no outcome', (select count(*) from notifications where kind = 'outcome_missing' and user_id = '11111111-0000-0000-0000-000000000003'), 1::bigint);
select run_playbooks();
select t_eq('told only once', (select count(*) from notifications where kind = 'outcome_missing' and user_id = '11111111-0000-0000-0000-000000000003'), 1::bigint);
update calls set started_at = now() - interval '25 hours' where provider_call_id = 'pb5';
select run_playbooks();
select t_eq('team leader told after a day', (select count(*) from notifications where kind = 'outcome_missing_team' and user_id = '11111111-0000-0000-0000-000000000002'), 1::bigint);

-- ---------------------------------------------------------------- reminders and idle rotation respect automatic follow-ups
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000005', '+917627000005', 'Esha');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000005', 'd0270000-0000-0000-0000-000000000005', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
update tasks set due_at = now() + interval '10 minutes' where lead_id = 'e0270000-0000-0000-0000-000000000005' and status = 'open';
select private.pb_set_followup('e0270000-0000-0000-0000-000000000005', now() + interval '10 minutes', 'Call the new lead now');
select queue_reminders();
select t_eq('task reminder sent', (select count(*) from notifications where kind = 'task_due' and lead_id = 'e0270000-0000-0000-0000-000000000005'), 1::bigint);
select t_eq('no duplicate follow-up reminder', (select count(*) from notifications where kind = 'followup_due' and lead_id = 'e0270000-0000-0000-0000-000000000005'), 0::bigint);
update leads set stage_id = (select id from stages where name = 'Follow-up') where id = 'e0270000-0000-0000-0000-000000000005';
update leads set created_at = now() - interval '40 days', last_activity_at = now() - interval '40 days', stage_changed_at = now() - interval '40 days',
                 assigned_at = now() - interval '40 days'
 where id = 'e0270000-0000-0000-0000-000000000005';
select private.pb_set_followup('e0270000-0000-0000-0000-000000000005', now() + interval '2 days', 'x');
select t_eq('automatic follow-up does not protect an idle lead',
  (select count(*) from private.idle_candidates((select value from app_settings where key = 'rotation')) where lead_id = 'e0270000-0000-0000-0000-000000000005'), 1::bigint);
update leads set next_followup_at = now() + interval '2 days' + interval '1 minute' where id = 'e0270000-0000-0000-0000-000000000005';
select t_eq('a follow-up the agent set does protect it',
  (select count(*) from private.idle_candidates((select value from app_settings where key = 'rotation')) where lead_id = 'e0270000-0000-0000-0000-000000000005'), 0::bigint);

-- ---------------------------------------------------------------- the queue
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select t_true('queue lists the agent''s open tasks', (select count(*) > 0 from my_queue()));
select t_true('queue is in priority order', (select bool_and(ok) from (select priority >= lag(priority, 1, 0) over (order by priority, due_at) ok from my_queue()) x));
select t_fails('agent cannot see a colleague''s queue', $$select * from my_queue('11111111-0000-0000-0000-000000000004')$$);
select as_user('11111111-0000-0000-0000-000000000002');
select t_true('team leader can see a report''s queue', (select count(*) >= 0 from my_queue('11111111-0000-0000-0000-000000000003')));
select as_user('11111111-0000-0000-0000-000000000003');
select t_fails('agent cannot run the minute job', $$select run_playbooks()$$);
select t_fails('agent cannot edit outcome codes', $$insert into outcome_codes(code, label, kind) values ('X', 'x', 'call')$$);
select t_eq('agent can read outcome codes', (select count(*) from outcome_codes where kind = 'call') > 10, true);
reset role; select as_user(null);
select t_eq('every outcome situation has a playbook with steps',
  (select count(*) from outcome_codes oc where oc.situation is not null and not exists (select 1 from playbook_steps ps where ps.situation = oc.situation)), 0::bigint);
select t_eq('every follow-on playbook exists', (select count(*) from playbooks where then_situation is not null and then_situation not in (select situation from playbooks)), 0::bigint);

-- ---------------------------------------------------------------- WhatsApp messages and the test clock
select t_eq('every step template exists', (select count(*) from playbook_steps ps where ps.template_name is not null
   and not exists (select 1 from message_templates m where m.name = ps.template_name and m.channel = 'whatsapp')), 0::bigint);
select t_eq('every whatsapp and kit step has a message', (select count(*) from playbook_steps where action in ('whatsapp', 'send_kit') and template_name is null), 0::bigint);
insert into people(id, phone_e164, full_name) values ('d0270000-0000-0000-0000-000000000020', '+917627000020', 'Farhan Siddiqui');
insert into leads(id, person_id, project_id, stage_id, assigned_to) values
  ('e0270000-0000-0000-0000-000000000020', 'd0270000-0000-0000-0000-000000000020', 'bbbbbbbb-0000-0000-0000-000000000001',
   (select id from stages where name = 'Follow-up'), '11111111-0000-0000-0000-000000000003');
update profiles set phone = '+919800000003' where id = '11111111-0000-0000-0000-000000000003';
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000003');
select record_outcome('{"lead_id":"e0270000-0000-0000-0000-000000000020","code":"WANTS_DETAILS"}');
select t_true('kit message is filled in', (select task_message(id) ->> 'text' like 'Hi Farhan, as discussed, here are the details of %' from tasks where lead_id = 'e0270000-0000-0000-0000-000000000020' and status = 'open'));
select t_eq('message goes to the lead''s number', (select task_message(id) ->> 'phone' from tasks where lead_id = 'e0270000-0000-0000-0000-000000000020' and status = 'open'), '+917627000020');
reset role; select as_user(null);
create temp table pb_msg as select id from tasks where lead_id = 'e0270000-0000-0000-0000-000000000020' and status = 'open';
grant select on pb_msg to authenticated;
set role authenticated;
select as_user('11111111-0000-0000-0000-000000000005');
select t_fails('another team cannot read the message', $$select task_message((select id from pb_msg))$$);
reset role; select as_user(null);
select set_config('app.pb_clock', '2030-01-01 12:00+05:30', false);
select t_true('session clock ignored while test_clock is off', private.pb_now() < '2029-01-01');
update app_settings set value = value || '{"test_clock":true}' where key = 'playbooks';
select t_eq('session clock used when test_clock is on', private.pb_now(), '2030-01-01 12:00+05:30'::timestamptz);
update app_settings set value = value || '{"test_clock":false}' where key = 'playbooks';
select set_config('app.pb_clock', '', false);
update app_settings set value = value || '{"enabled":false}' where key = 'playbooks';
\echo ALL PLAYBOOK TESTS PASSED
