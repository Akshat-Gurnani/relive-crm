-- Every tap on Call is saved, then settled by what the agent says and, on the Android app, by the phone's call log.
create table if not exists call_attempts (
  id uuid primary key,
  lead_id uuid not null references leads(id) on delete cascade,
  agent_id uuid not null references profiles(id),
  phone_e164 text,
  platform text not null check (platform in ('ios', 'android_app', 'android_web', 'desktop')),
  tapped_at timestamptz not null default now(),
  agent_result text check (agent_result in ('connected', 'not_answered', 'not_dialled')),
  away_seconds int,          -- estimate: time between leaving the CRM and coming back
  measured_seconds int,      -- from the Android call log only
  call_id uuid references calls(id) on delete set null,
  resolved_at timestamptz
);
create index if not exists call_attempts_agent_idx on call_attempts(agent_id, tapped_at desc);
alter table call_attempts enable row level security;
drop policy if exists call_attempts_read on call_attempts;
create policy call_attempts_read on call_attempts for select to authenticated
  using (agent_id = auth.uid() or public.in_my_team(agent_id));
revoke all on call_attempts from public, anon, authenticated;
grant select on call_attempts to authenticated;

create or replace function public.start_call_attempt(p_id uuid, p_lead uuid, p_platform text, p_tapped_at timestamptz default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_role app_role := public.app_current_role(); l record;
begin
  if v_role is null or v_role not in ('admin', 'manager', 'agent') then
    raise exception 'not allowed to log calls' using errcode = '42501';
  end if;
  select le.id, le.assigned_to, le.project_id, le.pool_rule_id, pe.phone_e164 into l
    from leads le join people pe on pe.id = le.person_id where le.id = p_lead;
  if l.id is null or not (public.can_see_lead(l.assigned_to, l.project_id) or (l.assigned_to is null and public.in_lead_pool(l.pool_rule_id))) then
    raise exception 'lead not found' using errcode = '42501';
  end if;
  insert into call_attempts(id, lead_id, agent_id, phone_e164, platform, tapped_at)
  values (p_id, p_lead, auth.uid(), l.phone_e164, p_platform,
          greatest(now() - interval '1 day', least(now(), coalesce(p_tapped_at, now()))))
  on conflict (id) do nothing;
end $$;

-- The agent's answer. An away time is never written as talk time: calls logged here have duration 0.
create or replace function public.finish_call_attempt(p_id uuid, p_result text, p_away_seconds int default null,
  p_outcome text default null, p_notes text default null, p_followup timestamptz default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare a call_attempts; v jsonb; v_call uuid;
begin
  select * into a from call_attempts where id = p_id and agent_id = auth.uid() for update;
  if a.id is null then raise exception 'call not found' using errcode = '42501'; end if;
  if p_result not in ('connected', 'not_answered', 'not_dialled') then
    raise exception 'pick what happened on the call' using errcode = '22023';
  end if;
  v_call := a.call_id;
  if a.agent_result is null then
    if p_result <> 'not_dialled' and v_call is null then
      v := public.log_call(jsonb_build_object('lead_id', a.lead_id, 'direction', 'outgoing', 'duration_seconds', 0,
             'status', case when p_result = 'connected' then 'connected' else 'not_connected' end,
             'provider', 'tap', 'device_call_id', a.id::text, 'started_at', a.tapped_at, 'outcome', p_outcome, 'notes', p_notes));
      v_call := (v ->> 'call_id')::uuid;
    end if;
    update call_attempts set agent_result = p_result,
           away_seconds = case when p_away_seconds between 0 and 7200 then p_away_seconds end,
           call_id = v_call, resolved_at = coalesce(resolved_at, now())
     where id = p_id;
    if p_followup is not null and public.can_see_lead_id(a.lead_id) then
      update leads set next_followup_at = p_followup, next_followup_note = coalesce(p_notes, p_outcome, next_followup_note) where id = a.lead_id;
    end if;
  end if;
  return jsonb_build_object('call_id', v_call, 'lead_id', a.lead_id, 'measured_seconds', a.measured_seconds);
end $$;

-- Android call log arriving after the agent already answered: fill in the same call instead of adding a second one.
create or replace function public.calls_merge_attempt() returns trigger
language plpgsql security definer set search_path = public as $$
declare a call_attempts;
begin
  if new.provider is distinct from 'android' or new.direction <> 'outgoing' then return new; end if;
  select * into a from call_attempts
   where agent_id = new.agent_id and phone_e164 = new.phone_e164 and measured_seconds is null and call_id is not null
     and new.started_at between tapped_at - interval '1 minute' and tapped_at + interval '3 minutes'
   order by abs(extract(epoch from new.started_at - tapped_at)) limit 1 for update;
  if a.id is null then return new; end if;
  update calls set provider = 'android', provider_call_id = new.provider_call_id, device = new.device, raw = new.raw,
         started_at = new.started_at, ended_at = new.ended_at, duration_seconds = new.duration_seconds, status = new.status
   where id = a.call_id and provider = 'tap';
  if not found then return new; end if;
  update call_attempts set measured_seconds = new.duration_seconds where id = a.id;
  return null;
end $$;
drop trigger if exists calls_merge_attempt on calls;
create trigger calls_merge_attempt before insert on calls for each row execute function public.calls_merge_attempt();

create or replace function public.calls_match_attempt() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.provider is distinct from 'android' or new.direction <> 'outgoing' then return null; end if;
  update call_attempts set call_id = new.id, measured_seconds = new.duration_seconds, resolved_at = coalesce(resolved_at, now())
   where id = (select id from call_attempts
                where agent_id = new.agent_id and phone_e164 = new.phone_e164 and call_id is null
                  and new.started_at between tapped_at - interval '1 minute' and tapped_at + interval '3 minutes'
                order by abs(extract(epoch from new.started_at - tapped_at)) limit 1);
  return null;
end $$;
drop trigger if exists calls_match_attempt on calls;
create trigger calls_match_attempt after insert on calls for each row execute function public.calls_match_attempt();

revoke execute on function public.start_call_attempt(uuid, uuid, text, timestamptz),
  public.finish_call_attempt(uuid, text, int, text, text, timestamptz),
  public.calls_merge_attempt(), public.calls_match_attempt() from public, anon;
grant execute on function public.start_call_attempt(uuid, uuid, text, timestamptz),
  public.finish_call_attempt(uuid, text, int, text, text, timestamptz) to authenticated;
