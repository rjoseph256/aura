-- Who may end a ride, whose positions a crew gets and until when, and what a caller who isn't signed in
-- may call.
-- Signatures and results are unchanged, so every version of the app keeps working.

-- Rather fail than hold up riders who are sharing, if the row rule below can't get its lock.
set local lock_timeout = '5s';

-- end_ride: a caller without a user has to be refused first. `v_host <> v_uid` is null for them, not
-- true, so the host check alone lets them through. Otherwise identical to 0018.
create or replace function public.end_ride(p_ride_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_host uuid;
  v_last timestamptz;
  v_ended timestamptz;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select host_id into v_host from public.rides where id = p_ride_id;
  if v_host is null or v_host <> v_uid then raise exception 'not host'; end if;
  select max(recorded_at) into v_last from public.ride_track_points where ride_id = p_ride_id;
  update public.rides
    set status = 'ended', ended_at = now(),
        expires_at = least(now() + interval '48 hours',
                           coalesce(v_last, now()) + interval '48 hours')
    where id = p_ride_id and ended_at is null;
  select ended_at into v_ended from public.rides where id = p_ride_id;
  -- Unconditional (unlike start_ride's guarded broadcast): a retry after a lost response
  -- must re-notify, and the client's optimistic phase is forward-only so a duplicate
  -- ride_ended is a safe no-op.
  perform realtime.send(jsonb_build_object('endedAt', v_ended),
                        'ride_ended', 'ride:' || p_ride_id::text, true);
end;
$$;

-- ride_live_snapshot: only riders who are in the crew now, not everyone who ever sent a point.
-- Otherwise identical to 0013.
create or replace function public.ride_live_snapshot(p_ride_id uuid)
returns table (
  user_id uuid,
  display_name text,
  lat double precision,
  lon double precision,
  progress_meters double precision,
  recorded_at timestamptz)
language plpgsql
security definer
set search_path = ''
stable
as $$
begin
  if not (select public.is_ride_member(p_ride_id)) then raise exception 'unauthorized'; end if;
  return query
    select distinct on (tp.user_id)
           tp.user_id, pr.display_name, tp.lat, tp.lon, tp.progress_meters, tp.recorded_at
    from public.ride_track_points tp
    join public.ride_members m on m.ride_id = tp.ride_id and m.user_id = tp.user_id
    join public.profiles pr on pr.id = tp.user_id
    where tp.ride_id = p_ride_id
    order by tp.user_id, tp.recorded_at desc, tp.ctid desc;
end;
$$;

-- The same for reading the table directly. The app doesn't, but the row rule allowed it.
alter policy track_points_select on public.ride_track_points
  using ((select public.is_ride_member(ride_id))
         and exists (select 1 from public.ride_members m
                     where m.ride_id = ride_track_points.ride_id
                       and m.user_id = ride_track_points.user_id));

-- record_track_points: once a ride has ended, positions are neither stored nor broadcast. A phone that
-- missed the end keeps sending until it asks for the ride's status. It gets the usual answer, not an
-- error, because the app treats an error as "try again later" and would keep the points and resend
-- them. Otherwise identical to 0012.
create or replace function public.record_track_points(p_ride_id uuid, p_points jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_newest jsonb;
begin
  if v_uid is null then raise exception 'unauthorized'; end if;
  if not (select public.is_ride_member(p_ride_id)) then raise exception 'unauthorized'; end if;
  if jsonb_array_length(p_points) > 200 then raise exception 'batch too large'; end if;
  if exists (select 1 from public.rides where id = p_ride_id and ended_at is not null) then
    return;
  end if;

  insert into public.ride_track_points (ride_id, user_id, recorded_at, lat, lon, progress_meters)
  select p_ride_id, v_uid,
         (e->>'recorded_at')::timestamptz, (e->>'lat')::double precision,
         (e->>'lon')::double precision, (e->>'progress_meters')::double precision
  from jsonb_array_elements(p_points) as e
  on conflict (ride_id, user_id, recorded_at) do nothing;

  update public.ride_members
    set last_seen_at = now()
    where ride_id = p_ride_id and user_id = v_uid;
  -- Left while this was running: take it all back, or the broadcast would follow their "left".
  if not found then raise exception 'unauthorized'; end if;

  select e into v_newest
  from jsonb_array_elements(p_points) as e
  order by (e->>'recorded_at')::timestamptz desc
  limit 1;

  if v_newest is not null then
    perform realtime.send(
      jsonb_build_object(
        'userID', v_uid,
        'lat', (v_newest->>'lat')::double precision,
        'lon', (v_newest->>'lon')::double precision,
        'progressMeters', (v_newest->>'progress_meters')::double precision,
        'recordedAt', v_newest->>'recorded_at',
        'motionState', coalesce(v_newest->>'motion_state', 'moving')
      ),
      'position',
      'ride:' || p_ride_id::text,
      true);
  end if;
end;
$$;

-- sweep_stale_rides: tell the crew, as end_ride does. It ends a ride after three hours without a
-- position, and a crew that rides on has to know, now that nothing they send counts any more.
-- Otherwise identical to 0006; still callable only by the scheduler (0020).
create or replace function public.sweep_stale_rides()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  swept record;
begin
  for swept in
    update public.rides r
      set status = 'ended', ended_at = now(),
          expires_at = least(now() + interval '48 hours',
            coalesce((select max(recorded_at) from public.ride_track_points p
                      where p.ride_id = r.id), r.created_at) + interval '48 hours')
    where r.status = 'active'
      and coalesce(
        (select max(recorded_at) from public.ride_track_points p where p.ride_id = r.id),
        r.created_at) < now() - interval '3 hours'
    returning r.id, r.ended_at
  loop
    perform realtime.send(jsonb_build_object('endedAt', swept.ended_at),
                          'ride_ended', 'ride:' || swept.id::text, true);
  end loop;
end;
$$;

-- Nothing here is for callers who aren't signed in. Hosted Supabase grants anon every new function by
-- name (see 0020), and revoking from public doesn't undo that. A later migration that adds a function
-- has to do the same; 0023_server_access_test.sql fails if it doesn't.
revoke execute on function
  public.create_ride(jsonb),
  public.join_ride(text, boolean),
  public.leave_ride(uuid),
  public.start_ride(uuid),
  public.end_ride(uuid),
  public.ride_status(uuid),
  public.ride_roster(uuid),
  public.ride_live_snapshot(uuid),
  public.record_track_points(uuid, jsonb),
  public.upsert_display_name(text),
  public.delete_account(),
  public.is_ride_member(uuid),
  public.shares_ride_with(uuid),
  public.ride_id_from_topic(text),
  public.gen_join_code(),
  public.handle_new_user()
from public, anon;
