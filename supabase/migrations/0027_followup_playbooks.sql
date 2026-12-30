-- Relive CRM 0027: follow-up playbooks (Phase 0 and Phase 1 of claude/followup-sales-playbook.md).
--
-- Every call and visit ends with an outcome code. The code, the lead's stage and any date the customer gave decide
-- the lead's next step: a task for the agent (or their team leader) with a due time and what to say. Tasks reuse the
-- existing reminders, bell and push. Missed tasks escalate to the agent, then the team leader. Calls left without an
-- outcome are chased the same way.
--
-- Switches (app_settings key 'playbooks'):
--   enabled        false  -> outcomes, stage moves and qualification are still recorded, but no plans or tasks are made
--   outcome_nags   true   -> agents (then team leaders) are told about calls with no outcome
-- Nothing changes for existing leads until 'enabled' is switched on, and even then only leads that get a new
-- outcome, visit or assignment start a plan. Old Cratio leads are not re-planned here.

-- ================================================================ settings and picklists
insert into app_settings(key, value) values ('playbooks', jsonb_build_object(
  'enabled', false,
  'outcome_required', true,
  'outcome_nags', true,
  'outcome_nag_minutes', 30,
  'outcome_manager_hours', 24,
  'work_start', '10:00',
  'work_end', '20:00',
  'overdue_agent_minutes', 120,
  'overdue_manager_minutes', 1440,
  'overdue_manager_minutes_priority', 240,
  'miss_escalate_after', 5,
  'test_clock', false,
  'since', now()))
on conflict (key) do nothing;

alter table picklist_values drop constraint if exists picklist_values_list_check;
alter table picklist_values add constraint picklist_values_list_check check (list in (
  'priority', 'budget', 'unit_size', 'possession', 'location', 'task_category', 'call_outcome', 'lead_type',
  'property_type', 'bhk', 'lead_tag', 'interest', 'purpose', 'timeline'));
insert into picklist_values(list, value, position) values
  ('purpose', 'Self use', 1), ('purpose', 'Investment', 2), ('purpose', 'Both', 3),
  ('timeline', 'Immediately', 1), ('timeline', 'Within 3 months', 2), ('timeline', '3 to 6 months', 3),
  ('timeline', '6 to 12 months', 4), ('timeline', 'Just exploring', 5)
on conflict (list, value) do nothing;

alter table leads add column if not exists purpose text;
alter table leads add column if not exists timeline text;
-- who set next_followup_at: 'agent' (by hand) or 'playbook' (automatic). Idle rotation and the follow-up reminder
-- only honour follow-ups an agent set; automatic ones are handled through their task.
alter table leads add column if not exists followup_source text;
do $$ begin
  alter table leads add constraint leads_followup_source_chk check (followup_source in ('agent', 'playbook'));
exception when duplicate_object then null; end $$;

-- ================================================================ playbooks, steps and outcome codes
create table if not exists playbooks (
  situation text primary key,
  label text not null,
  then_situation text references playbooks(situation),
  description text,
  active boolean not null default true
);

create table if not exists playbook_steps (
  id bigint generated always as identity primary key,
  situation text not null references playbooks(situation) on delete cascade,
  step int not null check (step > 0),
  action text not null check (action in ('call', 'whatsapp', 'send_kit', 'log_visit')),
  title text not null,
  talking_points text,
  from_anchor boolean not null default false,   -- time counts from the plan's date (visit, event, return date) instead of now
  delay interval not null default '0',
  at_time time,                                 -- if set, the step is due at this clock time (India) on the resulting day
  assignee text not null default 'owner' check (assignee in ('owner', 'manager')),
  escalate_minutes int,                         -- overrides the team leader escalation time for this step
  unique (situation, step)
);

create table if not exists outcome_codes (
  code text primary key,
  label text not null,
  kind text not null check (kind in ('call', 'visit')),
  connected boolean not null default true,
  miss boolean not null default false,          -- call did not connect: retries follow the no-answer playbooks
  situation text references playbooks(situation),
  closes boolean not null default false,        -- ends the plan; the app suggests marking the lead lost
  lost_reason text,                             -- suggested lost reason (lost_reasons.name)
  stage_on text,                                -- move the lead forward to this stage (never backwards, never won/lost)
  needs text check (needs in ('datetime', 'date')),
  needs_required boolean not null default false,
  position int not null default 0,
  active boolean not null default true
);

create table if not exists lead_plans (
  lead_id uuid primary key references leads(id) on delete cascade,
  situation text references playbooks(situation),
  step int not null default 1,
  anchor_at timestamptz,
  status text not null default 'active' check (status in ('active', 'done', 'closed')),
  misses int not null default 0,                -- unanswered calls in a row
  ever_connected boolean not null default false,
  last_code text references outcome_codes(code),
  last_outcome_at timestamptz,
  started_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists lead_plans_situation_idx on lead_plans(situation) where status = 'active';

alter table tasks add column if not exists auto boolean not null default false;
alter table tasks add column if not exists plan_situation text;
alter table tasks add column if not exists plan_step int;
alter table tasks add column if not exists action text;
alter table tasks add column if not exists talking_points text;
alter table tasks add column if not exists escalation_level int not null default 0;
alter table tasks drop constraint if exists tasks_status_check;
alter table tasks add constraint tasks_status_check check (status in ('open', 'done', 'cancelled'));
create index if not exists tasks_auto_open_idx on tasks(lead_id) where auto and status = 'open';
create index if not exists tasks_auto_due_idx on tasks(due_at) where auto and status = 'open';

alter table calls add column if not exists outcome_code text references outcome_codes(code);
alter table calls add column if not exists outcome_at timestamptz;
alter table calls add column if not exists outcome_by uuid references profiles(id) on delete set null;
alter table calls add column if not exists outcome_nag int not null default 0;
create index if not exists calls_pending_outcome_idx on calls(agent_id, started_at) where outcome_code is null and lead_id is not null;

alter table site_visits add column if not exists outcome_code text references outcome_codes(code);

-- ---------------------------------------------------------------- seed: playbooks
insert into playbooks(situation, label, description) values
  ('new_lead',      'New lead',                     'Call within 5 minutes of the enquiry.'),
  ('no_answer_new', 'Never reached',                'Retries for a lead nobody has spoken to yet: 8 attempts over about 14 days.'),
  ('no_answer',     'Stopped answering',            'Retries for a lead we have spoken to before.'),
  ('call_at',       'Call back at a set time',      'The customer chose a time.'),
  ('wants_details', 'Wants details',                'Send the project kit, then ask for a visit.'),
  ('away',          'Out of town',                  'Follow up on the day they are back.'),
  ('family',        'Discussing with family',       'Bring the decision-maker to a weekend visit.'),
  ('finance',       'Waiting on finance',           'Follow up on the expected date; offer loan help.'),
  ('price',         'Price objection',              'Offer projects that fit the budget.'),
  ('mismatch',      'Wants something else',         'Offer projects that match the requirement.'),
  ('event',         'Coming to an event',           'Remind before, follow up after.'),
  ('thinking',      'Interested, no date',          'Call with something new each time.'),
  ('nurture',       'Monthly check-in',             'Low-touch follow-up for leads that went quiet.'),
  ('visit_fixed',   'Visit fixed',                  'Confirm, remind, then log the outcome.'),
  ('visit_noshow',  'Missed the visit',             'Reschedule.'),
  ('visit_done',    'Visited',                      'Thank, send the cost sheet, push for a decision.')
on conflict (situation) do nothing;
update playbooks set then_situation = x.nxt from (values
  ('no_answer_new', 'nurture'), ('no_answer', 'nurture'), ('call_at', 'thinking'), ('wants_details', 'thinking'),
  ('away', 'thinking'), ('family', 'thinking'), ('finance', 'nurture'), ('price', 'thinking'), ('mismatch', 'thinking'),
  ('event', 'thinking'), ('thinking', 'nurture'), ('visit_fixed', 'thinking'), ('visit_noshow', 'thinking'),
  ('visit_done', 'thinking'), ('new_lead', 'thinking')) as x(sit, nxt)
 where playbooks.situation = x.sit and playbooks.then_situation is null;

-- ---------------------------------------------------------------- seed: steps
insert into playbook_steps(situation, step, action, title, talking_points, from_anchor, delay, at_time, assignee, escalate_minutes) values
  ('new_lead', 1, 'call', 'Call the new lead now', 'Introduce yourself and Relive. Confirm what they enquired about. Ask budget, type, location, purpose and timeline. Offer a visit slot.', false, '0', null, 'owner', null),

  ('no_answer_new', 1, 'call', 'Retry call (2nd attempt)', 'If not picked again, send the "Could not reach you" WhatsApp template.', false, '30 minutes', null, 'owner', null),
  ('no_answer_new', 2, 'call', 'Retry call (3rd attempt)', null, false, '3 hours', null, 'owner', null),
  ('no_answer_new', 3, 'call', 'Retry call in the morning', null, false, '1 day', '10:30', 'owner', null),
  ('no_answer_new', 4, 'call', 'Retry call in the evening', null, false, '1 day', '18:00', 'owner', null),
  ('no_answer_new', 5, 'call', 'Retry call', null, false, '2 days', '11:00', 'owner', null),
  ('no_answer_new', 6, 'call', 'Retry call', null, false, '3 days', '17:00', 'owner', null),
  ('no_answer_new', 7, 'call', 'Last retry before monthly check-ins', null, false, '7 days', '11:00', 'owner', null),

  ('no_answer', 1, 'call', 'Retry call (they stopped answering)', 'Try a different time of day from the last attempt.', false, '1 day', '11:00', 'owner', null),
  ('no_answer', 2, 'call', 'Retry call in the evening', null, false, '1 day', '18:00', 'owner', null),
  ('no_answer', 3, 'call', 'Retry call and send WhatsApp', 'Send the "Could not reach you" WhatsApp template after this attempt.', false, '1 day', '13:00', 'owner', null),
  ('no_answer', 4, 'call', 'Retry call', null, false, '3 days', '11:00', 'owner', null),
  ('no_answer', 5, 'call', 'Retry call', null, false, '3 days', '17:00', 'owner', null),
  ('no_answer', 6, 'call', 'Last retry before monthly check-ins', null, false, '3 days', '12:00', 'owner', null),

  ('call_at', 1, 'call', 'Call back at the time they asked', 'They chose this time: be on time.', true, '0', null, 'owner', null),

  ('wants_details', 1, 'send_kit', 'Send the project kit', 'Brochure, short video, price range and location pin on WhatsApp. Note what you sent.', false, '0', null, 'owner', null),
  ('wants_details', 2, 'call', 'Ask if they saw the details', 'Answer questions and offer two specific visit slots.', false, '1 day', '11:00', 'owner', null),
  ('wants_details', 3, 'call', 'Pitch the best alternative project', 'If the first project did not land, offer the closest match on budget and location.', false, '2 days', '12:00', 'owner', null),

  ('away', 1, 'whatsapp', 'Welcome-back message', 'Message the day before they are back and propose a weekend visit.', true, '-1 day', '18:00', 'owner', null),
  ('away', 2, 'call', 'Call on the day they are back', 'Fix a visit date.', true, '0', '11:00', 'owner', null),

  ('family', 1, 'call', 'Offer a weekend family visit', 'Ask who decides and invite them together. Offer a cab pickup if the project has one.', false, '2 days', '12:00', 'owner', null),
  ('family', 2, 'send_kit', 'Send the family pack', 'Amenities, school and hospital distances, payment plan.', false, '3 days', '12:00', 'owner', null),
  ('family', 3, 'call', 'Team leader call', 'Team leader calls to help them decide on a visit date.', false, '5 days', '12:00', 'manager', null),

  ('finance', 1, 'call', 'Check on their loan or approval', 'Offer loan help and an eligibility check with partner banks.', true, '0', '11:00', 'owner', null),
  ('finance', 2, 'call', 'Check on finance again', null, false, '14 days', '11:00', 'owner', null),
  ('finance', 3, 'call', 'Check on finance again', null, false, '14 days', '11:00', 'owner', null),

  ('price', 1, 'send_kit', 'Send projects that fit their budget', 'Pick 2 or 3 projects within their budget and send one kit.', false, '0', null, 'owner', null),
  ('price', 2, 'call', 'Call about the alternative', null, false, '2 days', '12:00', 'owner', null),

  ('mismatch', 1, 'send_kit', 'Send projects that match what they want', 'Match type, budget and location. If nothing fits, mark lost as "Wrong client segment".', false, '0', null, 'owner', null),
  ('mismatch', 2, 'call', 'Call about the alternative', null, false, '2 days', '12:00', 'owner', null),

  ('event', 1, 'call', 'Reminder call for the event', null, true, '-2 days', '11:00', 'owner', null),
  ('event', 2, 'whatsapp', 'Send the event location pin', null, true, '0', '09:00', 'owner', null),
  ('event', 3, 'call', 'Ask if they attended', 'If they came, follow up like a visit. If not, invite them for a site visit instead.', true, '1 day', '11:00', 'owner', null),

  ('thinking', 1, 'call', 'Call with something new', 'A price update, an offer, construction progress or an event. Ask for a visit date.', false, '3 days', '11:00', 'owner', null),
  ('thinking', 2, 'call', 'Call with something new', null, false, '4 days', '11:00', 'owner', null),
  ('thinking', 3, 'call', 'Call with something new', null, false, '10 days', '11:00', 'owner', null),
  ('thinking', 4, 'call', 'Call with something new', null, false, '10 days', '11:00', 'owner', null),

  ('nurture', 1, 'call', 'Monthly check-in', 'Share anything new that matches their requirement.', false, '30 days', '11:00', 'owner', null),
  ('nurture', 2, 'call', 'Monthly check-in', null, false, '30 days', '11:00', 'owner', null),
  ('nurture', 3, 'call', 'Monthly check-in', null, false, '30 days', '11:00', 'owner', null),

  ('visit_fixed', 1, 'call', 'Confirm tomorrow''s visit', 'Confirm time, people coming and pickup.', true, '-1 day', '18:00', 'owner', null),
  ('visit_fixed', 2, 'whatsapp', 'Send the location pin', null, true, '-2 hours', null, 'owner', null),
  ('visit_fixed', 3, 'call', 'Call before the visit', null, true, '-1 hour', null, 'owner', null),
  ('visit_fixed', 4, 'log_visit', 'Log the visit outcome', 'Mark it done, no-show or rescheduled, and write what they said.', true, '2 hours', null, 'owner', 1440),

  ('visit_noshow', 1, 'call', 'Call to reschedule the visit', null, false, '1 hour', null, 'owner', null),
  ('visit_noshow', 2, 'call', 'Try again to reschedule', null, false, '2 days', '11:00', 'owner', null),
  ('visit_noshow', 3, 'call', 'Try again to reschedule', null, false, '2 days', '17:00', 'owner', null),

  ('visit_done', 1, 'whatsapp', 'Send a thank-you message', 'Thank them for visiting. Make sure their feedback is written on the visit.', false, '1 hour', null, 'owner', null),
  ('visit_done', 2, 'send_kit', 'Send the cost sheet', 'Cost sheet for the unit discussed; answer any open questions.', false, '1 day', '11:00', 'owner', null),
  ('visit_done', 3, 'call', 'Ask for a decision', 'Push for a booking, or plan a family visit or the next option.', false, '2 days', '12:00', 'owner', null),
  ('visit_done', 4, 'call', 'Team leader call', 'Team leader calls to handle objections and close.', false, '4 days', '12:00', 'manager', null),
  ('visit_done', 5, 'call', 'Weekly call with something new', null, false, '7 days', '12:00', 'owner', null),
  ('visit_done', 6, 'call', 'Weekly call with something new', null, false, '7 days', '12:00', 'owner', null),
  ('visit_done', 7, 'call', 'Weekly call with something new', null, false, '7 days', '12:00', 'owner', null),
  ('visit_done', 8, 'call', 'Weekly call with something new', null, false, '7 days', '12:00', 'owner', null)
on conflict (situation, step) do nothing;

-- ---------------------------------------------------------------- seed: outcome codes
insert into outcome_codes(code, label, kind, connected, miss, situation, closes, lost_reason, stage_on, needs, needs_required, position) values
  ('NP',          'Not picked',                        'call', false, true,  null,            false, null,                   null,                   null,       false, 1),
  ('BUSY',        'Busy or rejected',                  'call', false, true,  null,            false, null,                   null,                   null,       false, 2),
  ('OFF',         'Switched off or not reachable',     'call', false, true,  null,            false, null,                   null,                   null,       false, 3),
  ('WAIT',        'On another call',                   'call', false, true,  null,            false, null,                   null,                   null,       false, 4),
  ('DND',         'Do-not-disturb suspected',          'call', false, true,  null,            false, null,                   null,                   null,       false, 5),
  ('BADNO',       'Invalid or wrong number',           'call', false, false, null,            true,  'Wrong info',           null,                   null,       false, 6),
  ('VISIT_FIXED', 'Visit fixed',                       'call', true,  false, 'visit_fixed',   false, null,                   'Site Visit Scheduled', 'datetime', true,  10),
  ('WANTS_DETAILS','Wants details first',              'call', true,  false, 'wants_details', false, null,                   'Follow-up',            null,       false, 11),
  ('CALL_AT',     'Call back at a set time',           'call', true,  false, 'call_at',       false, null,                   'Follow-up',            'datetime', true,  12),
  ('AWAY_UNTIL',  'Out of town',                       'call', true,  false, 'away',          false, null,                   'Follow-up',            'date',     false, 13),
  ('FAMILY',      'Discussing with family',            'call', true,  false, 'family',        false, null,                   'Follow-up',            null,       false, 14),
  ('FINANCE',     'Waiting on loan or approval',       'call', true,  false, 'finance',       false, null,                   'Follow-up',            'date',     false, 15),
  ('PRICE',       'Price or budget objection',         'call', true,  false, 'price',         false, null,                   'Follow-up',            null,       false, 16),
  ('MISMATCH',    'Wants something we did not pitch',  'call', true,  false, 'mismatch',      false, null,                   'Follow-up',            null,       false, 17),
  ('EVENT_YES',   'Coming to an event',                'call', true,  false, 'event',         false, null,                   'Follow-up',            'datetime', true,  18),
  ('THINKING',    'Interested, no date yet',           'call', true,  false, 'thinking',      false, null,                   'Follow-up',            null,       false, 19),
  ('BOUGHT',      'Already bought elsewhere',          'call', true,  false, null,            true,  'Bought elsewhere',     null,                   null,       false, 30),
  ('NOT_INT',     'Not interested',                    'call', true,  false, null,            true,  'Not interested',       null,                   null,       false, 31),
  ('BROKER',      'Broker or channel partner',         'call', true,  false, null,            true,  'Other',                null,                   null,       false, 32),
  ('WRONG_INFO',  'Did not enquire or wrong person',   'call', true,  false, null,            true,  'Wrong info',           null,                   null,       false, 33),
  ('V_LIKED',     'Liked it, wants cost sheet',        'visit', true, false, 'visit_done',    false, null,                   'Site Visit Done',      null,       false, 40),
  ('V_FAMILY',    'Liked it, family needs to see it',  'visit', true, false, 'visit_done',    false, null,                   'Site Visit Done',      null,       false, 41),
  ('V_OPTIONS',   'Wants to see other options',        'visit', true, false, 'visit_done',    false, null,                   'Site Visit Done',      null,       false, 42),
  ('V_PRICE',     'Price too high',                    'visit', true, false, 'visit_done',    false, null,                   'Site Visit Done',      null,       false, 43),
  ('V_NOT_INT',   'Not interested after the visit',    'visit', true, false, null,            true,  'Not interested',       'Site Visit Done',      null,       false, 44),
  ('V_NOSHOW',    'Did not come',                      'visit', false, false,'visit_noshow',  false, null,                   null,                   null,       false, 45),
  ('V_RESCHED',   'Moved to a new date',               'visit', true, false, 'visit_fixed',   false, null,                   null,                   'datetime', true,  46)
on conflict (code) do nothing;

-- ================================================================ engine
-- The engine's clock. Always the real time, unless the 'test_clock' switch is on and the session sets app.pb_clock
-- (used only by tests and the local scenario runs to simulate days passing).
create or replace function private.pb_now() returns timestamptz
language sql stable security definer set search_path = public as $$
  select case when coalesce((select (value ->> 'test_clock')::boolean from app_settings where key = 'playbooks'), false)
              then coalesce(nullif(current_setting('app.pb_clock', true), '')::timestamptz, now())
              else now() end
$$;

create or replace function private.pb_settings() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce((select value from app_settings where key = 'playbooks'), '{}'::jsonb)
$$;

create or replace function private.pb_enabled() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((private.pb_settings() ->> 'enabled')::boolean, false)
$$;

-- When a step is due. With at_time, the step lands on that clock time (India) of the day reached after the delay.
-- Steps counted from now with no clock time are kept inside working hours.
create or replace function private.pb_due(p_base timestamptz, p_delay interval, p_at time, p_clamp boolean)
returns timestamptz language plpgsql stable security definer set search_path = public as $$
declare
  s jsonb := private.pb_settings();
  t timestamptz := p_base + coalesce(p_delay, interval '0');
  ws time := coalesce(nullif(s ->> 'work_start', '')::time, '10:00');
  we time := coalesce(nullif(s ->> 'work_end', '')::time, '20:00');
  lt timestamp;
begin
  if p_at is not null then
    t := ((t at time zone 'Asia/Kolkata')::date + p_at) at time zone 'Asia/Kolkata';
  end if;
  if p_clamp then
    lt := t at time zone 'Asia/Kolkata';
    if lt::time < ws then
      t := (lt::date + ws) at time zone 'Asia/Kolkata';
    elsif lt::time > we then
      t := ((lt::date + 1) + ws) at time zone 'Asia/Kolkata';
    end if;
  end if;
  return t;
end $$;

-- Writes the lead's next follow-up without it counting as an agent's own follow-up.
create or replace function private.pb_set_followup(p_lead uuid, p_due timestamptz, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform set_config('app.playbook_write', '1', true);
  update leads set next_followup_at = p_due,
                   next_followup_note = case when p_due is null then null else p_note end,
                   followup_source = case when p_due is null then null else 'playbook' end
   where id = p_lead;
  perform set_config('app.playbook_write', '', true);
end $$;

create or replace function private.pb_cancel_tasks(p_lead uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('app.playbook_write', '1', true);
  update tasks set status = 'cancelled' where lead_id = p_lead and auto and status = 'open';
  perform set_config('app.playbook_write', '', true);
end $$;

create or replace function private.pb_close(p_lead uuid, p_status text, p_code text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform private.pb_cancel_tasks(p_lead);
  insert into lead_plans(lead_id, status, last_code, last_outcome_at)
  values (p_lead, p_status, p_code, case when p_code is null then null else private.pb_now() end)
  on conflict (lead_id) do update set status = excluded.status,
    last_code = coalesce(excluded.last_code, lead_plans.last_code),
    last_outcome_at = coalesce(excluded.last_outcome_at, lead_plans.last_outcome_at), updated_at = private.pb_now();
  if exists (select 1 from leads where id = p_lead and followup_source = 'playbook') then
    perform private.pb_set_followup(p_lead, null);
  end if;
end $$;

-- Puts the lead on a step and creates its task. Steps whose time (counted from the plan's date) has already passed are
-- skipped when a later step exists. When a playbook runs out, the lead moves to its follow-on playbook, or the plan ends.
create or replace function private.pb_start(p_lead uuid, p_situation text, p_step int, p_anchor timestamptz,
                                            p_override timestamptz default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  st playbook_steps; v_next text; v_owner uuid; v_kind stage_kind; v_due timestamptz; v_assignee uuid; v_task uuid; i int := 0;
begin
  perform private.pb_cancel_tasks(p_lead);
  select l.assigned_to, s.kind into v_owner, v_kind from leads l join stages s on s.id = l.stage_id where l.id = p_lead;
  if v_kind is distinct from 'open' then
    perform private.pb_close(p_lead, 'closed');
    return null;
  end if;
  loop
    i := i + 1;
    if i > 60 then raise exception 'playbook loop at % step %', p_situation, p_step; end if;
    select * into st from playbook_steps where situation = p_situation and step = p_step;
    if not found then
      select then_situation into v_next from playbooks where situation = p_situation;
      if v_next is null or v_next = p_situation then
        insert into lead_plans(lead_id, situation, step, anchor_at, status) values (p_lead, p_situation, p_step, p_anchor, 'done')
        on conflict (lead_id) do update set situation = excluded.situation, step = excluded.step, anchor_at = excluded.anchor_at,
          status = 'done', updated_at = private.pb_now();
        if exists (select 1 from leads where id = p_lead and followup_source = 'playbook') then
          perform private.pb_set_followup(p_lead, null);
        end if;
        return null;
      end if;
      p_situation := v_next; p_step := 1; p_anchor := private.pb_now(); p_override := null;
      continue;
    end if;
    v_due := coalesce(p_override,
                      private.pb_due(case when st.from_anchor then coalesce(p_anchor, private.pb_now()) else private.pb_now() end,
                                     st.delay, st.at_time, st.at_time is null and not st.from_anchor));
    if p_override is null and st.from_anchor and v_due < private.pb_now() - interval '5 minutes'
       and exists (select 1 from playbook_steps where situation = p_situation and step > p_step) then
      p_step := p_step + 1;
      continue;
    end if;
    exit;
  end loop;

  insert into lead_plans(lead_id, situation, step, anchor_at, status) values (p_lead, p_situation, p_step, p_anchor, 'active')
  on conflict (lead_id) do update set situation = excluded.situation, step = excluded.step, anchor_at = excluded.anchor_at,
    status = 'active', updated_at = private.pb_now();

  if v_owner is not null then
    v_assignee := v_owner;
    if st.assignee = 'manager' then
      select coalesce(p.manager_id, v_owner) into v_assignee from profiles p where p.id = v_owner;
    end if;
    perform set_config('app.playbook_write', '1', true);
    insert into tasks(lead_id, title, category, assigned_to, created_by, due_at, auto, plan_situation, plan_step, action, talking_points)
    values (p_lead, st.title, 'Playbook', v_assignee, null, v_due, true, p_situation, p_step, st.action, st.talking_points)
    returning id into v_task;
    perform set_config('app.playbook_write', '', true);
  end if;
  perform private.pb_set_followup(p_lead, v_due, st.title);
  return v_task;
end $$;

-- Moves a lead forward to a named stage, never backwards and never into won or lost.
create or replace function private.pb_stage_forward(p_lead uuid, p_stage text) returns void
language plpgsql security definer set search_path = public as $$
declare v_target uuid; v_tpos int; v_tkind stage_kind; v_pos int; v_kind stage_kind;
begin
  if p_stage is null then return; end if;
  select id, position, kind into v_target, v_tpos, v_tkind from stages where name = p_stage;
  if v_target is null or v_tkind <> 'open' then return; end if;
  select s.position, s.kind into v_pos, v_kind from leads l join stages s on s.id = l.stage_id where l.id = p_lead;
  if v_kind = 'open' and v_tpos > v_pos then
    update leads set stage_id = v_target where id = p_lead;
  end if;
end $$;

-- The heart of it: an outcome moves the lead's plan.
create or replace function private.pb_outcome(p_lead uuid, p_code text, p_chosen timestamptz default null,
                                              p_override timestamptz default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  oc outcome_codes; pl lead_plans; v_sit text; v_step int := 1; v_anchor timestamptz; v_pos int; v_mgr uuid; v_owner uuid;
  s jsonb := private.pb_settings();
begin
  if not private.pb_enabled() then return null; end if;
  select * into oc from outcome_codes where code = p_code;
  if not found then return null; end if;
  select * into pl from lead_plans where lead_id = p_lead for update;

  if oc.closes then
    perform private.pb_close(p_lead, 'closed', p_code);
    return null;
  end if;

  if oc.miss then
    -- a missed confirmation call does not cancel a visit or event that is still ahead
    if pl.status = 'active' and pl.situation in ('visit_fixed', 'event') and pl.anchor_at > private.pb_now() then
      update lead_plans set misses = misses + 1, last_code = p_code, last_outcome_at = private.pb_now(), updated_at = private.pb_now() where lead_id = p_lead;
      return null;
    end if;
    v_sit := case when coalesce(pl.ever_connected, false) then 'no_answer' else 'no_answer_new' end;
    if pl.status = 'active' and pl.situation = v_sit then v_step := pl.step + 1; end if;
    insert into lead_plans(lead_id, misses, last_code, last_outcome_at) values (p_lead, 1, p_code, private.pb_now())
    on conflict (lead_id) do update set misses = lead_plans.misses + 1, last_code = excluded.last_code,
      last_outcome_at = excluded.last_outcome_at, updated_at = private.pb_now()
    returning * into pl;
    -- a late-stage lead that keeps not answering goes to the team leader
    select st.position, l.assigned_to into v_pos, v_owner from leads l join stages st on st.id = l.stage_id where l.id = p_lead;
    if pl.misses = coalesce((s ->> 'miss_escalate_after')::int, 5)
       and v_pos >= (select position from stages where name = 'Site Visit Done') then
      select manager_id into v_mgr from profiles where id = v_owner;
      perform public.notify(v_mgr, 'lead_not_answering', 'Not answering: ' || pl.misses || ' calls in a row',
                            public.lead_label(p_lead), p_lead);
    end if;
    return private.pb_start(p_lead, v_sit, v_step, private.pb_now(), p_override);
  end if;

  v_sit := oc.situation;
  if v_sit is null then return null; end if;
  v_anchor := coalesce(p_chosen, case v_sit when 'away' then private.pb_now() + interval '7 days'
                                            when 'finance' then private.pb_now() + interval '7 days'
                                            when 'call_at' then private.pb_now() + interval '1 day'
                                            else private.pb_now() end);
  insert into lead_plans(lead_id, ever_connected, misses, last_code, last_outcome_at)
  values (p_lead, oc.connected, 0, p_code, private.pb_now())
  on conflict (lead_id) do update set ever_connected = lead_plans.ever_connected or excluded.ever_connected,
    misses = 0, last_code = excluded.last_code, last_outcome_at = excluded.last_outcome_at, updated_at = private.pb_now();
  return private.pb_start(p_lead, v_sit, 1, v_anchor, p_override);
end $$;

-- ================================================================ what the apps call
-- After every call: the outcome code, an optional remark, the date the customer chose (where the code needs one), and
-- any qualification answers. Links to the agent's latest call on the lead with no outcome (last 3 hours) unless a
-- call_id is given. Returns the next step so the app can show it straight away.
create or replace function public.record_outcome(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_role app_role := public.app_current_role();
  v_lead uuid := nullif(p ->> 'lead_id', '')::uuid;
  v_call uuid := nullif(p ->> 'call_id', '')::uuid;
  v_notes text := nullif(btrim(p ->> 'notes'), '');
  v_chosen timestamptz := nullif(p ->> 'chosen_at', '')::timestamptz;
  v_override timestamptz := nullif(p ->> 'followup_at', '')::timestamptz;
  v_project uuid := nullif(p ->> 'project_id', '')::uuid;
  oc outcome_codes; v_visit uuid; v_task uuid; t record; pl lead_plans;
begin
  if v_role is null or v_role not in ('admin', 'manager', 'agent') then
    raise exception 'not allowed to record outcomes' using errcode = '42501';
  end if;
  if v_lead is null or not public.can_see_lead_id(v_lead) then
    raise exception 'lead not found' using errcode = '42501';
  end if;
  select * into oc from outcome_codes where code = p ->> 'code' and kind = 'call' and active;
  if not found then raise exception 'pick what happened on the call' using errcode = '22023'; end if;
  if oc.needs_required and v_chosen is null then
    raise exception 'pick the date and time for "%"', oc.label using errcode = '22023';
  end if;
  if v_chosen is not null and oc.needs = 'datetime' and v_chosen < private.pb_now() - interval '10 minutes' then
    raise exception 'that time has already passed' using errcode = '22023';
  end if;

  if v_call is null then
    select id into v_call from calls
     where lead_id = v_lead and agent_id = v_uid and outcome_code is null and started_at > private.pb_now() - interval '3 hours'
     order by started_at desc limit 1;
  end if;
  if v_call is not null then
    update calls set outcome_code = oc.code, outcome = oc.label, notes = coalesce(v_notes, notes),
                     outcome_at = private.pb_now(), outcome_by = v_uid
     where id = v_call and lead_id = v_lead and (agent_id = v_uid or v_role in ('admin', 'manager'));
    if not found then v_call := null; end if;
  end if;
  if v_call is null then
    -- no synced call yet (iPhone, or the call has not uploaded): keep it as a call activity so contact and claims still count
    perform set_config('app.pb_skip_activity', '1', true);
    insert into activities(lead_id, type, outcome, notes, assigned_to, created_by, completed_at)
    values (v_lead, 'call', oc.label, v_notes, v_uid, v_uid, private.pb_now());
    perform set_config('app.pb_skip_activity', '', true);
  end if;
  if v_notes is not null then
    insert into lead_notes(lead_id, body, created_by) values (v_lead, oc.label || ': ' || v_notes, v_uid);
  end if;

  update leads set
    budget_band   = coalesce(nullif(p ->> 'budget_band', ''), budget_band),
    property_type = coalesce(nullif(p ->> 'property_type', ''), property_type),
    location_pref = coalesce(nullif(p ->> 'location_pref', ''), location_pref),
    purpose       = coalesce(nullif(p ->> 'purpose', ''), purpose),
    timeline      = coalesce(nullif(p ->> 'timeline', ''), timeline),
    project_id    = coalesce(project_id, v_project)
   where id = v_lead
     and (nullif(p ->> 'budget_band', '') is not null or nullif(p ->> 'property_type', '') is not null
          or nullif(p ->> 'location_pref', '') is not null or nullif(p ->> 'purpose', '') is not null
          or nullif(p ->> 'timeline', '') is not null or (v_project is not null and project_id is null));

  if oc.code = 'VISIT_FIXED' then
    perform set_config('app.pb_skip_visit', '1', true);
    insert into site_visits(lead_id, project_id, scheduled_at, kind, status, created_by, notes)
    values (v_lead, coalesce(v_project, (select project_id from leads where id = v_lead)), v_chosen, 'site_visit', 'planned', v_uid, v_notes)
    returning id into v_visit;
    perform set_config('app.pb_skip_visit', '', true);
  end if;

  -- move the stage after the visit is planned, so a stage that needs a planned visit finds it
  perform private.pb_stage_forward(v_lead, oc.stage_on);
  v_task := private.pb_outcome(v_lead, oc.code, v_chosen, v_override);
  select * into pl from lead_plans where lead_id = v_lead;
  select id, title, due_at, action, assigned_to into t from tasks where id = v_task;
  return jsonb_build_object(
    'call_id', v_call, 'visit_id', v_visit, 'code', oc.code,
    'situation', pl.situation, 'step', pl.step, 'plan_status', pl.status,
    'next_task', case when t.id is null then null else jsonb_build_object('id', t.id, 'title', t.title, 'due_at', t.due_at,
                                                                           'action', t.action, 'assigned_to', t.assigned_to) end,
    'suggest_lost', case when oc.closes then oc.lost_reason end);
end $$;

-- After a visit or meeting: done (with what they liked and what holds them back), no-show, rescheduled or not interested.
create or replace function public.record_visit_outcome(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_role app_role := public.app_current_role();
  v_visit uuid := nullif(p ->> 'visit_id', '')::uuid;
  v_feedback text := nullif(btrim(p ->> 'feedback'), '');
  v_chosen timestamptz := nullif(p ->> 'chosen_at', '')::timestamptz;
  v record; oc outcome_codes; v_task uuid; t record; pl lead_plans;
begin
  if v_role is null or v_role not in ('admin', 'manager', 'agent') then
    raise exception 'not allowed to record outcomes' using errcode = '42501';
  end if;
  select * into v from site_visits where id = v_visit;
  if not found or not public.can_see_lead_id(v.lead_id) then raise exception 'visit not found' using errcode = '42501'; end if;
  select * into oc from outcome_codes where code = p ->> 'code' and kind = 'visit' and active;
  if not found then raise exception 'pick what happened at the visit' using errcode = '22023'; end if;
  if oc.situation = 'visit_done' and length(coalesce(v_feedback, '')) < 10 then
    raise exception 'write what they liked and what is holding them back' using errcode = '22023';
  end if;
  if oc.needs_required and v_chosen is null then raise exception 'pick the new date and time' using errcode = '22023'; end if;
  if oc.code = 'V_RESCHED' and v_chosen < private.pb_now() - interval '10 minutes' then
    raise exception 'that time has already passed' using errcode = '22023';
  end if;

  perform set_config('app.pb_skip_visit', '1', true);
  update site_visits set
    status = case when oc.code = 'V_NOSHOW' then 'no_show' when oc.code = 'V_RESCHED' then 'planned' else 'done' end,
    scheduled_at = case when oc.code = 'V_RESCHED' then v_chosen else scheduled_at end,
    done_at = case when oc.code in ('V_NOSHOW', 'V_RESCHED') then null else coalesce(done_at, private.pb_now()) end,
    outcome_code = oc.code, outcome = oc.label, feedback = coalesce(v_feedback, feedback)
   where id = v_visit;
  perform set_config('app.pb_skip_visit', '', true);

  if v_feedback is not null then
    insert into lead_notes(lead_id, body, created_by) values (v.lead_id, 'Visit: ' || oc.label || ': ' || v_feedback, v_uid);
  end if;
  perform private.pb_stage_forward(v.lead_id, oc.stage_on);
  v_task := private.pb_outcome(v.lead_id, oc.code, v_chosen, null);
  select * into pl from lead_plans where lead_id = v.lead_id;
  select id, title, due_at, action, assigned_to into t from tasks where id = v_task;
  return jsonb_build_object('visit_id', v_visit, 'code', oc.code, 'situation', pl.situation, 'step', pl.step,
    'plan_status', pl.status,
    'next_task', case when t.id is null then null else jsonb_build_object('id', t.id, 'title', t.title, 'due_at', t.due_at,
                                                                           'action', t.action, 'assigned_to', t.assigned_to) end,
    'suggest_lost', case when oc.closes then oc.lost_reason end);
end $$;

-- Calls of mine (last 48 hours, matched to a lead) still waiting for an outcome. The app asks for these before anything else.
create or replace function public.pending_outcomes()
returns table(call_id uuid, lead_id uuid, lead_label text, started_at timestamptz, direction call_direction,
              status call_status, duration_seconds int, suggested_code text)
language sql stable security definer set search_path = public as $$
  select c.id, c.lead_id, public.lead_label(c.lead_id), c.started_at, c.direction, c.status, c.duration_seconds,
         case c.status when 'connected' then null when 'rejected' then 'BUSY' else 'NP' end
    from calls c
   where c.agent_id = auth.uid() and c.lead_id is not null and c.outcome_code is null
     and c.provider is distinct from 'cratio'
     and c.started_at > greatest(private.pb_now() - interval '48 hours', coalesce((private.pb_settings() ->> 'since')::timestamptz, '-infinity'))
   order by c.started_at desc
$$;

-- Today's queue in working order: customer-chosen times due now, new leads, visited and negotiating leads,
-- family / away / visit-fixed leads, then the rest by how overdue they are. A team leader can view their people's queues.
create or replace function public.my_queue(p_user uuid default null)
returns table(task_id uuid, lead_id uuid, lead_label text, title text, action text, talking_points text, due_at timestamptz,
              priority int, situation text, stage text, auto boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_user uuid := coalesce(p_user, auth.uid());
begin
  if v_user is distinct from auth.uid() and public.app_current_role() is distinct from 'admin' and not public.reports_to_me(v_user) then
    raise exception 'not allowed to see this queue' using errcode = '42501';
  end if;
  return query
  select t.id, t.lead_id, public.lead_label(t.lead_id), t.title, t.action, t.talking_points, t.due_at,
         case when t.plan_situation in ('call_at', 'visit_fixed', 'event') and t.due_at <= private.pb_now() + interval '30 minutes' then 1
              when t.plan_situation in ('new_lead', 'no_answer_new') then 2
              when st.position >= (select position from stages where name = 'Site Visit Done') then 3
              when t.plan_situation in ('family', 'away', 'visit_fixed') then 4
              else 5 end,
         t.plan_situation, st.name, t.auto
    from tasks t
    left join leads l on l.id = t.lead_id
    left join stages st on st.id = l.stage_id
   where t.assigned_to = v_user and t.status = 'open'
     and (t.due_at is null or t.due_at < (((private.pb_now() at time zone 'Asia/Kolkata')::date + 1)::timestamp at time zone 'Asia/Kolkata'))
   order by 8, t.due_at nulls last;
end $$;

-- ================================================================ triggers that keep plans in step with what happens
-- New lead: the 5-minute call, for leads that arrive as New or Yet To Talk. Imports (Cratio rows carry legacy data)
-- are left alone. A follow-up date given when the lead was created is kept as the agent's own and the call is due then.
create or replace function public.pb_leads_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if private.pb_enabled() and new.legacy is null and new.import_ref is null
     and exists (select 1 from stages where id = new.stage_id and kind = 'open'
                    and position <= (select position from stages where lower(name) = 'yet to talk')) then
    perform private.pb_start(new.id, 'new_lead', 1, private.pb_now(), new.next_followup_at);
    if new.next_followup_at is not null then
      perform set_config('app.playbook_write', '1', true);
      update leads set next_followup_at = new.next_followup_at, next_followup_note = new.next_followup_note, followup_source = 'agent'
       where id = new.id;
      perform set_config('app.playbook_write', '', true);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists pb_leads_after_insert on leads;
create trigger pb_leads_after_insert after insert on leads for each row execute function public.pb_leads_after_insert();

-- A follow-up an agent sets by hand is theirs: mark it, and move the open playbook task to that time.
create or replace function public.pb_leads_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.next_followup_at is distinct from old.next_followup_at
     and coalesce(current_setting('app.playbook_write', true), '') <> '1' then
    new.followup_source := case when new.next_followup_at is null then null else 'agent' end;
  end if;
  return new;
end $$;
drop trigger if exists pb_leads_before_update on leads;
create trigger pb_leads_before_update before update on leads for each row execute function public.pb_leads_before_update();

create or replace function public.pb_leads_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_kind stage_kind; pl lead_plans;
begin
  if coalesce(current_setting('app.playbook_write', true), '') = '1' then return null; end if;
  -- won or lost: the plan ends (booked leads move to the post-sales journey)
  if new.stage_id is distinct from old.stage_id then
    select kind into v_kind from stages where id = new.stage_id;
    if v_kind <> 'open' then
      if exists (select 1 from lead_plans where lead_id = new.id) or exists (select 1 from tasks where lead_id = new.id and auto and status = 'open') then
        perform private.pb_close(new.id, 'closed');
      end if;
      return null;
    end if;
  end if;
  if not private.pb_enabled() then return null; end if;
  -- new owner: open playbook tasks follow the lead; a waiting plan gets its task now
  if new.assigned_to is distinct from old.assigned_to then
    if new.assigned_to is null then
      perform private.pb_cancel_tasks(new.id);
    else
      perform set_config('app.playbook_write', '1', true);
      update tasks t set assigned_to = new.assigned_to
       where t.lead_id = new.id and t.auto and t.status = 'open'
         and not exists (select 1 from playbook_steps ps where ps.situation = t.plan_situation and ps.step = t.plan_step and ps.assignee = 'manager');
      perform set_config('app.playbook_write', '', true);
      select * into pl from lead_plans where lead_id = new.id;
      if pl.status = 'active' and not exists (select 1 from tasks where lead_id = new.id and auto and status = 'open') then
        perform private.pb_start(new.id, pl.situation, pl.step, pl.anchor_at, new.next_followup_at);
      end if;
    end if;
  end if;
  -- agent moved the follow-up by hand
  if new.next_followup_at is distinct from old.next_followup_at and new.next_followup_at is not null then
    perform set_config('app.playbook_write', '1', true);
    update tasks set due_at = new.next_followup_at where lead_id = new.id and auto and status = 'open';
    perform set_config('app.playbook_write', '', true);
  end if;
  return null;
end $$;
drop trigger if exists pb_leads_after_update on leads;
create trigger pb_leads_after_update after update of stage_id, assigned_to, next_followup_at on leads
  for each row execute function public.pb_leads_after_update();

-- Visits planned or updated in the existing screens drive the visit playbooks too.
create or replace function public.pb_site_visits_after() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(current_setting('app.pb_skip_visit', true), '') = '1' or not private.pb_enabled() then return null; end if;
  if new.status = 'planned' and new.scheduled_at > private.pb_now()
     and (tg_op = 'INSERT' or old.status is distinct from 'planned' or new.scheduled_at is distinct from old.scheduled_at) then
    insert into lead_plans(lead_id, ever_connected) values (new.lead_id, true)
    on conflict (lead_id) do update set ever_connected = true, misses = 0, updated_at = private.pb_now();
    perform private.pb_start(new.lead_id, 'visit_fixed', 1, new.scheduled_at);
  elsif tg_op = 'UPDATE' and new.status = 'done' and old.status is distinct from 'done' then
    perform private.pb_stage_forward(new.lead_id, 'Site Visit Done');
    perform private.pb_start(new.lead_id, 'visit_done', 1, private.pb_now());
  elsif tg_op = 'UPDATE' and new.status = 'no_show' and old.status is distinct from 'no_show' then
    perform private.pb_start(new.lead_id, 'visit_noshow', 1, private.pb_now());
  end if;
  return null;
end $$;
drop trigger if exists pb_site_visits_after on site_visits;
create trigger pb_site_visits_after after insert or update on site_visits for each row execute function public.pb_site_visits_after();

-- Marking a playbook task done moves the lead to the next step (sending a kit, a thank-you, a confirmation...).
create or replace function public.pb_tasks_after_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare pl lead_plans;
begin
  if coalesce(current_setting('app.playbook_write', true), '') = '1' then return null; end if;
  if new.auto and new.status = 'done' and old.status = 'open' and new.lead_id is not null and private.pb_enabled() then
    select * into pl from lead_plans where lead_id = new.lead_id;
    if pl.status = 'active' and pl.situation = new.plan_situation and pl.step = new.plan_step then
      perform private.pb_start(new.lead_id, pl.situation, pl.step + 1, pl.anchor_at);
    end if;
  end if;
  return null;
end $$;
drop trigger if exists pb_tasks_after_update on tasks;
create trigger pb_tasks_after_update after update of status on tasks for each row execute function public.pb_tasks_after_update();

-- Older app versions still save the after-call result as a call activity with a picklist outcome. Map those onto codes
-- so the playbooks work before everyone has the new app.
create or replace function public.pb_activities_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_code text; v_call uuid;
begin
  if new.type <> 'call' or coalesce(current_setting('app.pb_skip_activity', true), '') = '1' or new.outcome is null then
    return null;
  end if;
  v_code := case lower(btrim(new.outcome))
    when 'no answer' then 'NP' when 'not picked' then 'NP' when 'busy' then 'BUSY' when 'switched off' then 'OFF'
    when 'wrong number' then 'BADNO' when 'connected, call later' then 'THINKING'
    when 'connected, interested' then 'THINKING' when 'connected, not interested' then 'NOT_INT' end;
  if v_code is null then return null; end if;
  select id into v_call from calls
   where lead_id = new.lead_id and agent_id = new.created_by and outcome_code is null and started_at > private.pb_now() - interval '3 hours'
   order by started_at desc limit 1;
  if v_call is not null then
    update calls set outcome_code = v_code, outcome_at = private.pb_now(), outcome_by = new.created_by,
                     outcome = coalesce(outcome, new.outcome), notes = coalesce(notes, new.notes)
     where id = v_call;
  end if;
  perform private.pb_stage_forward(new.lead_id, (select stage_on from outcome_codes where code = v_code));
  perform private.pb_outcome(new.lead_id, v_code, null, null);
  return null;
end $$;
drop trigger if exists pb_activities_after_insert on activities;
create trigger pb_activities_after_insert after insert on activities for each row execute function public.pb_activities_after_insert();

-- ================================================================ existing functions, adjusted
-- Playbook tasks do not send "new task" alerts (the reminder before they are due is enough) and do not count as
-- touching the lead until the agent actually completes one.
create or replace function public.tasks_after_write() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.auto then
    if tg_op = 'UPDATE' and new.status = 'done' and old.status is distinct from 'done' and new.lead_id is not null then
      update leads set last_activity_at = greatest(last_activity_at, now()) where id = new.lead_id;
    end if;
    return null;
  end if;
  if new.assigned_to is distinct from auth.uid()
     and (tg_op = 'INSERT' or new.assigned_to is distinct from old.assigned_to) then
    perform public.notify(new.assigned_to, 'task_assigned', 'New task: ' || new.title,
      coalesce(public.lead_label(new.lead_id), ''), new.lead_id, new.id);
  end if;
  if new.lead_id is not null then
    update leads set last_activity_at = greatest(last_activity_at, now()) where id = new.lead_id;
  end if;
  return null;
end $$;

-- Same as 0003, except automatic follow-ups are reminded through their task only (no double alert).
create or replace function public.queue_reminders() returns int
language plpgsql security definer set search_path = public as $$
declare s jsonb; r record; n int := 0;
begin
  select value into s from app_settings where key = 'reminders';
  for r in
    select l.id, l.assigned_to, l.next_followup_at, l.next_followup_note
      from leads l join stages st on st.id = l.stage_id and st.kind = 'open'
     where l.assigned_to is not null and l.followup_reminded_at is null
       and l.followup_source is distinct from 'playbook'
       and l.next_followup_at between now() - interval '5 minutes'
                                  and now() + make_interval(mins => coalesce((s ->> 'followup_minutes')::int, 15))
     for update of l skip locked
  loop
    perform public.notify(r.assigned_to, 'followup_due',
      'Follow-up at ' || to_char(r.next_followup_at at time zone 'Asia/Kolkata', 'HH12:MI am'),
      public.lead_label(r.id) || coalesce(' · ' || r.next_followup_note, ''), r.id);
    update leads set followup_reminded_at = now() where id = r.id;
    n := n + 1;
  end loop;
  for r in
    select t.id, t.assigned_to, t.title, t.due_at, t.lead_id from tasks t
     where t.status = 'open' and t.reminded_at is null and t.due_at is not null
       and t.due_at between now() - interval '5 minutes'
                        and now() + make_interval(mins => coalesce((s ->> 'task_minutes')::int, 30))
     for update of t skip locked
  loop
    perform public.notify(r.assigned_to, 'task_due',
      'Task due at ' || to_char(r.due_at at time zone 'Asia/Kolkata', 'HH12:MI am') || ': ' || r.title,
      coalesce(public.lead_label(r.lead_id), ''), r.lead_id, r.id);
    update tasks set reminded_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- Same as 0025, except an automatic follow-up does not protect a lead from idle rotation: only a date an agent set does.
create or replace function private.idle_candidates(s jsonb) returns table(lead_id uuid, assigned_to uuid, reason text, last_touch timestamptz)
language sql stable security definer set search_path = public as $$
  with ytt as (select id from stages where lower(name) = 'yet to talk' limit 1),
  base as (
    select l.id, l.assigned_to, l.stage_id, l.next_followup_at, l.followup_source,
           greatest(coalesce(l.stage_changed_at, l.created_at), coalesce(l.assigned_at, l.created_at)) as in_stage_since,
           greatest(l.created_at, coalesce(l.last_activity_at, l.created_at), coalesce(l.stage_changed_at, l.created_at),
                    coalesce(l.assigned_at, l.created_at),
                    coalesce((select max(n.created_at) from lead_notes n where n.lead_id = l.id), l.created_at),
                    coalesce((select max(v.updated_at) from site_visits v where v.lead_id = l.id), l.created_at)) as touched
      from leads l join stages st on st.id = l.stage_id and st.kind = 'open'
      join profiles p on p.id = l.assigned_to and p.active
     where l.pool_rule_id is null and l.idle_rotations < coalesce((s ->> 'idle_max')::int, 10)
  )
  select b.id, b.assigned_to,
         case when b.stage_id = (select id from ytt) and b.in_stage_since < now() - make_interval(days => coalesce((s ->> 'ytt_days')::int, 5))
              then 'rotation_ytt' else 'rotation_idle' end,
         b.touched
    from base b
   where (b.stage_id = (select id from ytt) and b.in_stage_since < now() - make_interval(days => coalesce((s ->> 'ytt_days')::int, 5)))
      or (b.touched < now() - make_interval(days => coalesce((s ->> 'idle_days')::int, 15))
          and not coalesce(b.followup_source is distinct from 'playbook'
                           and b.next_followup_at >= now()
                           and b.next_followup_at < now() + make_interval(days => coalesce((s ->> 'followup_grace_days')::int, 15)), false))
$$;

-- ================================================================ the minute job: escalations and missing outcomes
create or replace function public.run_playbooks() returns int
language plpgsql security definer set search_path = public as $$
declare
  s jsonb := private.pb_settings(); r record; n int := 0;
  v_agent_min int := coalesce((s ->> 'overdue_agent_minutes')::int, 120);
  v_mgr_min int := coalesce((s ->> 'overdue_manager_minutes')::int, 1440);
  v_mgr_pri int := coalesce((s ->> 'overdue_manager_minutes_priority')::int, 240);
  v_nag int := coalesce((s ->> 'outcome_nag_minutes')::int, 30);
  v_nag_mgr int := coalesce((s ->> 'outcome_manager_hours')::int, 24);
  v_since timestamptz := coalesce((s ->> 'since')::timestamptz, '-infinity');
  v_svd int := (select position from stages where name = 'Site Visit Done');
begin
  if coalesce((s ->> 'enabled')::boolean, false) then
    -- overdue: first the person it is assigned to
    for r in
      select t.id, t.assigned_to, t.title, t.lead_id from tasks t
       where t.auto and t.status = 'open' and t.escalation_level = 0
         and t.due_at < private.pb_now() - make_interval(mins => v_agent_min)
       for update of t skip locked
    loop
      perform public.notify(r.assigned_to, 'task_overdue', 'Overdue: ' || r.title, coalesce(public.lead_label(r.lead_id), ''), r.lead_id, r.id);
      update tasks set escalation_level = 1 where id = r.id;
      n := n + 1;
    end loop;
    -- then their team leader: sooner for hot leads, visited or negotiating leads, and steps with their own limit
    for r in
      select t.id, t.assigned_to, t.title, t.lead_id, p.manager_id, pr.full_name from tasks t
        join profiles pr on pr.id = t.assigned_to
        left join profiles p on p.id = t.assigned_to
        left join leads l on l.id = t.lead_id
        left join stages st on st.id = l.stage_id
        left join playbook_steps ps on ps.situation = t.plan_situation and ps.step = t.plan_step
       where t.auto and t.status = 'open' and t.escalation_level = 1 and p.manager_id is not null
         and t.due_at < private.pb_now() - make_interval(mins => coalesce(ps.escalate_minutes,
               case when l.temperature = 'hot' or st.position >= v_svd then v_mgr_pri else v_mgr_min end))
       for update of t skip locked
    loop
      perform public.notify(r.manager_id, 'task_overdue_team', r.full_name || ' is overdue: ' || r.title,
                            coalesce(public.lead_label(r.lead_id), ''), r.lead_id);
      update tasks set escalation_level = 2 where id = r.id;
      n := n + 1;
    end loop;
  end if;

  if coalesce((s ->> 'outcome_nags')::boolean, true) then
    -- calls with no outcome: tell the agent once
    for r in
      select c.agent_id, count(*) cnt, array_agg(c.id) ids from calls c
       where c.outcome_code is null and c.lead_id is not null and c.agent_id is not null and c.outcome_nag = 0
         and c.provider is distinct from 'cratio'
         and c.started_at < private.pb_now() - make_interval(mins => v_nag)
         and c.started_at > greatest(private.pb_now() - interval '48 hours', v_since)
       group by c.agent_id
    loop
      perform public.notify(r.agent_id, 'outcome_missing',
        r.cnt || case when r.cnt = 1 then ' call needs' else ' calls need' end || ' an outcome',
        'Open the app and pick what happened on each call.', null);
      update calls set outcome_nag = 1 where id = any(r.ids);
      n := n + 1;
    end loop;
    -- still nothing after a day: tell their team leader
    for r in
      select c.agent_id, p.manager_id, p.full_name, count(*) cnt, array_agg(c.id) ids from calls c
        join profiles p on p.id = c.agent_id
       where c.outcome_code is null and c.lead_id is not null and c.outcome_nag = 1 and p.manager_id is not null
         and c.started_at < private.pb_now() - make_interval(hours => v_nag_mgr)
         and c.started_at > greatest(private.pb_now() - interval '72 hours', v_since)
       group by c.agent_id, p.manager_id, p.full_name
    loop
      perform public.notify(r.manager_id, 'outcome_missing_team',
        r.full_name || ' has ' || r.cnt || case when r.cnt = 1 then ' call' else ' calls' end || ' with no outcome',
        'Calls from the last day with nothing recorded.', null);
      update calls set outcome_nag = 2 where id = any(r.ids);
      n := n + 1;
    end loop;
  end if;
  return n;
end $$;

-- ================================================================ WhatsApp messages for each step
-- The agent sends these from their own WhatsApp (the app opens the chat with the text filled in). Square brackets mark
-- what the agent attaches or adds; {{...}} is filled in from the lead. Admins can edit the wording in message_templates.
alter table playbook_steps add column if not exists template_name text;

insert into message_templates(channel, name, body)
select 'whatsapp', x.name, x.body from (values
  ('Missed call (first)',
   'Hi {{name}}, this is {{agent}} from Relive Solutions. You enquired about {{project}} and I tried calling you just now. When is a good time to talk? You can also reply here with any questions.'),
  ('Missed call (several)',
   'Hi {{name}}, I have tried reaching you a few times about {{project}}. If you are busy, just reply with a convenient time. If your plans have changed, tell me and I will not disturb you. {{agent}}, Relive Solutions, {{agent_phone}}'),
  ('Project details',
   'Hi {{name}}, as discussed, here are the details of {{project}}: [brochure] [walkthrough video] [price list]. Location: {{location_link}}. Have a look and tell me what you think. I can arrange a site visit at a time that suits you. {{agent}}, Relive Solutions'),
  ('Another option',
   'Hi {{name}}, based on what you told me, there is another project I think fits you better: [project name, one line on why]. Shall I send you its details? {{agent}}'),
  ('Welcome back',
   'Hi {{name}}, hope your trip went well! You mentioned you would be back by {{back_date}}. Shall we plan the {{project}} site visit this weekend? I can arrange a pickup. {{agent}}, Relive Solutions'),
  ('Family pack',
   'Hi {{name}}, here is a short summary of {{project}} you can share with your family: amenities, nearby schools and hospitals, and the payment plan. [family pack] I would be happy to arrange a visit for everyone together this weekend. {{agent}}'),
  ('Loan help',
   'Hi {{name}}, checking in on your home loan. If it helps, our partner banks can do a quick eligibility check at no cost. Shall I share the details? {{agent}}, Relive Solutions'),
  ('Budget options',
   'Hi {{name}}, based on your budget, here are a couple of options that could suit you better: [option 1, price] [option 2, price]. Shall I send full details of either? {{agent}}'),
  ('Event location',
   'Good morning {{name}}! Looking forward to seeing you at the property event today, {{event_time}}. Location: {{location_link}}. Call me on {{agent_phone}} when you reach. {{agent}}, Relive Solutions'),
  ('Something new',
   'Hi {{name}}, a quick update on {{project}}: [new offer / price change / construction progress]. Thought you would want to know. Would you like to visit this weekend? {{agent}}'),
  ('Monthly check-in',
   'Hi {{name}}, {{agent}} here from Relive Solutions. Are you still looking for a property? We have some new options in Lucknow that may suit you. Happy to share details whenever you are ready.'),
  ('Visit confirmation',
   'Hi {{name}}, confirming your visit to {{project}} on {{visit_time}}. How many people are coming, and would you like a pickup? {{agent}}, Relive Solutions, {{agent_phone}}'),
  ('Visit location',
   'Hi {{name}}, see you today at {{visit_clock}} at {{project}}. Location: {{location_link}}. Call me on {{agent_phone}} if you need directions. {{agent}}'),
  ('Visit reschedule',
   'Hi {{name}}, we missed you at {{project}} today. No problem at all! When would suit you to reschedule? A weekday evening or the weekend both work. {{agent}}'),
  ('Visit thank-you',
   'Thank you for visiting {{project}} today, {{name}}! It was great showing you around. I will send the cost sheet for the unit you liked shortly. Message me any time with questions. {{agent}}'),
  ('Cost sheet',
   'Hi {{name}}, as promised, here is the cost sheet for the unit you liked at {{project}}: [cost sheet]. It includes the payment plan and all charges. Can we go through it on a quick call today? {{agent}}')
) as x(name, body)
where not exists (select 1 from message_templates m where m.name = x.name and m.channel = 'whatsapp');

update playbook_steps ps set template_name = x.t from (values
  ('new_lead', 1, 'First contact'),
  ('no_answer_new', 1, 'Missed call (first)'), ('no_answer_new', 7, 'Missed call (several)'),
  ('no_answer', 3, 'Missed call (several)'),
  ('wants_details', 1, 'Project details'), ('wants_details', 3, 'Another option'),
  ('away', 1, 'Welcome back'),
  ('family', 2, 'Family pack'),
  ('finance', 1, 'Loan help'),
  ('price', 1, 'Budget options'), ('mismatch', 1, 'Budget options'),
  ('event', 2, 'Event location'),
  ('thinking', 1, 'Something new'), ('thinking', 2, 'Something new'), ('thinking', 3, 'Something new'), ('thinking', 4, 'Something new'),
  ('nurture', 1, 'Monthly check-in'), ('nurture', 2, 'Monthly check-in'), ('nurture', 3, 'Monthly check-in'),
  ('visit_fixed', 1, 'Visit confirmation'), ('visit_fixed', 2, 'Visit location'),
  ('visit_noshow', 1, 'Visit reschedule'),
  ('visit_done', 1, 'Visit thank-you'), ('visit_done', 2, 'Cost sheet'),
  ('visit_done', 5, 'Something new'), ('visit_done', 6, 'Something new'), ('visit_done', 7, 'Something new'), ('visit_done', 8, 'Something new')
) as x(sit, st, t)
where ps.situation = x.sit and ps.step = x.st and ps.template_name is null;

-- Fills a template in for a lead. Anything the CRM does not know yet stays as a bracketed note for the agent.
create or replace function private.pb_fill(p_body text, p_lead uuid, p_agent uuid default null)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  v_name text; v_project text; v_agent text; v_agent_phone text; v_visit timestamptz; v_anchor timestamptz; v_sit text; t text := p_body;
begin
  select coalesce(nullif(split_part(btrim(pe.full_name), ' ', 1), ''), 'there'), pr.name,
         coalesce(a.full_name, o.full_name), coalesce(a.phone, o.phone)
    into v_name, v_project, v_agent, v_agent_phone
    from leads l join people pe on pe.id = l.person_id
    left join projects pr on pr.id = l.project_id
    left join profiles o on o.id = l.assigned_to
    left join profiles a on a.id = p_agent
   where l.id = p_lead;
  select scheduled_at into v_visit from site_visits where lead_id = p_lead and status = 'planned' order by scheduled_at limit 1;
  select anchor_at, situation into v_anchor, v_sit from lead_plans where lead_id = p_lead;
  t := replace(t, '{{name}}', v_name);
  t := replace(t, '{{project}}', coalesce(v_project, 'the project'));
  t := replace(t, '{{agent}}', coalesce(v_agent, 'Relive Solutions'));
  t := replace(t, '{{agent_phone}}', coalesce(v_agent_phone, '[your number]'));
  t := replace(t, '{{visit_time}}', coalesce(to_char(v_visit at time zone 'Asia/Kolkata', 'Dy DD Mon, FMHH12:MI am'), '[visit time]'));
  t := replace(t, '{{visit_clock}}', coalesce(to_char(v_visit at time zone 'Asia/Kolkata', 'FMHH12:MI am'), '[visit time]'));
  t := replace(t, '{{back_date}}', coalesce(case when v_sit = 'away' then to_char(v_anchor at time zone 'Asia/Kolkata', 'FMDD Mon') end, '[date]'));
  t := replace(t, '{{event_time}}', coalesce(case when v_sit = 'event' then to_char(v_anchor at time zone 'Asia/Kolkata', 'FMHH12:MI am') end, '[time]'));
  t := replace(t, '{{location_link}}', '[location link]');
  return t;
end $$;

-- The message for a playbook task, filled in, plus the number to send it to. The app opens WhatsApp with it.
create or replace function public.task_message(p_task uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t tasks; v_tpl text; v_body text; v_phone text;
begin
  select * into t from tasks where id = p_task;
  if not found or t.lead_id is null or not public.can_see_lead_id(t.lead_id) then
    raise exception 'task not found' using errcode = '42501';
  end if;
  select ps.template_name into v_tpl from playbook_steps ps where ps.situation = t.plan_situation and ps.step = t.plan_step;
  if v_tpl is null then return null; end if;
  select body into v_body from message_templates where name = v_tpl and channel = 'whatsapp' and active order by created_at limit 1;
  if v_body is null then return null; end if;
  select pe.phone_e164 into v_phone from leads l join people pe on pe.id = l.person_id where l.id = t.lead_id;
  return jsonb_build_object('template', v_tpl, 'text', private.pb_fill(v_body, t.lead_id, t.assigned_to), 'phone', v_phone);
end $$;

-- ================================================================ access
alter table playbooks enable row level security;
alter table playbook_steps enable row level security;
alter table outcome_codes enable row level security;
alter table lead_plans enable row level security;

drop policy if exists playbooks_read on playbooks;
create policy playbooks_read on playbooks for select to authenticated using (public.app_current_role() is not null);
drop policy if exists playbooks_admin_write on playbooks;
create policy playbooks_admin_write on playbooks for all to authenticated
  using (public.app_current_role() = 'admin') with check (public.app_current_role() = 'admin');

drop policy if exists playbook_steps_read on playbook_steps;
create policy playbook_steps_read on playbook_steps for select to authenticated using (public.app_current_role() is not null);
drop policy if exists playbook_steps_admin_write on playbook_steps;
create policy playbook_steps_admin_write on playbook_steps for all to authenticated
  using (public.app_current_role() = 'admin') with check (public.app_current_role() = 'admin');

drop policy if exists outcome_codes_read on outcome_codes;
create policy outcome_codes_read on outcome_codes for select to authenticated using (public.app_current_role() is not null);
drop policy if exists outcome_codes_admin_write on outcome_codes;
create policy outcome_codes_admin_write on outcome_codes for all to authenticated
  using (public.app_current_role() = 'admin') with check (public.app_current_role() = 'admin');

drop policy if exists lead_plans_read on lead_plans;
create policy lead_plans_read on lead_plans for select to authenticated using (public.can_see_lead_id(lead_id));

grant select on playbooks, playbook_steps, outcome_codes, lead_plans to authenticated;
grant insert, update, delete on playbooks, playbook_steps, outcome_codes to authenticated;

revoke all on function public.record_outcome(jsonb), public.record_visit_outcome(jsonb), public.pending_outcomes(),
                       public.my_queue(uuid), public.task_message(uuid) from public, anon;
revoke all on function public.run_playbooks() from public, anon, authenticated;
grant execute on function public.record_outcome(jsonb), public.record_visit_outcome(jsonb), public.pending_outcomes(),
                          public.my_queue(uuid), public.task_message(uuid) to authenticated;
grant execute on function public.run_playbooks() to service_role;
revoke all on function private.pb_now(), private.pb_fill(text, uuid, uuid), private.pb_settings(), private.pb_enabled(), private.pb_due(timestamptz, interval, time, boolean),
                       private.pb_set_followup(uuid, timestamptz, text), private.pb_cancel_tasks(uuid),
                       private.pb_close(uuid, text, text), private.pb_start(uuid, text, int, timestamptz, timestamptz),
                       private.pb_stage_forward(uuid, text), private.pb_outcome(uuid, text, timestamptz, timestamptz)
  from public, anon, authenticated;
