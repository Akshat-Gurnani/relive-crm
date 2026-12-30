\set ON_ERROR_STOP on
-- 0030: tap-to-record. Uses helpers and fixtures from the earlier tests.
reset role; select as_user(null);
insert into people(id, phone_e164, full_name) values ('d0300000-0000-0000-0000-000000000001', '+917630000001', 'Tap One');
insert into leads(id, person_id, stage_id, assigned_to) values ('e0300000-0000-0000-0000-000000000001', 'd0300000-0000-0000-0000-000000000001',
  (select id from stages where name = 'New'), '11111111-0000-0000-0000-000000000003');
set role authenticated; select as_user('11111111-0000-0000-0000-000000000003');
select start_call_attempt('a0300000-0000-0000-0000-000000000001', 'e0300000-0000-0000-0000-000000000001', 'ios');
select start_call_attempt('a0300000-0000-0000-0000-000000000001', 'e0300000-0000-0000-0000-000000000001', 'ios');
select t_eq('tap: saved once, waiting for an answer', (select count(*) from call_attempts where resolved_at is null and lead_id = 'e0300000-0000-0000-0000-000000000001'), 1::bigint);
select finish_call_attempt('a0300000-0000-0000-0000-000000000001', 'connected', 95);
select finish_call_attempt('a0300000-0000-0000-0000-000000000001', 'connected', 95);
select t_eq('tap: one call logged', (select count(*) from calls where lead_id = 'e0300000-0000-0000-0000-000000000001'), 1::bigint);
select t_eq('tap: estimate is not talk time', (select duration_seconds from calls where lead_id = 'e0300000-0000-0000-0000-000000000001'), 0);
select t_eq('tap: estimate kept apart', (select away_seconds from call_attempts where id = 'a0300000-0000-0000-0000-000000000001'), 95);
select log_call(jsonb_build_object('phone', '+917630000001', 'direction', 'outgoing', 'duration_seconds', 61, 'provider', 'android', 'device_call_id', 'dev:1', 'started_at', now()));
select t_eq('phone log fills the same call', (select count(*) from calls where lead_id = 'e0300000-0000-0000-0000-000000000001'), 1::bigint);
select t_eq('phone log gives real duration', (select measured_seconds from call_attempts where id = 'a0300000-0000-0000-0000-000000000001'), 61);
select start_call_attempt('a0300000-0000-0000-0000-000000000002', 'e0300000-0000-0000-0000-000000000001', 'android_app');
select log_call(jsonb_build_object('phone', '+917630000001', 'direction', 'outgoing', 'duration_seconds', 30, 'provider', 'android', 'device_call_id', 'dev:2', 'started_at', now()));
select t_true('phone log alone settles the tap', (select resolved_at is not null and measured_seconds = 30 and call_id is not null from call_attempts where id = 'a0300000-0000-0000-0000-000000000002'));
select start_call_attempt('a0300000-0000-0000-0000-000000000003', 'e0300000-0000-0000-0000-000000000001', 'ios');
select finish_call_attempt('a0300000-0000-0000-0000-000000000003', 'not_dialled');
select t_eq('did not call: no call added', (select count(*) from calls where lead_id = 'e0300000-0000-0000-0000-000000000001'), 2::bigint);
select as_user('11111111-0000-0000-0000-000000000005');
select t_eq('another team cannot see the taps', (select count(*) from call_attempts where lead_id = 'e0300000-0000-0000-0000-000000000001'), 0::bigint);
reset role; select as_user(null);
\echo ALL CALL ATTEMPT TESTS PASSED
