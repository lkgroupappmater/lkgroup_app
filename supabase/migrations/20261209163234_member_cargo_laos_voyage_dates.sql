-- Retain published voyage dates independently of the schedule announcement's lifetime.
alter table public.shipping_schedules
  add column laos_arrived_on date,
  add column laos_dispatched_on date,
  add column estimated_dispatch_date date,
  add constraint laos_schedule_dispatch_after_arrival
    check (laos_dispatched_on >= laos_arrived_on);

create schema if not exists lk_private;
create table lk_private.member_voyage_dates (
  route_key text not null,
  trip_year text not null,
  trip_voyage text not null,
  source_id uuid not null,
  revised_at timestamptz not null,
  listed boolean not null,
  estimated_arrival date,
  estimated_dispatch date,
  arrived_on date,
  dispatched_on date,
  primary key (route_key, trip_year, trip_voyage, source_id)
);
create index member_voyage_dates_listed_source on lk_private.member_voyage_dates(source_id) where listed;
alter table lk_private.member_voyage_dates enable row level security;
revoke all on lk_private.member_voyage_dates from public, anon, authenticated;

-- Route punctuation and local display spellings do not change the voyage's identity.
create function lk_private.member_laos_trip_key(p_route text, p_year text, p_voyage text)
returns table(route_key text, trip_year text, trip_voyage text)
language sql immutable strict set search_path = '' as $$
  with input as (
    select regexp_replace(lower(trim(p_route)), '[[:space:]_>/→.–—-]+', '', 'g') as route,
           substring(trim(p_year) from '^([0-9]{4})(?:[[:space:]]*년)?$') as yr,
           regexp_replace(lower(trim(p_voyage)), '^(voyage[[:space:]]*|v(?=[0-9]))|[[:space:]]*항차$|[[:space:]]+', '', 'g') as voy
  ), countries as (
    select regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(regexp_replace(route,
      '한국|korea|kor','kr','g'),'라오스|laos|lao','la','g'),'태국|thailand|thai','th','g'),
      '베트남|vietnam','vn','g'),'중국|china|^cn','ch','g'),'캄보디아|cambodia','kh','g') as route, yr, voy from input
  ), keys as (
    select regexp_replace(regexp_replace(regexp_replace(route,'항공|flight','air','g'),'해상|ocean|선박','sea','g'),'육로|road','land','g') as route, yr,
           regexp_replace(voy,'^0+(?=[0-9])','') as voy from countries
  )
  select route, yr, voy from keys
  where route ~ '^[a-z]+la(air|sea|land|rail)[a-z0-9]*$' and route !~ '^la'
    and yr is not null and voy ~ '^[a-z0-9]+$'
$$;
revoke all on function lk_private.member_laos_trip_key(text,text,text) from public, anon, authenticated;

create function lk_private.remember_member_voyage_dates()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  trip record;
  content_changed boolean := true;
begin
  if tg_op = 'DELETE' then
    update lk_private.member_voyage_dates set listed=false where source_id=old.id and listed;
    return old;
  end if;
  if tg_op = 'UPDATE' then
    -- Deleting / replacing an old listing must not make it newer than a correction.
    if new.deleted_at is not null or new.deletion_status is distinct from 'active' then
      update lk_private.member_voyage_dates set listed=false where source_id=new.id and listed;
      return new;
    end if;
    content_changed := (to_jsonb(new) - array['updated_at','updated_by','is_visible','deletion_status','deleted_at','purge_after'])
      is distinct from (to_jsonb(old) - array['updated_at','updated_by','is_visible','deletion_status','deleted_at','purge_after']);
    if new.is_visible is not true then
      delete from lk_private.member_voyage_dates where source_id=new.id and listed;
      return new;
    end if;
  end if;
  if new.is_visible is not true or new.deleted_at is not null or new.deletion_status is distinct from 'active' then
    return new;
  end if;
  select * into trip from lk_private.member_laos_trip_key(new.route,new.year,new.voyage);
  if tg_op='UPDATE' then
    update lk_private.member_voyage_dates set listed=false where source_id=new.id and listed
      and (route_key,trip_year,trip_voyage) is distinct from (trip.route_key,trip.trip_year,trip.trip_voyage);
  end if;
  if trip.route_key is not null then
    insert into lk_private.member_voyage_dates as h
      (route_key,trip_year,trip_voyage,source_id,revised_at,listed,estimated_arrival,estimated_dispatch,arrived_on,dispatched_on)
    values (trip.route_key,trip.trip_year,trip.trip_voyage,new.id,coalesce(new.updated_at,new.created_at,now()),true,
      coalesce(new.estimated_arrival_date,new.arrival_date,new.eta),new.estimated_dispatch_date,new.laos_arrived_on,new.laos_dispatched_on)
    on conflict (route_key,trip_year,trip_voyage,source_id) do update
    set revised_at=case when content_changed or
          (h.estimated_arrival,h.estimated_dispatch,h.arrived_on,h.dispatched_on) is distinct from
          (excluded.estimated_arrival,excluded.estimated_dispatch,excluded.arrived_on,excluded.dispatched_on)
          then excluded.revised_at else h.revised_at end,
        listed=true,estimated_arrival=excluded.estimated_arrival,
        estimated_dispatch=excluded.estimated_dispatch,arrived_on=excluded.arrived_on,dispatched_on=excluded.dispatched_on;
  end if;
  return new;
end;
$$;
revoke all on function lk_private.remember_member_voyage_dates() from public, anon, authenticated;
create trigger member_voyage_dates_capture after insert or update or delete on public.shipping_schedules
  for each row execute function lk_private.remember_member_voyage_dates();

insert into lk_private.member_voyage_dates
  (route_key,trip_year,trip_voyage,source_id,revised_at,listed,estimated_arrival,estimated_dispatch,arrived_on,dispatched_on)
select k.route_key,k.trip_year,k.trip_voyage,s.id,coalesce(s.updated_at,s.created_at,now()),true,
       coalesce(s.estimated_arrival_date,s.arrival_date,s.eta),s.estimated_dispatch_date,s.laos_arrived_on,s.laos_dispatched_on
from public.shipping_schedules s cross join lateral lk_private.member_laos_trip_key(s.route,s.year,s.voyage) k
where s.is_visible and s.deletion_status='active' and s.deleted_at is null;

-- Only previously published voyage dates are readable. No cargo, contacts, draft text or attachments.
create function public.member_cargo_voyage_dates(p_trips jsonb)
returns table(route text, year text, voyage text, listed boolean, estimated_arrival date,
              estimated_dispatch date, arrived_on date, dispatched_on date)
language sql stable security definer set search_path = '' as $$
  select i.route,i.year,i.voyage,coalesce(h.listed,false),h.estimated_arrival,h.estimated_dispatch,h.arrived_on,h.dispatched_on
  from (select distinct r.route,r.year,r.voyage from jsonb_to_recordset(p_trips) as r(route text,year text,voyage text)) i
  cross join lateral lk_private.member_laos_trip_key(i.route,i.year,i.voyage) k
  left join lateral (
    select d.* from lk_private.member_voyage_dates d
    where (d.route_key,d.trip_year,d.trip_voyage)=(k.route_key,k.trip_year,k.trip_voyage)
    order by d.revised_at desc,d.source_id desc limit 1
  ) h on true
  where exists (select 1 from public.profiles p where p.id=(select auth.uid())
    and p.approval_status='approved' and coalesce(p.deletion_status,'active')='active' and p.deleted_at is null)
$$;
revoke all on function public.member_cargo_voyage_dates(jsonb) from public, anon;
grant execute on function public.member_cargo_voyage_dates(jsonb) to authenticated;
