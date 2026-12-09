-- A schedule's general ETA can be its release date. Use the expressly labelled
-- Laos milestones in the published notice for member cargo search.
create function lk_private.member_notice_plans(p_detail text, p_trip_year text, p_anchor date)
returns table(arrival date, dispatch date)
language plpgsql immutable set search_path = '' as $$
declare
  line text;
  kind text;
  parts text[];
  yr integer;
  mon integer;
  dy integer;
  planned date;
  arrival_conflict boolean := false;
  dispatch_conflict boolean := false;
  iso constant text := '([0-9]{4})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})';
  local_date constant text := '([0-9]{1,2})/([0-9]{1,2})/([0-9]{4})';
  korean constant text := '(?:([0-9]{4})[[:space:]]*년[[:space:]]*)?([0-9]{1,2})[[:space:]]*월[[:space:]]*([0-9]{1,2})[[:space:]]*일';
begin
  for line in select regexp_split_to_table(lower(coalesce(p_detail,'')), E'[\r\n;]+') loop
    line := regexp_replace(line, '^[^[:alnum:]가-힣ກ-ໝ]+', '');
    if line !~ '(예정|예상|estimated|expected|planned|ຄາດວ່າ|ຄາດຄະເນ)' or
       line ~ '(미정|미확정|취소|변경[[:space:]]*전|없음|아직|[?？]|cancelled|canceled|previous|unknown|tbd|ຍົກເລີກ)' then
      continue;
    end if;
    -- Only labelled itinerary lines; ignore the departure, Thailand, border and cutoff.
    if line ~ '^(라오스[[:space:]]*)?도착[[:space:]]*[/·][[:space:]]*(출고|반출)' then
      kind := 'both';
    elsif line ~ '^(라오스[[:space:]]*(물류센터[[:space:]]*)?도착|(estimated |expected |planned )?(laos arrival|arrival in laos)|((ຄາດວ່າ|ຄາດຄະເນ)[[:space:]]*)?(ຮອດ|ເຖິງ)[[:space:]]*ລາວ)' then
      kind := 'arrival';
    elsif line ~ '^((물품|라오스|화물|예상|예정)[[:space:]]*)?(출고|반출)|(^(estimated |expected |planned )?(warehouse dispatch|laos dispatch))|^((ຄາດວ່າ|ຄາດຄະເນ)[[:space:]]*)?(ປ່ອຍ|ຈ່າຍ)[[:space:]]*ສິນຄ້າ' then
      kind := 'dispatch';
    else
      continue;
    end if;
    if (select count(*) from regexp_matches(line, korean || '|' || iso || '|' || local_date, 'g')) <> 1 then
      continue;
    end if;
    parts := regexp_match(line,korean);
    if parts is not null then
      yr := parts[1]::integer;
      mon := parts[2]::integer;
      dy := parts[3]::integer;
      if yr is null then
        if p_anchor is not null then
          yr := extract(year from p_anchor)::integer;
          if extract(month from p_anchor)-mon >= 10 then yr := yr+1;
          elsif mon-extract(month from p_anchor) >= 10 then yr := yr-1;
          end if;
        elsif p_trip_year ~ '^[0-9]{4}$' then
          yr := p_trip_year::integer;
        else
          continue;
        end if;
      end if;
    else
      parts := regexp_match(line,iso);
      if parts is not null then
        yr := parts[1]::integer; mon := parts[2]::integer; dy := parts[3]::integer;
      else
        parts := regexp_match(line,local_date);
        yr := parts[3]::integer; mon := parts[2]::integer; dy := parts[1]::integer;
      end if;
    end if;
    begin
      planned := make_date(yr,mon,dy);
    exception when datetime_field_overflow then
      continue;
    end;
    if kind in ('arrival','both') then
      if arrival is not null and arrival <> planned then arrival_conflict := true; end if;
      arrival := planned;
    end if;
    if kind in ('dispatch','both') then
      if dispatch is not null and dispatch <> planned then dispatch_conflict := true; end if;
      dispatch := planned;
    end if;
  end loop;
  if arrival_conflict then arrival := null; end if;
  if dispatch_conflict then dispatch := null; end if;
  return next;
end;
$$;
revoke all on function lk_private.member_notice_plans(text,text,date) from public, anon, authenticated;

create or replace function lk_private.remember_member_voyage_dates()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  trip record;
  plans record;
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
    select * into plans from lk_private.member_notice_plans(
      new.detail,trip.trip_year,coalesce(new.estimated_arrival_date,new.arrival_date,new.eta,new.booking_close_date));
    insert into lk_private.member_voyage_dates as h
      (route_key,trip_year,trip_voyage,source_id,revised_at,listed,estimated_arrival,estimated_dispatch,arrived_on,dispatched_on)
    values (trip.route_key,trip.trip_year,trip.trip_voyage,new.id,coalesce(new.updated_at,new.created_at,now()),true,
      coalesce(plans.arrival,new.estimated_arrival_date,new.arrival_date,new.eta),
      coalesce(new.estimated_dispatch_date,plans.dispatch),new.laos_arrived_on,new.laos_dispatched_on)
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

-- Preserve the revision timestamp and all past snapshots, including reused schedule IDs.
with current_plans as (
  select s.id,k.route_key,k.trip_year,k.trip_voyage,
         coalesce(p.arrival,s.estimated_arrival_date,s.arrival_date,s.eta) as estimated_arrival,
         coalesce(s.estimated_dispatch_date,p.dispatch) as estimated_dispatch
  from public.shipping_schedules s
  cross join lateral lk_private.member_laos_trip_key(s.route,s.year,s.voyage) k
  cross join lateral lk_private.member_notice_plans(s.detail,k.trip_year,
    coalesce(s.estimated_arrival_date,s.arrival_date,s.eta,s.booking_close_date)) p
  where s.is_visible and s.deletion_status='active' and s.deleted_at is null
)
update lk_private.member_voyage_dates d
set estimated_arrival=p.estimated_arrival, estimated_dispatch=p.estimated_dispatch
from current_plans p
where d.listed and (d.source_id,d.route_key,d.trip_year,d.trip_voyage)=(p.id,p.route_key,p.trip_year,p.trip_voyage)
  and (d.estimated_arrival,d.estimated_dispatch) is distinct from (p.estimated_arrival,p.estimated_dispatch);
