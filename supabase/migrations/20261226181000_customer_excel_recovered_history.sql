-- Only reviewed Excel groups opt in. No backfill or global renumbering.
create table if not exists lk_private.excel_recipient_history (
  shipment_id bigint primary key references public.shipments(id) on delete cascade,
  customer_registry_id uuid not null references public.customer_registry(id),
  prior_receipt text, mode text not null, reviewed_at timestamptz not null default now()
);
alter table lk_private.excel_recipient_history enable row level security;
revoke all on lk_private.excel_recipient_history from public, anon, authenticated;
grant select,insert,update on lk_private.excel_recipient_history to service_role;

-- Reviewed Excel merges. The label belongs to the shipment, not to the
-- surviving person's name. Do not infer a customer from an unidentified token.
create or replace function lk_private.excel_merge_name(v text)
returns text language sql immutable set search_path='' as $$
  select case when v ~ '수취인[[:space:]]*불명' then
    coalesce(public.lk_customer_base_name(regexp_replace(v,
      '^[[:space:]]*(히[[:space:]]*)?수취인[[:space:]]*불명[[:space:]]*(/|$)[[:space:]]*','')), '')
    else v end
$$;
revoke all on function lk_private.excel_merge_name(text) from public, anon, authenticated;
grant execute on function lk_private.excel_merge_name(text) to service_role;

-- Map only sources selected in a reviewed merge. A recipient's original
-- spelling, recovery order, state and timestamps are never changed.
create or replace function lk_private.excel_recovered_plan(p_ids uuid[],p_no bigint)
returns table (shipment_id bigint,route_key text,route_name text,yr integer,
  voyage text,old_no text,new_no text,history_code text,mode text)
language sql stable set search_path='' as $$
  with items as materialized (
    select s.id, rd.route_key, s.route, s.shipment_year, s.voyage,
           s.receipt_number old_no, s.receipt_number_override ov,
           s.recipient_unknown, s.data_locked, s.receipt_number_locked,
           public.lk_customer_statement_code(p_no,true) code,
           btrim(rd.receipt_prefix) || ' ' || public.lk_customer_statement_code(p_no,true) dest,
           rd.receipt_prefix
    from public.customer_registry_sources x
    join public.shipments s on x.source_kind='shipment' and s.id::text=x.source_id
    join public.route_definitions rd on rd.display_name=s.route
    where x.customer_registry_id=any(p_ids)
      and s.deleted_at is null and s.deletion_requested_at is null and s.excel_removed_at is null
      and (s.consignee_name ~ '수취인[[:space:]]*불명' or s.recipient_recovered_order is not null)
  ), candidates as (
    select a.*,
      case
        when a.recipient_unknown or a.old_no ~ '(^|[[:space:]])XX$' then 'unresolved'
        when not public.lk_uses_customer_id_receipts(a.route_key,a.shipment_year,a.voyage) then 'issued'
        when a.old_no=a.dest then 'same'
        when a.data_locked or a.receipt_number_locked then 'locked'
        when nullif(btrim(a.old_no),'') is null or nullif(btrim(a.dest),'') is null then 'unissued'
        when (a.ov is not null and btrim(a.ov)<>a.old_no)
          or not exists (select 1 from public.customer_registry r where r.id=any(p_ids)
            and a.old_no in (btrim(a.receipt_prefix)||' '||public.lk_customer_statement_code(r.customer_no,true),
                             btrim(a.receipt_prefix)||' '||public.lk_customer_statement_code(r.customer_no,false)))
          then 'manual'
        when exists(select 1 from public.customer_registry x where x.merged_into is null and
          public.lk_customer_statement_code(x.customer_no,false)=a.code and x.id<>all(p_ids)) then 'conflict'
        else 'renumber'
      end action
    from items a
  )
  select a.id,a.route_key,a.route,a.shipment_year,a.voyage,a.old_no,a.dest,a.code,
    case when a.action<>'renumber' then a.action
      -- A split bill could move money or delivery links belonging to a different consignee.
      when exists(select 1 from public.shipments b where b.route=a.route
        and b.shipment_year=a.shipment_year and b.voyage=a.voyage and b.deleted_at is null
        and b.receipt_number in (a.old_no,a.dest)
        and not exists(select 1 from candidates z where z.id=b.id and z.action in ('same','renumber')
          and not coalesce(z.receipt_number_locked,false) and not coalesce(z.data_locked,false)
          and not coalesce(z.recipient_unknown,false))) then 'shared'
      when exists(select 1 from public.receipt_extra_costs e where e.route=a.route and e.shipment_year=a.shipment_year
          and e.voyage=a.voyage and e.receipt_number in(a.old_no,a.dest))
        or exists(select 1 from public.receipt_discount_overrides e where e.route_key=a.route_key
          and e.shipment_year=a.shipment_year and e.voyage=a.voyage and e.receipt_number in(a.old_no,a.dest))
        or exists(select 1 from public.voyage_settlement_snapshots e where e.route_key in(a.route_key,a.route)
          and e.shipment_year=a.shipment_year and e.voyage=a.voyage) then 'settlement'
      else 'renumber' end
  from candidates a
$$;
revoke all on function lk_private.excel_recovered_plan(uuid[],bigint) from public, anon, authenticated;
grant execute on function lk_private.excel_recovered_plan(uuid[],bigint) to service_role;

-- Recheck the same plan under locks. History markers follow approved links.
-- Old voyages and manual/locked/shared/settled bills keep their literal numbers.
create or replace function lk_private.excel_keep_history(p_ids uuid[],p_target uuid,p_no bigint,p_expected jsonb)
returns void language plpgsql set search_path='' as $$
declare
  q record; prev text:=current_setting('lkgroup.normalizing_shipments',true);
  actual jsonb;
begin
  for q in select distinct route_key,yr,voyage
      from lk_private.excel_recovered_plan(p_ids,p_no) order by 1,2,3 loop
    perform pg_advisory_xact_lock(hashtextextended(q.route_key||'|'||q.yr||'|'||q.voyage,0));
  end loop;
  perform 1 from public.shipments s join lk_private.excel_recovered_plan(p_ids,p_no) p
    on s.route=p.route_name and s.shipment_year=p.yr and s.voyage=p.voyage
    and (s.id=p.shipment_id or s.receipt_number in(p.old_no,p.new_no))
    order by s.id for update of s;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.shipment_id),'[]'::jsonb) into actual
    from lk_private.excel_recovered_plan(p_ids,p_no) t;
  if actual is distinct from p_expected then raise exception 'RECORD_CHANGED:%',p_no; end if;
  if actual='[]'::jsonb then return; end if;
  perform set_config('lkgroup.normalizing_shipments','1',true);
  for q in select * from jsonb_to_recordset(actual) t(shipment_id bigint,route_key text,
    route_name text,yr integer,voyage text,old_no text,new_no text,history_code text,mode text)
  loop
    insert into lk_private.excel_recipient_history(shipment_id,customer_registry_id,prior_receipt,mode)
    values(q.shipment_id,p_target,q.old_no,q.mode)
    on conflict(shipment_id) do update set customer_registry_id=excluded.customer_registry_id,
      mode=excluded.mode,reviewed_at=now();
    if q.mode<>'renumber' then continue; end if;
    -- protect_statement_number archives every old value in shipment_receipt_aliases.
    update public.shipments set receipt_number=q.new_no, receipt_number_override=q.new_no
      where id=q.shipment_id and receipt_number=q.old_no
        and not coalesce(data_locked,false) and not coalesce(receipt_number_locked,false);
    if not found then raise exception 'RECORD_CHANGED:%',p_no; end if;
    update public.domestic_parcels set statement_receipt=q.new_no
      where statement_route=q.route_name and statement_year=q.yr
        and statement_voyage=q.voyage and statement_receipt=q.old_no;
    update public.domestic_parcels set link_receipt_number=q.new_no
      where link_route=q.route_name and link_year=q.yr
        and link_voyage=q.voyage and link_receipt_number=q.old_no;
  end loop;
  perform set_config('lkgroup.normalizing_shipments',coalesce(prev,''),true);
end $$;
revoke all on function lk_private.excel_keep_history(uuid[],uuid,bigint,jsonb) from public, anon, authenticated;
grant execute on function lk_private.excel_keep_history(uuid[],uuid,bigint,jsonb) to service_role;

CREATE OR REPLACE FUNCTION lk_private.customer_registry_excel_state(p_owner uuid, p_ids uuid[])
 RETURNS TABLE(id uuid, customer_no bigint, name text, phone text, updated_at timestamp with time zone, version text, protected boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
begin
  if not exists (select 1 from public.profiles p where p.id=p_owner and p.role='admin'
      and p.deleted_at is null and coalesce(p.deletion_status,'active')='active'
      and coalesce(p.approval_status,'approved')='approved') then
    raise exception 'FORBIDDEN';
  end if;
  return query
    with eligible as materialized (
      select r.id,r.customer_no,r.name,r.phone,r.updated_at,r.name_key,r.phone_key,r.category
      from public.customer_registry r
      where r.merged_into is null
        and (p_ids is null or r.id=any(p_ids))
    ), aliases as (
      select a.customer_registry_id,
        jsonb_agg(jsonb_build_array(a.name_key,a.phone_key) order by a.name_key,a.phone_key) as keys
      from public.customer_registry_aliases a join eligible r on r.id=a.customer_registry_id
      group by a.customer_registry_id
    ), links as (
      select s.customer_registry_id,
        jsonb_agg(jsonb_build_array(s.source_kind,s.source_id) order by s.source_kind,s.source_id) as keys
      from public.customer_registry_sources s join eligible r on r.id=s.customer_registry_id
      group by s.customer_registry_id
    ), protection as (
      select k.id,array_agg(distinct p.separation_key order by p.separation_key) as keys
      from (select r.id,r.name_key from eligible r union all
            select a.customer_registry_id,a.name_key from public.customer_registry_aliases a
            join eligible r on a.customer_registry_id=r.id) k
      join public.customer_registry_separation_names p on k.name_key=p.name_key group by k.id
    )
    select r.id,r.customer_no,r.name,r.phone,r.updated_at,
      encode(sha256(convert_to(jsonb_build_array(to_jsonb(r),a.keys,l.keys,g.keys)::text,'UTF8')),'hex'),
      g.keys is not null
    from eligible r left join aliases a on a.customer_registry_id=r.id
    left join links l on l.customer_registry_id=r.id left join protection g on r.id=g.id;
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_registry_merge(p_source uuid, p_target uuid, p_owner uuid, p_source_expected timestamp with time zone, p_target_expected timestamp with time zone, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare src public.customer_registry; dst public.customer_registry; changed public.customer_registry; original_dst public.customer_registry;
 moved integer; combined_name text; combined_phone text; snapshot jsonb;
begin
 perform pg_advisory_xact_lock(7092601);
 if not exists(select 1 from public.profiles where id=p_owner and role='admin' and deleted_at is null and coalesce(deletion_status,'active')='active' and coalesce(approval_status,'approved')='approved') then raise exception 'FORBIDDEN'; end if;
 select * into src from public.customer_registry where id=p_source for update;
 select * into dst from public.customer_registry where id=p_target for update;
 if p_source=p_target or src.id is null or dst.id is null or src.merged_into is not null or dst.merged_into is not null or src.updated_at is distinct from p_source_expected or dst.updated_at is distinct from p_target_expected then raise exception 'RECORD_CHANGED'; end if;
 if src.customer_no in (1,2) then raise exception 'RESERVED_CUSTOMER_ID'; end if;
 if src.customer_no<dst.customer_no then raise exception 'LOWEST_CUSTOMER_ID_REQUIRED';end if;
 if cardinality(public.lk_registry_protection(array[p_source,p_target]))>1 then raise exception 'SEPARATE_CUSTOMER_IDS';end if;
 combined_name:=public.lk_registry_union(array[lk_private.excel_merge_name(dst.name),lk_private.excel_merge_name(src.name)]);
 if nullif(combined_name,'') is null or combined_name ~ '수취인[[:space:]]*불명' then raise exception 'UNKNOWN_CUSTOMER_NAME'; end if;
 combined_phone:=public.lk_registry_union(array[dst.phone,src.phone],true);
 if length(combined_name)>160 or length(combined_phone)>160 then raise exception 'COMBINED_CONTACT_TOO_LONG';end if;
 if exists(select 1 from public.customer_registry_aliases where name_key=public.lk_registry_name(combined_name) and phone_key=public.lk_registry_phone(combined_phone) and customer_registry_id not in(p_source,p_target)) then raise exception 'DUPLICATE_RECORD';end if;
 original_dst:=dst;
 select jsonb_build_object('customer',to_jsonb(src),'sources',coalesce((select jsonb_agg(s) from public.customer_registry_sources s where customer_registry_id=p_source),'[]'::jsonb),'aliases',coalesce((select jsonb_agg(a) from public.customer_registry_aliases a where customer_registry_id=p_source),'[]'::jsonb)) into snapshot;
 update public.customer_registry_sources set customer_registry_id=p_target where customer_registry_id=p_source;
 get diagnostics moved=row_count;
 update public.customer_registry_aliases set customer_registry_id=p_target where customer_registry_id=p_source;
 update public.customer_registry set merged_into=p_target,updated_at=clock_timestamp() where id=p_source returning * into changed;
 update public.customer_registry set name=combined_name,phone=combined_phone,updated_at=clock_timestamp() where id=p_target returning * into dst;
 insert into public.customer_registry_aliases values(dst.name_key,dst.phone_key,p_target,now()) on conflict do nothing;
 insert into public.customer_registry_audit(customer_registry_id,actor_id,before_value,after_value,reason) values
 (p_source,p_owner,snapshot,to_jsonb(changed)||jsonb_build_object('moved_sources',moved),coalesce(nullif(trim(p_reason),''),'Reviewed duplicate merge')),
 (p_target,p_owner,to_jsonb(original_dst),to_jsonb(dst),coalesce(nullif(trim(p_reason),''),'Reviewed duplicate merge'));
 return to_jsonb(dst)||jsonb_build_object('moved_sources',moved);
end $function$;

CREATE OR REPLACE FUNCTION public.customer_registry_bulk_apply(p_owner uuid, p_rows jsonb, p_reason text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare item jsonb; current_row public.customer_registry; target_row public.customer_registry;
 source_id uuid; target_id uuid; changed integer:=0; merged integer:=0; moved integer:=0; result jsonb;
begin
 perform pg_advisory_xact_lock(7092601);
 if not exists(select 1 from public.profiles where id=p_owner and role='admin' and deleted_at is null and coalesce(deletion_status,'active')='active' and coalesce(approval_status,'approved')='approved') then raise exception 'FORBIDDEN'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'BULK_SELECTION_INVALID'; end if;
 if jsonb_array_length(p_rows) not between 1 and 100 or length(coalesce(p_reason,''))>500 then raise exception 'BULK_SELECTION_INVALID'; end if;
 if (select count(distinct x->>'id') from jsonb_array_elements(p_rows) x)<>jsonb_array_length(p_rows) then raise exception 'BULK_SELECTION_INVALID'; end if;
 -- Validate every selected version before moving any source or changing a field.
 for item in select value from jsonb_array_elements(p_rows) order by value->>'id' loop
  source_id:=(item->>'id')::uuid; target_id:=(item->>'target_id')::uuid;
  if source_id is null or target_id is null or not exists(select 1 from jsonb_array_elements(p_rows) x where x->>'id'=target_id::text and x->>'target_id'=target_id::text) then raise exception 'BULK_SELECTION_INVALID'; end if;
  select * into current_row from public.customer_registry where id=source_id for update;
  if current_row.id is null or current_row.merged_into is not null or current_row.updated_at is distinct from (item->>'updated_at')::timestamptz then raise exception 'RECORD_CHANGED'; end if;
  if current_row.customer_no in (1,2) and source_id<>target_id then raise exception 'RESERVED_CUSTOMER_ID'; end if;
  if source_id=target_id and ((item->>'customer_no')::bigint is null or (item->>'customer_no')::bigint not between 1 and 999999999 or length(trim(coalesce(item->>'name',''))) not between 1 and 160 or length(coalesce(item->>'phone',''))>160) then raise exception 'INVALID_CUSTOMER_ID'; end if;
 end loop;
 -- Merging first allows the surviving ID to adopt a reviewed source's contact.
 for item in select value from jsonb_array_elements(p_rows) where value->>'id'<>value->>'target_id' order by (value->>'customer_no')::bigint loop
  select * into current_row from public.customer_registry where id=(item->>'id')::uuid;
  select * into target_row from public.customer_registry where id=(item->>'target_id')::uuid;
  result:=public.customer_registry_merge(current_row.id,target_row.id,p_owner,current_row.updated_at,target_row.updated_at,p_reason);
  merged:=merged+1; moved:=moved+(result->>'moved_sources')::integer;
 end loop;
 for item in select value from jsonb_array_elements(p_rows) where value->>'id'=value->>'target_id' order by value->>'id' loop
  select * into current_row from public.customer_registry where id=(item->>'id')::uuid;
  -- Retain every merged name/phone even when an older client submits the old representative fields.
  if exists(select 1 from jsonb_array_elements(p_rows) x where x->>'target_id'=item->>'id' and x->>'id'<>item->>'id') then
   item:=item||jsonb_build_object('name',public.lk_registry_union(array[current_row.name,lk_private.excel_merge_name(item->>'name')]),'phone',public.lk_registry_union(array[current_row.phone,item->>'phone'],true));
  end if;
  if current_row.customer_no is distinct from (item->>'customer_no')::bigint or current_row.name is distinct from trim(item->>'name') or current_row.phone is distinct from trim(coalesce(item->>'phone','')) then
   perform public.customer_registry_change(current_row.id,p_owner,(item->>'customer_no')::bigint,item->>'name',coalesce(item->>'phone',''),p_reason,current_row.updated_at);
   changed:=changed+1;
  end if;
 end loop;
 return jsonb_build_object('updated_count',changed,'merged_count',merged,'moved_sources',moved);
end $function$;

CREATE OR REPLACE FUNCTION public.customer_registry_excel_preview(p_owner uuid, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
declare
  r record; ids uuid[]; group_ids uuid[]; group_no bigint; current_target uuid;
  final_name text; final_phone text; nk text; pk text; pair text; group_names text[];
  seen jsonb:='{}'::jsonb; results jsonb:='[]'::jsonb;
begin
  if not exists (select 1 from public.profiles p where p.id=p_owner and p.role='admin'
      and p.deleted_at is null and coalesce(p.deletion_status,'active')='active'
      and coalesce(p.approval_status,'approved')='approved') then
    raise exception 'FORBIDDEN';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'BULK_SELECTION_INVALID'; end if;
  if jsonb_array_length(p_rows) not between 1 and 1000 then raise exception 'BULK_SELECTION_INVALID'; end if;
  if exists (select 1 from jsonb_array_elements(p_rows) x where
      jsonb_typeof(x->'name') is distinct from 'string' or jsonb_typeof(x->'phone') is distinct from 'string'
      or (x->>'id') is null or (x->>'target_id') is null
      or x->>'id' <> ((x->>'id')::uuid)::text or x->>'target_id' <> ((x->>'target_id')::uuid)::text) then
    raise exception 'BULK_SELECTION_INVALID';
  end if;
  select array_agg((x->>'id')::uuid) into ids from jsonb_array_elements(p_rows) x;
  for r in
    with requested as (
      select x.*,count(*) over(partition by x.id) as copies,
        count(*) over(partition by x.target_id) as group_size
      from jsonb_to_recordset(p_rows) x(id uuid,target_id uuid,customer_no bigint,
        name text,phone text,updated_at timestamptz,version text)
    )
    select x.*,s.customer_no as original_no,s.name as original_name,s.phone as original_phone,
      s.updated_at as original_at,s.version as original_version
    from requested x left join lk_private.customer_registry_excel_state(p_owner,ids) s on s.id=x.id
    order by x.target_id,(x.id=x.target_id) desc,x.customer_no
  loop
    if r.copies<>1 or r.group_size>100 then raise exception 'BULK_SELECTION_INVALID:%',r.customer_no; end if;
    if r.original_no is null or r.updated_at is distinct from r.original_at
        or r.version is distinct from r.original_version then
      raise exception 'RECORD_CHANGED:%',coalesce(r.original_no,r.customer_no);
    end if;
    if r.customer_no is distinct from r.original_no then raise exception 'INVALID_CUSTOMER_ID:%',r.original_no; end if;
    if r.group_size>1 then
      if r.customer_no in (1,2) then raise exception 'RESERVED_CUSTOMER_ID:%',r.customer_no; end if;
      if r.name<>r.original_name or r.phone<>r.original_phone then
        raise exception 'BULK_SELECTION_INVALID:%',r.customer_no;
      end if;
    end if;
    if current_target is distinct from r.target_id then
      -- The first row in each group must be the survivor. This excludes chains,
      -- cycles, missing targets and merging into an unrelated edited row.
      if r.id<>r.target_id then raise exception 'BULK_SELECTION_INVALID:%',r.customer_no; end if;
      current_target:=r.target_id;
      group_no:=r.customer_no;
      group_ids:=array[r.id];
      group_names:='{}'::text[];
      final_name:=case when r.group_size=1 then btrim(r.name) else lk_private.excel_merge_name(r.name) end;
      final_phone:=case when r.group_size=1 then btrim(r.phone) else r.phone end;
      if r.group_size=1 and final_phone='' and btrim(r.original_phone)<>'' then
        raise exception 'INVALID_CUSTOMER_ID:%',group_no;
      end if;
    else
      if r.customer_no<group_no then raise exception 'LOWEST_CUSTOMER_ID_REQUIRED:%',r.customer_no; end if;
      group_ids:=array_append(group_ids,r.id);
      final_name:=public.lk_registry_union(array[final_name,lk_private.excel_merge_name(r.name)]);
      final_phone:=public.lk_registry_union(array[final_phone,r.phone],true);
    end if;
    if length(final_name)>160 or length(final_phone)>160 then
      if r.group_size>1 then raise exception 'COMBINED_CONTACT_TOO_LONG:%',group_no; end if;
      raise exception 'INVALID_CUSTOMER_ID:%',group_no;
    end if;
    if r.group_size>1 and cardinality(group_ids)=1 then continue; end if;
    if public.lk_customer_base_name(final_name) is null or final_name ~ '수취인[[:space:]]*불명' then
      raise exception 'UNKNOWN_CUSTOMER_NAME:%',group_no;
    end if;
    nk:=public.lk_registry_name(final_name);
    pk:=public.lk_registry_phone(final_phone);
    -- A prior intermediate alias is already protected by the time the next
    -- source reaches customer_registry_merge, even if no such alias exists yet.
    group_names:=array_append(group_names,nk);
    -- A tagged name must carry the same payer separation as its plain form.
    if r.group_size>1 then
      group_names:=group_names||array(select public.lk_registry_name(lk_private.excel_merge_name(z.name))
        from public.customer_registry z where z.id=any(group_ids) and z.name ~ '수취인[[:space:]]*불명');
    end if;
    if (select count(distinct k) from (
        select unnest(public.lk_registry_protection(group_ids)) as k union all
        select separation_key from public.customer_registry_separation_names where name_key=any(group_names)
      ) protections)>1 then
      raise exception 'SEPARATE_CUSTOMER_IDS:%',group_no;
    end if;
    -- Include intermediate names as the legacy merge saves an alias at every step.
    pair:=jsonb_build_array(nk,pk)::text;
    if ((seen ? pair) and seen->>pair<>current_target::text)
       or exists(select 1 from public.customer_registry_aliases a where a.name_key=nk and a.phone_key=pk
                 and a.customer_registry_id<>all(group_ids))
       or exists(select 1 from public.customer_registry c where c.name_key=nk and c.phone_key=pk
                 and c.merged_into is null and c.id<>all(group_ids)) then
      raise exception 'DUPLICATE_RECORD:%',group_no;
    end if;
    seen:=seen||jsonb_build_object(pair,current_target);
    if cardinality(group_ids)=r.group_size then
      results:=results||jsonb_build_array(jsonb_build_object('customer_no',group_no,
        'name',final_name,'phone',final_phone,'merged_count',r.group_size-1,
        'recovered',case when r.group_size>1 then coalesce((
          select jsonb_agg(to_jsonb(m) order by m.shipment_id) from lk_private.excel_recovered_plan(group_ids,group_no) m
        ),'[]'::jsonb) else '[]'::jsonb end));
    end if;
  end loop;
  return jsonb_build_object('rows',results);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow
  or numeric_value_out_of_range then raise exception 'BULK_SELECTION_INVALID';
end
$function$;

CREATE OR REPLACE FUNCTION public.customer_registry_excel_apply(p_owner uuid, p_rows jsonb, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
declare
  batch jsonb:='[]'::jsonb; members jsonb; result jsonb;
  reviewed jsonb; grp record; expected jsonb; changes integer:=0; merges integer:=0; moved integer:=0;
begin
  perform 1 from public.profiles p where p.id=p_owner and p.role='admin' and p.deleted_at is null
    and coalesce(p.deletion_status,'active')='active' and coalesce(p.approval_status,'approved')='approved'
    for share;
  if not found then raise exception 'FORBIDDEN'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'BULK_SELECTION_INVALID'; end if;
  if jsonb_array_length(p_rows) not between 1 and 1000 or length(coalesce(p_reason,''))>500 then
    raise exception 'BULK_SELECTION_INVALID';
  end if;
  perform pg_advisory_xact_lock(7092601);
  perform 1 from public.customer_registry c
    where c.id in (select (x->>'id')::uuid from jsonb_array_elements(p_rows) x)
    order by c.id for update;
  reviewed:=public.customer_registry_excel_preview(p_owner,p_rows);
  for grp in select (a->>'target_id')::uuid target, array_agg((a->>'id')::uuid) ids,
      min((a->>'customer_no')::bigint) num
    from jsonb_array_elements(p_rows) a group by 1 having count(*)>1 order by 3
  loop
    select e->'recovered' into expected from jsonb_array_elements(reviewed->'rows') e
      where (e->>'customer_no')::bigint=grp.num;
    if expected is distinct from coalesce((select e->'recovered' from jsonb_array_elements(p_rows) e
        where (e->>'id')::uuid=grp.target),'[]'::jsonb) then raise exception 'RECORD_CHANGED:%',grp.num; end if;
    if jsonb_array_length(expected)>0 then
      perform lk_private.excel_keep_history(grp.ids,grp.target,grp.num,expected);
    end if;
  end loop;

  -- One RPC, one transaction. Keep each survivor and its sources in the same
  -- legacy call. Any exception rolls back all previous calls and their audits.
  for members in
    select jsonb_agg(x order by (x->>'customer_no')::bigint)
    from jsonb_array_elements(p_rows) x group by x->>'target_id'
    order by min((x->>'customer_no')::bigint)
  loop
    if jsonb_array_length(batch)+jsonb_array_length(members)>100 then
      result:=public.customer_registry_bulk_apply(p_owner,batch,p_reason);
      changes:=changes+(result->>'updated_count')::int;
      merges:=merges+(result->>'merged_count')::int;
      moved:=moved+(result->>'moved_sources')::int;
      batch:='[]'::jsonb;
    end if;
    batch:=batch||members;
  end loop;
  result:=public.customer_registry_bulk_apply(p_owner,batch,p_reason);
  return jsonb_build_object('updated_count',changes+(result->>'updated_count')::int,
    'merged_count',merges+(result->>'merged_count')::int,
    'moved_sources',moved+(result->>'moved_sources')::int);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow
  or numeric_value_out_of_range then raise exception 'BULK_SELECTION_INVALID';
  when unique_violation then raise exception 'DUPLICATE_RECORD';
end
$function$;

CREATE OR REPLACE VIEW public.customer_registry_statement_mapping WITH (security_invoker=true) AS  SELECT s.id AS shipment_id,
    s.route,
    s.shipment_year,
    s.voyage,
    s.receipt_number AS current_receipt_number,
    s.consignee_name AS source_name,
    s.consignee_phone AS source_phone,
    r.id AS customer_registry_id,
    r.customer_no,
    r.name AS customer_name,
    r.phone AS customer_phone,
    lk_customer_statement_code(r.customer_no, false) AS customer_code,
    (s.consignee_name ~ '수취인[[:space:]]*불명'::text OR h.shipment_id is not null) AS is_unknown_name,
    lk_customer_statement_code(r.customer_no, lk_statement_special_prefix(s.consignee_name) OR h.shipment_id is not null) AS statement_customer_code,
    COALESCE(((lk_statement_special_prefix(s.consignee_name) OR h.shipment_id is not null) AND (EXISTS ( SELECT 1
           FROM customer_registry c
          WHERE ((c.merged_into IS NULL) AND (c.name !~ '수취인[[:space:]]*불명'::text) AND (lk_customer_statement_code(c.customer_no, false) = lk_customer_statement_code(r.customer_no, true)))))), false) AS statement_code_conflict
   FROM (((shipments s LEFT JOIN lk_private.excel_recipient_history h ON h.shipment_id=s.id)
     LEFT JOIN customer_registry_sources l ON (((l.source_kind = 'shipment'::text) AND (l.source_id = (s.id)::text))))
     LEFT JOIN customer_registry r ON (((r.id =
        CASE
            WHEN (h.shipment_id is not null AND h.customer_registry_id=l.customer_registry_id) THEN l.customer_registry_id
            WHEN lk_statement_special_prefix(s.consignee_name) THEN customer_registry_match(s.consignee_name, s.consignee_phone, true)
            ELSE l.customer_registry_id
        END) AND (r.merged_into IS NULL) AND (r.name !~ '수취인[[:space:]]*불명'::text))))
  WHERE ((s.deleted_at IS NULL) AND (s.deletion_requested_at IS NULL));

CREATE OR REPLACE VIEW public.customer_registry_source_status WITH (security_invoker=true) AS  WITH source AS (
         SELECT 'shipment'::text AS source_kind,
            (s_1.id)::text AS source_id,
            s_1.consignee_name AS name,
            COALESCE(s_1.consignee_phone, ''::text) AS phone,
            concat_ws(' · '::text, s_1.route, s_1.shipment_year, s_1.voyage, s_1.receipt_number, s_1.box_number) AS label
           FROM shipments s_1
          WHERE ((s_1.deleted_at IS NULL) AND (s_1.deletion_requested_at IS NULL))
        UNION ALL
         SELECT 'profile'::text AS text,
            (p.id)::text AS id,
            p.name,
            COALESCE(p.phone, ''::text) AS "coalesce",
            p.role
           FROM profiles p
          WHERE ((p.deleted_at IS NULL) AND (COALESCE(p.deletion_status, 'active'::text) = 'active'::text))
        )
 SELECT s.source_kind,
    s.source_id,
    r.id AS customer_registry_id,
    s.name,
    s.phone,
    s.label,
        CASE
            WHEN (s.source_kind = 'profile'::text) THEN (NOT lk_private.member_link_confirmed((s.source_id)::uuid, s.name, s.phone, r.id))
            WHEN ((r.phone ~ '[/,;\n\r]'::text) AND (s.name !~ '수취인[[:space:]]*불명'::text) AND (lk_registry_name(lk_customer_base_name(s.name)) = r.name_key) AND (lk_private.shipment_phone_matches(lk_customer_base_name(s.name), s.phone) = ARRAY[r.id])) THEN false
            ELSE (NOT (((lk_registry_name(lk_customer_base_name(s.name)) = r.name_key) AND (lk_registry_phone(s.phone) = r.phone_key)) OR (EXISTS ( SELECT 1
               FROM customer_registry_aliases a
              WHERE ((a.customer_registry_id = r.id) AND (a.name_key = ANY (ARRAY[lk_registry_name(s.name), lk_registry_name(lk_customer_base_name(s.name))])) AND (a.phone_key = lk_registry_phone(s.phone)))))))
        END AS mismatch,
    lk_customer_statement_code(r.customer_no, false) AS customer_code,
    lk_customer_statement_code(r.customer_no, (s.name ~ '수취인[[:space:]]*불명'::text OR h.shipment_id is not null)) AS statement_customer_code,
    (s.name ~ '수취인[[:space:]]*불명'::text OR h.shipment_id is not null) AS is_unknown_name
   FROM (((source s LEFT JOIN lk_private.excel_recipient_history h ON s.source_kind='shipment' and h.shipment_id::text=s.source_id)
     LEFT JOIN customer_registry_sources l USING (source_kind, source_id))
     JOIN customer_registry r ON ((r.id =
        CASE
            WHEN (h.shipment_id is not null AND h.customer_registry_id=l.customer_registry_id) THEN l.customer_registry_id
            WHEN ((s.source_kind = 'shipment'::text) AND (s.name ~ '수취인[[:space:]]*불명'::text OR h.shipment_id is not null)) THEN customer_registry_match(s.name, s.phone, true)
            ELSE l.customer_registry_id
        END)))
  WHERE ((r.merged_into IS NULL) AND (r.name !~ '수취인[[:space:]]*불명'::text));

CREATE OR REPLACE FUNCTION public.customer_registry_excel_snapshot(p_owner uuid, p_history boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
 SET "TimeZone" TO 'UTC'
AS $function$
declare result jsonb;
begin
  -- Check before evaluating either the source or audit view, even on an empty registry.
  if not exists (select 1 from public.profiles p where p.id=p_owner and p.role='admin'
      and p.deleted_at is null and coalesce(p.deletion_status,'active')='active'
      and coalesce(p.approval_status,'approved')='approved') then
    raise exception 'FORBIDDEN';
  end if;
  with registry as materialized (
    select * from lk_private.customer_registry_excel_state(p_owner,null)
  ), connected as materialized (
    select r.customer_no,s.source_kind as kind,s.label,s.name,s.phone,s.mismatch,
      s.statement_customer_code as cargo_code,s.is_unknown_name as was_unknown
    from public.customer_registry_source_status s join registry r on r.id=s.customer_registry_id
    where not exists (select 1 from public.customer_registry_sources a join registry z on z.id=a.customer_registry_id
      where a.source_kind=s.source_kind and a.source_id=s.source_id and z.name ~ '수취인[[:space:]]*불명')
    union all
    select r.customer_no,'shipment',concat_ws(' · ',s.route,s.shipment_year,s.voyage,s.receipt_number,s.box_number),
      s.consignee_name,coalesce(s.consignee_phone,''),true,public.lk_customer_statement_code(r.customer_no,true),true
    from registry r join public.customer_registry_sources a on r.id=a.customer_registry_id and a.source_kind='shipment'
    join public.shipments s on s.id::text=a.source_id
    where r.name ~ '수취인[[:space:]]*불명' and s.deleted_at is null and s.deletion_requested_at is null
  ), counts as (
    select customer_no, count(*) filter(where kind='shipment') as shipments,
      count(*) filter(where kind='profile') as members, count(*) filter(where mismatch) as mismatches
    from connected group by customer_no
  )
  select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(r)||jsonb_build_object(
      'shipments',coalesce(c.shipments,0),'members',coalesce(c.members,0),
      'mismatches',coalesce(c.mismatches,0)) order by r.customer_no),'[]'::jsonb),
    'sources',case when p_history then coalesce((select jsonb_agg(to_jsonb(s)
      order by s.customer_no,s.kind,s.label,s.name,s.phone) from connected s),'[]'::jsonb)
      else '[]'::jsonb end)
  into result from registry r left join counts c using(customer_no);
  -- Never serialize raw audit snapshots, embedded IDs, account data or actor IDs.
  if p_history then
    result:=result||jsonb_build_object('history',coalesce((
      select jsonb_agg(jsonb_build_object(
        'customer_no',r.customer_no,'at',a.created_at,
        'before_name',coalesce(a.before_value#>>'{customer,name}',a.before_value->>'name'),
        'before_phone',coalesce(a.before_value#>>'{customer,phone}',a.before_value->>'phone'),
        'after_name',a.after_value->>'name','after_phone',a.after_value->>'phone',
        'reason',regexp_replace(a.reason,'[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}','…','gi'),
        'merged_number',t.customer_no) order by a.created_at desc,a.id desc)
      from public.customer_registry_audit a join public.customer_registry r on r.id=a.customer_registry_id
      left join public.customer_registry t on t.id::text=a.after_value->>'merged_into'

    ),'[]'::jsonb));
  else
    result:=result||jsonb_build_object('history','[]'::jsonb);
  end if;
  return result;
end
$function$;

CREATE OR REPLACE FUNCTION public.lk_excel_identity_context(p_route_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object(
 'delivery_removals',(select coalesce(jsonb_agg(to_jsonb(r) order by r.source_no),'[]')
   from lk_private.base_delivery_removals r where r.route_key=p_route_key),
 'unused_customer_numbers',(select coalesce(jsonb_agg(n order by n),'[]') from (select n from generate_series(3,9999) n where not exists(select 1 from public.customer_registry r where r.customer_no=n) order by n limit 1000) available),
 'customers',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'customer_no',customer_no,'name',name,'phone',phone,'name_key',name_key,'phone_key',phone_key,
   'protected',r.id in (
     select c.id from public.customer_registry c join public.customer_registry_separation_names p using(name_key)
     union all
     select a.customer_registry_id from public.customer_registry_aliases a join public.customer_registry_separation_names p using(name_key)
   )) order by customer_no),'[]') from public.customer_registry r where merged_into is null and name !~ '수취인[[:space:]]*불명'),
 -- The workbook labels conflicting source pairs as requiring review. Do not
 -- promote these contacts to aliases used for delivery address confirmation.
 'sources',(select coalesce(jsonb_agg(to_jsonb(s)),'[]') from (
   select m.customer_no,m.source_name,m.source_phone
   from public.customer_registry_statement_mapping m
   join public.route_definitions rd on rd.display_name=m.route
   where rd.route_key=p_route_key and m.customer_no is not null
   union all
   select p.customer_no,p.source_name,p.source_phone from lk_private.shipment_phone_pairs(null) p
 ) s),
 'aliases',(select coalesce(jsonb_agg(to_jsonb(a)),'[]') from public.customer_registry_aliases a join public.customer_registry r on r.id=a.customer_registry_id where r.merged_into is null and r.name !~ '수취인[[:space:]]*불명'),
 'deliveries',(select coalesce(jsonb_agg(to_jsonb(d)||jsonb_build_object('fingerprint',public.lk_delivery_match_fingerprint(d)) order by source_row,id),'[]') from public.local_delivery_profiles d where active and route_key=p_route_key),
 'reviews',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from public.excel_delivery_match_reviews r where route_key=p_route_key));
$function$;

-- Synthetic smoke checks only. No contact, shipment or document writes.
do $check$
begin
  if lk_private.excel_merge_name('수취인 불명 / Sample Recipient') is distinct from 'Sample Recipient'
     or lk_private.excel_merge_name('히 수취인 불명 / ???') is distinct from ''
     or lk_private.excel_merge_name('Sample / Billing B') is distinct from 'Sample / Billing B'
     or public.lk_customer_statement_code(37,true) <> '9037'
     or public.lk_customer_statement_code(37,false) <> '0037'
     or public.lk_customer_statement_code(1037,true) <> '91037'
     or public.lk_uses_customer_id_receipts('kr_la_sea',2026,'09')
     or not public.lk_uses_customer_id_receipts('kr_la_sea',2026,'10')
     or public.lk_uses_customer_id_receipts('kr_la_air',2026,'18')
     or not public.lk_uses_customer_id_receipts('kr_la_air',2026,'19') then
    raise exception 'Excel customer history smoke check failed';
  end if;
  perform 1 from lk_private.excel_recovered_plan('{}'::uuid[],37);
end $check$;
