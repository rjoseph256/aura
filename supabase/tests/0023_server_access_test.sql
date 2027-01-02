begin;
select plan(36);

insert into auth.users (instance_id, id, aud, role, email) values
  ('00000000-0000-0000-0000-000000000000','aaaaaaaa-0000-0000-0000-000000000001','authenticated','authenticated','host@test.dev'),
  ('00000000-0000-0000-0000-000000000000','bbbbbbbb-0000-0000-0000-000000000002','authenticated','authenticated','left@test.dev'),
  ('00000000-0000-0000-0000-000000000000','cccccccc-0000-0000-0000-000000000003','authenticated','authenticated','stays@test.dev');

create temp table ride (id uuid, code text);
grant select on ride to public;

-- Signs in as a user, or as nobody. Ends with the role that PostgREST would use.
create function pg_temp.sign_in(p_user uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    case when p_user is null then '{"role":"anon"}'
         else jsonb_build_object('sub', p_user, 'role', 'authenticated')::text end, true);
end; $$;

create function pg_temp.point(p_progress double precision, p_age interval default '0') returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'recorded_at', (now() - p_age)::text, 'lat', 1.0, 'lon', 2.0, 'progress_meters', p_progress));
$$;

-- A crew of three, all sharing. One of them leaves.
select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
insert into ride select id, join_code from public.create_ride('{}'::jsonb);
select public.record_track_points((select id from ride), pg_temp.point(10));
select pg_temp.sign_in('bbbbbbbb-0000-0000-0000-000000000002');
select public.join_ride((select code from ride));
select public.record_track_points((select id from ride), pg_temp.point(20));
select pg_temp.sign_in('cccccccc-0000-0000-0000-000000000003');
select public.join_ride((select code from ride));
select public.record_track_points((select id from ride), pg_temp.point(30, '5 s'));
select public.record_track_points((select id from ride), pg_temp.point(31));

select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
select is((select count(*) from public.ride_live_snapshot((select id from ride))), 3::bigint,
  'before anyone leaves, the snapshot has the whole crew');

select pg_temp.sign_in('bbbbbbbb-0000-0000-0000-000000000002');
select public.leave_ride((select id from ride));

-- 1. A rider who left is not handed out any more.
select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
select results_eq(
  $$select user_id, progress_meters from public.ride_live_snapshot((select id from ride)) order by user_id$$,
  $$values ('aaaaaaaa-0000-0000-0000-000000000001'::uuid, 10.0::double precision),
           ('cccccccc-0000-0000-0000-000000000003'::uuid, 31.0::double precision)$$,
  'the snapshot has the latest point of those still in the crew, and nobody else');

set local role authenticated;
select is((select count(*) from public.ride_track_points
           where user_id = 'bbbbbbbb-0000-0000-0000-000000000002'), 0::bigint,
  'the crew cannot read the points of a rider who left from the table either');
select is((select count(*) from public.ride_track_points
           where user_id = 'cccccccc-0000-0000-0000-000000000003'), 2::bigint,
  'the crew still reads the points of a rider who stayed');
reset role;

select pg_temp.sign_in('bbbbbbbb-0000-0000-0000-000000000002');
select throws_ok($$select * from public.ride_live_snapshot((select id from ride))$$, 'unauthorized',
  'a rider who left gets no snapshot');
select public.join_ride((select code from ride));
select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
select is((select count(*) from public.ride_live_snapshot((select id from ride))), 3::bigint,
  'a rider who comes back is in the snapshot again');

-- 2. Only the signed-in host ends a ride. Run as the owner, so that this tests the function's own
-- check and not the grant.
select pg_temp.sign_in(null);
select throws_ok($$select public.end_ride((select id from ride))$$, 'not authenticated',
  'end_ride refuses a caller who is not signed in');
select is((select status from public.rides where id = (select id from ride)), 'active',
  'and the ride goes on');
select pg_temp.sign_in('cccccccc-0000-0000-0000-000000000003');
select throws_ok($$select public.end_ride((select id from ride))$$, 'not host',
  'end_ride still refuses a member who is not the host');
select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
select throws_ok($$select public.end_ride(gen_random_uuid())$$, 'not host',
  'end_ride still refuses a ride that does not exist');

-- 3. Nobody who is not signed in can call any function, including ones added later. A new function
-- gets this right by default on hosted Supabase, so its migration has to revoke it from anon.
select is_empty($$
  select p.oid::regprocedure::text from pg_proc p
  where p.pronamespace = 'public'::regnamespace
    and has_function_privilege('anon', p.oid, 'execute')$$,
  'anon can call no function in public');
set local role anon;
select throws_ok($$select public.end_ride((select id from ride))$$, '42501', null,
  'anon is turned away from end_ride by the database');
reset role;

-- 4. What the app needs still works for a signed-in rider, as the role the app has.
select is_empty($$
  select f from unnest(array[
    'public.create_ride(jsonb)', 'public.join_ride(text,boolean)', 'public.leave_ride(uuid)',
    'public.start_ride(uuid)', 'public.end_ride(uuid)', 'public.ride_status(uuid)',
    'public.ride_roster(uuid)', 'public.ride_live_snapshot(uuid)',
    'public.record_track_points(uuid,jsonb)', 'public.upsert_display_name(text)',
    'public.delete_account()', 'public.is_ride_member(uuid)', 'public.shares_ride_with(uuid)',
    'public.ride_id_from_topic(text)']) as f
  where not has_function_privilege('authenticated', f, 'execute')$$,
  'a signed-in rider can still call everything the app and the row rules use');
set local role authenticated;
select lives_ok($$select * from public.ride_live_snapshot((select id from ride))$$, 'host: snapshot');
select is((select count(*) from public.ride_roster((select id from ride))), 3::bigint, 'host: roster');
select lives_ok($$select public.end_ride((select id from ride))$$, 'host: end');
select lives_ok($$select public.end_ride((select id from ride))$$, 'host: end again, as a retry does');
reset role;
select is((select status from public.rides where id = (select id from ride)), 'ended', 'the host ended the ride');

-- 5. Positions after the end. The daily partition is made by hand, as in 0012_record_broadcast_test.sql:
-- without it realtime.send drops every message and "nothing is broadcast" would prove nothing.
do $$
begin
  execute format(
    'create table if not exists realtime.messages_%s partition of realtime.messages for values from (%L) to (%L)',
    to_char(current_date, 'YYYY_MM_DD'), current_date::timestamp, (current_date + 1)::timestamp);
exception when others then
  raise notice 'partition setup failed: %', sqlerrm;
end $$;
create function pg_temp.traces(out points bigint, out broadcasts bigint, out seen timestamptz)
language sql security definer as $$
  select (select count(*) from public.ride_track_points where ride_id = (select id from ride)),
         (select count(*) from realtime.messages
          where topic = 'ride:' || (select id from ride)::text and event = 'position'),
         (select max(last_seen_at) from public.ride_members where ride_id = (select id from ride));
$$;

truncate ride;
insert into ride select id, join_code from public.create_ride('{}'::jsonb);
select public.record_track_points((select id from ride), pg_temp.point(1, '9 s'));
select is((select points from pg_temp.traces()), 1::bigint, 'not started yet: a position is stored');
select is((select broadcasts from pg_temp.traces()), 1::bigint, 'not started yet: and broadcast');
select public.start_ride((select id from ride));
select public.record_track_points((select id from ride), pg_temp.point(2, '8 s') || pg_temp.point(3, '7 s'));
select is((select points from pg_temp.traces()), 3::bigint, 'under way: every position is stored');
select is((select broadcasts from pg_temp.traces()), 2::bigint, 'under way: and the newest is broadcast');

select public.end_ride((select id from ride));
update public.ride_members set last_seen_at = '2020-01-01' where ride_id = (select id from ride);
create temp table before_late as select * from pg_temp.traces();
select lives_ok($$select public.record_track_points((select id from ride), pg_temp.point(4))$$,
  'ended: the phone gets the usual answer');
select is((select points from pg_temp.traces()), (select points from before_late), 'ended: nothing is stored');
select is((select broadcasts from pg_temp.traces()), (select broadcasts from before_late), 'ended: nothing is broadcast');
select is((select seen from pg_temp.traces()), (select seen from before_late), 'ended: the rider does not count as seen');
select is((select progress_meters from public.ride_live_snapshot((select id from ride))), 3.0::double precision,
  'ended: the crew still gets the last position from before the end');
select pg_temp.sign_in('bbbbbbbb-0000-0000-0000-000000000002');
select throws_ok($$select public.record_track_points((select id from ride), pg_temp.point(5))$$, 'unauthorized',
  'ended: someone outside the crew is still refused');
select pg_temp.sign_in(null);
select throws_ok($$select public.record_track_points((select id from ride), pg_temp.point(6))$$, 'unauthorized',
  'ended: and so is a caller who is not signed in');

-- 6. A ride the server ends by itself tells its crew, once, and leaves other rides alone.
create function pg_temp.endings() returns bigint language sql security definer as $$
  select count(*) from realtime.messages
  where topic = 'ride:' || (select id from ride)::text and event = 'ride_ended';
$$;
select pg_temp.sign_in('aaaaaaaa-0000-0000-0000-000000000001');
truncate ride;
insert into ride select id, join_code from public.create_ride('{}'::jsonb);
select public.start_ride((select id from ride));
select public.record_track_points((select id from ride), pg_temp.point(1, '2 hours 50 minutes'));
update public.rides set created_at = now() - interval '9 hours' where id = (select id from ride);
select public.sweep_stale_rides();
select is((select status from public.rides where id = (select id from ride)), 'active',
  'a position less than three hours ago keeps a ride going');
select is(pg_temp.endings(), 0::bigint, 'and its crew hears nothing');
update public.ride_track_points set recorded_at = now() - interval '4 hours' where ride_id = (select id from ride);
select public.sweep_stale_rides();
select is((select status from public.rides where id = (select id from ride)), 'ended',
  'three hours without a position end it');
select is(pg_temp.endings(), 1::bigint, 'and the crew is told');
select public.sweep_stale_rides();
select is(pg_temp.endings(), 1::bigint, 'only once');

-- 7. A rider who leaves while their position is being sent. The trigger stands in for the other
-- session: the member goes after the check at the top and before the broadcast.
truncate ride;
insert into ride select id, join_code from public.create_ride('{}'::jsonb);
create function pg_temp.leaves_meanwhile() returns trigger language plpgsql security definer as $$
begin
  delete from public.ride_members where ride_id = new.ride_id and user_id = new.user_id;
  return new;
end; $$;
create trigger leaves_meanwhile after insert on public.ride_track_points
  for each row execute function pg_temp.leaves_meanwhile();
select throws_ok($$select public.record_track_points((select id from ride), pg_temp.point(1))$$, 'unauthorized',
  'a position sent while its rider leaves is refused');
select is((select points + broadcasts from pg_temp.traces()), 0::bigint, 'and neither stored nor broadcast');

select * from finish();
rollback;
