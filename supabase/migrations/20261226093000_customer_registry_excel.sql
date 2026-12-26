-- Customer registry workbook. Only the trusted server supplies the authenticated
-- owner. No privileges, profile fields, waybills or receipt numbers are edited.
-- Row versions include links: inserting an alias or attaching a shipment does
-- not necessarily advance customer_registry.updated_at.
create or replace function lk_private.customer_registry_excel_state(p_owner uuid, p_ids uuid[])
returns table(id uuid, customer_no bigint, name text, phone text, updated_at timestamptz,
              version text, protected boolean)
language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $$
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
      where r.merged_into is null and r.name !~ '수취인[[:space:]]*불명'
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
$$;

create or replace function public.customer_registry_excel_snapshot(p_owner uuid, p_history boolean default false)
returns jsonb language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $$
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
    select r.customer_no,s.source_kind as kind,s.label,s.name,s.phone,s.mismatch
    from public.customer_registry_source_status s join registry r on r.id=s.customer_registry_id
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
      where r.name !~ '수취인[[:space:]]*불명'
    ),'[]'::jsonb));
  else
    result:=result||jsonb_build_object('history','[]'::jsonb);
  end if;
  return result;
end
$$;

-- The preview is read-only. The write path repeats it under the same registry
-- lock as the existing single-customer, merge and automatic match functions.
create or replace function public.customer_registry_excel_preview(p_owner uuid, p_rows jsonb)
returns jsonb language plpgsql stable security invoker set search_path = '' set timezone = 'UTC'
as $$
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
      final_name:=case when r.group_size=1 then btrim(r.name) else r.name end;
      final_phone:=case when r.group_size=1 then btrim(r.phone) else r.phone end;
      if r.group_size=1 and final_phone='' and btrim(r.original_phone)<>'' then
        raise exception 'INVALID_CUSTOMER_ID:%',group_no;
      end if;
    else
      if r.customer_no<group_no then raise exception 'LOWEST_CUSTOMER_ID_REQUIRED:%',r.customer_no; end if;
      group_ids:=array_append(group_ids,r.id);
      final_name:=public.lk_registry_union(array[final_name,r.name]);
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
        'name',final_name,'phone',final_phone,'merged_count',r.group_size-1));
    end if;
  end loop;
  return jsonb_build_object('rows',results);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow
  or numeric_value_out_of_range then raise exception 'BULK_SELECTION_INVALID';
end
$$;

create or replace function public.customer_registry_excel_apply(p_owner uuid,p_rows jsonb,p_reason text)
returns jsonb language plpgsql security invoker set search_path = '' set timezone = 'UTC'
as $$
declare
  batch jsonb:='[]'::jsonb; members jsonb; result jsonb;
  changes integer:=0; merges integer:=0; moved integer:=0;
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
  perform public.customer_registry_excel_preview(p_owner,p_rows);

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
$$;

revoke all on function lk_private.customer_registry_excel_state(uuid,uuid[]),
  public.customer_registry_excel_snapshot(uuid,boolean),
  public.customer_registry_excel_preview(uuid,jsonb),
  public.customer_registry_excel_apply(uuid,jsonb,text) from public, anon, authenticated;
grant execute on function lk_private.customer_registry_excel_state(uuid,uuid[]),
  public.customer_registry_excel_snapshot(uuid,boolean),
  public.customer_registry_excel_preview(uuid,jsonb),
  public.customer_registry_excel_apply(uuid,jsonb,text) to service_role;
