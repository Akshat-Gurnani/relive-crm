-- Relive CRM 0028: simpler lead status for leads that arrive after switch-on (claude/lead-status-model.md).
--
-- Decisions (17 Nov 2026): Yet To Talk and Follow-up stay; existing leads are left as they are; a lead is Qualified
-- once any one of budget, property type or location is known; agents may move a lead forward by hand, but each
-- stage needs its proof, and only admins move a lead backwards (option C).
--
-- Stage meanings for new leads:
--   New                   just arrived, nobody has tried yet
--   Yet To Talk           we tried but have not reached them (first unanswered call)
--   Follow-up             we have spoken, budget / type / location not known yet (first connected call)
--   Qualified             at least one of budget, property type or location is known
--   Site Visit Scheduled  a visit is planned
--   Site Visit Done       a visit happened
--   Negotiation           a unit is shortlisted or a cost sheet shared
--   Booked / Lost         set by hand; Lost needs a reason
--
-- Switch: app_settings 'status_model' {enabled, since}. Off by default. When on, every lead created from then on is
-- marked status_v2 and follows these rules; older leads are never touched.

insert into app_settings(key, value) values ('status_model', jsonb_build_object('enabled', false, 'since', null))
on conflict (key) do nothing;

-- ---------------------------------------------------------------- the Qualified stage
do $$
declare v_fu int; v_new int;
begin
  if not exists (select 1 from stages where name = 'Qualified') then
    select position into v_fu from stages where name = 'Follow-up';
    -- a fresh database gets its stages from seed.sql (which includes Qualified); an existing one gets it here
    if v_fu is not null then
      update stages set position = position + 1 where position > v_fu;
      insert into stages(name, kind, position) values ('Qualified', 'open', v_fu + 1);
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------- per-lead flag and the Negotiation proof
alter table leads add column if not exists status_v2 boolean not null default false;
alter table leads add column if not exists shortlisted_unit text;   -- the unit or cost sheet that puts a lead in Negotiation
create index if not exists leads_status_v2_idx on leads(created_at) where status_v2;

create or replace function private.sm_enabled() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select (value ->> 'enabled')::boolean from app_settings where key = 'status_model'), false)
$$;

-- ---------------------------------------------------------------- new leads join the model
create or replace function public.sm_leads_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if private.sm_enabled() and new.legacy is null and new.import_ref is null then
    new.status_v2 := true;
  end if;
  return new;
end $$;
drop trigger if exists sm_leads_before_insert on leads;
create trigger sm_leads_before_insert before insert on leads for each row execute function public.sm_leads_before_insert();

-- ---------------------------------------------------------------- the checks (option C) and automatic Qualified
create or replace function private.sm_proof_missing(p_lead uuid, p_stage text, n leads) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if p_stage = 'Qualified' and n.budget_band is null and n.property_type is null and n.location_pref is null then
    return 'To mark this lead Qualified, fill in at least one of budget, property type or location.';
  elsif p_stage = 'Site Visit Scheduled'
        and not exists (select 1 from site_visits where lead_id = p_lead and status in ('planned', 'done')) then
    return 'To move to Site Visit Scheduled, plan the visit with its date and time first.';
  elsif p_stage = 'Site Visit Done' and not exists (select 1 from site_visits where lead_id = p_lead and status = 'done') then
    return 'To move to Site Visit Done, record the visit outcome first.';
  elsif p_stage = 'Negotiation' and coalesce(btrim(n.shortlisted_unit), '') = '' then
    return 'To move to Negotiation, note the unit shortlisted or the cost sheet shared.';
  end if;
  return null;
end $$;

create or replace function public.sm_leads_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  o stages; t stages; v_q stages; v_fu int; v_msg text;
begin
  if not old.status_v2 then return new; end if;
  select * into v_q from stages where name = 'Qualified';
  select position into v_fu from stages where name = 'Follow-up';

  select * into o from stages where id = old.stage_id;
  select * into t from stages where id = new.stage_id;

  -- a move back between open stages: only an admin, and the admin's choice is kept (no automatic lift afterwards)
  if new.stage_id is distinct from old.stage_id and t.kind = 'open' and o.kind = 'open' and t.position < o.position then
    if auth.uid() is not null and public.app_current_role() is distinct from 'admin' then
      raise exception 'Only an admin can move a lead back from % to %.', o.name, t.name using errcode = '42501';
    end if;
    return new;
  end if;

  -- once spoken to (Follow-up or later, still open), knowing one of the three fields makes the lead Qualified
  if t.kind = 'open' and t.position >= v_fu and t.position < v_q.position
     and (new.budget_band is not null or new.property_type is not null or new.location_pref is not null) then
    new.stage_id := v_q.id;
    t := v_q;
  end if;

  if new.stage_id is distinct from old.stage_id and t.kind = 'open' and t.position > coalesce(o.position, 0) then
    v_msg := private.sm_proof_missing(new.id, t.name, new);
    if v_msg is not null then raise exception '%', v_msg using errcode = '22023'; end if;
  end if;
  return new;
end $$;
-- runs after the other before-update triggers (name order), so it sees the final values
drop trigger if exists zz_sm_leads_before_update on leads;
create trigger zz_sm_leads_before_update before update on leads for each row execute function public.sm_leads_before_update();

-- ---------------------------------------------------------------- automatic moves from outcomes
-- First unanswered call on a new lead: New -> Yet To Talk. (Connected calls already move to Follow-up through the
-- outcome codes, and the trigger above then lifts the lead to Qualified when a field is known.)
create or replace function public.sm_after_outcome() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_v2 boolean; v_stage text; v_miss boolean;
begin
  if new.lead_id is null or new.outcome_code is null or new.outcome_code is not distinct from old.outcome_code then return null; end if;
  select l.status_v2, s.name into v_v2, v_stage from leads l join stages s on s.id = l.stage_id where l.id = new.lead_id;
  select miss into v_miss from outcome_codes where code = new.outcome_code;
  if v_v2 and v_miss and v_stage = 'New' then
    update leads set stage_id = (select id from stages where name = 'Yet To Talk') where id = new.lead_id;
  end if;
  return null;
end $$;
drop trigger if exists sm_calls_after_outcome on calls;
create trigger sm_calls_after_outcome after update of outcome_code on calls for each row execute function public.sm_after_outcome();

-- Outcomes recorded without a synced call (iPhone, web) are kept as call activities; handle the same move there.
create or replace function public.sm_activities_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_v2 boolean; v_stage text;
begin
  if new.type <> 'call' then return null; end if;
  select l.status_v2, s.name into v_v2, v_stage from leads l join stages s on s.id = l.stage_id where l.id = new.lead_id;
  if v_v2 and v_stage = 'New' and exists (select 1 from outcome_codes where label = new.outcome and miss) then
    update leads set stage_id = (select id from stages where name = 'Yet To Talk') where id = new.lead_id;
  end if;
  return null;
end $$;
drop trigger if exists sm_activities_after_insert on activities;
create trigger sm_activities_after_insert after insert on activities for each row execute function public.sm_activities_after_insert();

-- ---------------------------------------------------------------- one status line per lead
-- Heat and health are worked out, never set by hand. Fit counts how many of the five qualification answers are known.
create or replace view lead_status with (security_invoker = true) as
select
  l.id as lead_id,
  l.status_v2,
  s.name as stage,
  s.kind as stage_kind,
  pb.label as situation,
  lp.status as plan_status,
  t.title as next_title,
  t.due_at as next_due,
  t.assigned_to as next_for,
  oc.label as last_outcome,
  lp.last_outcome_at,
  ((l.budget_band is not null)::int + (l.property_type is not null)::int + (l.location_pref is not null)::int
   + (l.purpose is not null)::int + (l.timeline is not null)::int) as fit_known,
  case
    when s.kind <> 'open' then null
    when s.name in ('Site Visit Scheduled', 'Site Visit Done', 'Negotiation') then 'hot'
    when lp.status = 'active' and lp.situation in ('call_at', 'event', 'visit_fixed') and lp.anchor_at < now() + interval '7 days' then 'hot'
    when lp.ever_connected and lp.status = 'active' and lp.situation not in ('nurture', 'no_answer') then 'warm'
    else 'cold'
  end as heat,
  case
    when s.kind <> 'open' then null
    when exists (select 1 from calls c where c.lead_id = l.id and c.outcome_code is null and c.provider is distinct from 'cratio'
                  and c.started_at > now() - interval '48 hours' and c.started_at < now() - interval '30 minutes') then 'waiting_outcome'
    when t.id is null and l.next_followup_at is null then 'no_next_step'
    when coalesce(t.due_at, l.next_followup_at) < now() then 'overdue'
    else 'on_track'
  end as health
from leads l
join stages s on s.id = l.stage_id
left join lead_plans lp on lp.lead_id = l.id
left join playbooks pb on pb.situation = lp.situation and lp.status = 'active'
left join outcome_codes oc on oc.code = lp.last_code
left join lateral (select id, title, due_at, assigned_to from tasks where lead_id = l.id and auto and status = 'open' order by due_at limit 1) t on true;
grant select on lead_status to authenticated;

-- ---------------------------------------------------------------- reports for leads on the new model
-- Funnel: how many leads ever reached each stage (from stage history), for leads created in the window.
create or replace function public.status_funnel(p_from timestamptz default null, p_to timestamptz default null)
returns table(stage text, stage_position int, reached bigint)
language sql stable security invoker set search_path = public as $$
  with base as (
    select l.id from leads l
     where l.status_v2
       and l.created_at >= coalesce(p_from, (select (value ->> 'since')::timestamptz from app_settings where key = 'status_model'), '-infinity')
       and l.created_at < coalesce(p_to, 'infinity')
  ),
  reached as (
    select b.id, s.position from base b join leads l on l.id = b.id join stages s on s.id = l.stage_id
    union
    select h.lead_id, s.position from lead_stage_history h join base b on b.id = h.lead_id join stages s on s.id = h.to_stage_id
  )
  select s.name, s.position,
         (select count(distinct r.id) from reached r where r.position >= s.position
            and (s.kind = 'open' or exists (select 1 from leads l2 where l2.id = r.id and l2.stage_id = s.id)))
    from stages s where s.kind in ('open', 'won') order by s.position
$$;

-- Pipeline health per owner for open leads on the new model.
create or replace function public.status_health()
returns table(owner uuid, open_leads bigint, on_track bigint, overdue bigint, waiting_outcome bigint, no_next_step bigint,
              hot bigint, warm bigint, cold bigint, avg_fit numeric)
language sql stable security invoker set search_path = public as $$
  select l.assigned_to, count(*),
         count(*) filter (where ls.health = 'on_track'), count(*) filter (where ls.health = 'overdue'),
         count(*) filter (where ls.health = 'waiting_outcome'), count(*) filter (where ls.health = 'no_next_step'),
         count(*) filter (where ls.heat = 'hot'), count(*) filter (where ls.heat = 'warm'), count(*) filter (where ls.heat = 'cold'),
         round(avg(ls.fit_known), 1)
    from lead_status ls join leads l on l.id = ls.lead_id
   where ls.status_v2 and ls.stage_kind = 'open'
   group by l.assigned_to
$$;

-- Why leads are stuck: open new-model leads by playbook situation.
create or replace function public.status_situations()
returns table(situation text, leads bigint)
language sql stable security invoker set search_path = public as $$
  select coalesce(ls.situation, 'No plan'), count(*) from lead_status ls
   where ls.status_v2 and ls.stage_kind = 'open' group by 1 order by 2 desc
$$;

revoke all on function public.status_funnel(timestamptz, timestamptz), public.status_health(), public.status_situations() from public, anon;
grant execute on function public.status_funnel(timestamptz, timestamptz), public.status_health(), public.status_situations() to authenticated;
revoke all on function private.sm_enabled(), private.sm_proof_missing(uuid, text, leads) from public, anon, authenticated;
