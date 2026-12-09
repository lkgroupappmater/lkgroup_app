-- Share customer rules only in routes which have that BASE input section.
-- Existing route-specific row IDs, worksheet positions and voyage deltas are kept.
select pg_advisory_xact_lock(hashtextextended('lk:shared-laos-delivery', 0));

insert into lk_private.delivery_base_backups(migration,payload)
select '20261209_shared_base_detail',jsonb_build_object(
 'deliveries',(select jsonb_agg(to_jsonb(d) order by d.id) from public.local_delivery_profiles d),
 'remarks',(select jsonb_agg(to_jsonb(r) order by r.id) from public.customer_statement_share_rules r)
) on conflict(migration) do nothing;

create table lk_private.base_rule_sections (
  route_key text not null,
  section text not null check (section in ('province','city','remark')),
  populated boolean not null default false,
  primary key (route_key, section)
);
alter table lk_private.base_rule_sections enable row level security;
revoke all on lk_private.base_rule_sections from public, anon, authenticated;

-- Keep imported copies when an older BASE predates their arrival. An
-- explicit delete in management still propagates to participating routes.
create table lk_private.base_delivery_copies (
 profile_id bigint primary key references public.local_delivery_profiles(id) on delete cascade
);
create table lk_private.base_remark_copies (
 rule_id bigint primary key references public.customer_statement_share_rules(id) on delete cascade
);
alter table lk_private.base_delivery_copies enable row level security;
alter table lk_private.base_remark_copies enable row level security;
revoke all on lk_private.base_delivery_copies,lk_private.base_remark_copies from public,anon,authenticated;

insert into lk_private.base_rule_sections
  select distinct route_key,delivery_type from public.local_delivery_profiles where delivery_type in ('city','province')
  union select distinct route_key,'remark' from public.customer_statement_share_rules;

create function lk_private.base_rule_routes(p_section text)
returns table(route_key text) language sql stable set search_path='' as $$
 select r.route_key from public.route_definitions r
 where r.deleted_at is null and r.status='active' and (
   exists(select 1 from lk_private.base_rule_sections s
          where s.route_key=r.route_key and s.section=p_section)
   or exists(select 1 from public.shipment_excel_base_templates b
          where b.route_key=r.route_key and b.active
          and b.policy_summary->'integrity'->'base_rule_sections' ? p_section)
 );
$$;

-- Use the same exact registered aliases as the workbook's customer ID sheet.
-- No fuzzy name, phone suffix or row-number match can merge two customers.
create function lk_private.base_contact_key(p_name text,p_phone text)
returns text language sql stable set search_path='' as $$
 with k as (select public.lk_registry_name(p_name) n, public.lk_registry_phone(p_phone) p)
 select coalesce(
   (select 'id:'||r.id::text from public.customer_registry_aliases a
    join public.customer_registry r on r.id=a.customer_registry_id and r.merged_into is null
    where a.name_key=k.n and a.phone_key=k.p and k.n<>'' and (k.p<>'' or not exists(
       select 1 from public.customer_registry_aliases other join public.customer_registry reg on reg.id=other.customer_registry_id and reg.merged_into is null
       where other.name_key=k.n and reg.id<>r.id))),
   case when k.n<>'' and k.p<>'' then jsonb_build_array(k.n,k.p)::text end)
 from k;
$$;

create function lk_private.copy_base_delivery(
 s public.local_delivery_profiles, old_key text, old_type text, removing boolean, add_missing boolean, only_route text default null
) returns void language plpgsql set search_path='' as $$
declare target text; matched bigint; matches integer; incoming text; target_no integer;
        local_split boolean; has_section boolean;
begin
 incoming:=lk_private.base_contact_key(s.customer_name,s.phone);
 if incoming is null and old_key is null then return; end if;
 for target in select route_key from lk_private.base_rule_routes(old_type)
               union select route_key from lk_private.base_rule_routes(s.delivery_type) order by 1 loop
  if target=s.route_key or (only_route is not null and target<>only_route) then continue; end if;
  -- These two templates already share their complete worksheet and row numbering.
  if s.route_key in ('kr_la_air','kr_la_sea') and target in ('kr_la_air','kr_la_sea') then continue; end if;
  select min(d.id),count(*) into matched,matches from public.local_delivery_profiles d
    where d.route_key=target and (
     (d.delivery_type=old_type and lk_private.base_contact_key(d.customer_name,d.phone)=old_key)
     or (d.delivery_type=s.delivery_type and lk_private.base_contact_key(d.customer_name,d.phone)=incoming));
  if matches>1 then raise exception '동일 고객의 배송지가 여러 개입니다. 배송 목록의 고객 연결을 확인해 주세요.'; end if;
  select exists(select 1 from lk_private.base_rule_routes(s.delivery_type) r where r.route_key=target) into has_section;
  if removing or not has_section then
   if matched is not null then delete from public.local_delivery_profiles where id=matched; end if;
  elsif matched is not null then
   update public.local_delivery_profiles d set
    (customer_name,alternate_name,company_name,phone,phone_display,delivery_type,local_company,destination_address,paid_by,notes,preferred,active,updated_at)=
    (s.customer_name,s.alternate_name,s.company_name,s.phone,s.phone_display,s.delivery_type,s.local_company,s.destination_address,s.paid_by,s.notes,s.preferred,s.active,s.updated_at)
   where d.id=matched and
    row(d.customer_name,d.alternate_name,d.company_name,d.phone,d.phone_display,d.delivery_type,d.local_company,d.destination_address,d.paid_by,d.notes,d.preferred,d.active)
    is distinct from row(s.customer_name,s.alternate_name,s.company_name,s.phone,s.phone_display,s.delivery_type,s.local_company,s.destination_address,s.paid_by,s.notes,s.preferred,s.active);
  elsif add_missing and incoming is not null then
   local_split:=target in ('kr_la_air','kr_la_sea') or exists(
    select 1 from public.local_delivery_profiles d where d.route_key=target and
      (d.source_sheet in ('시내배송','지방배송') or d.source_no>=10000));
   if local_split and s.delivery_type='city' then
    select greatest(10000,coalesce(max(d.source_no) filter(where d.source_no between 10001 and 99999),10000))+1
      into target_no from public.local_delivery_profiles d where d.route_key=target;
   else
    select coalesce(max(d.source_no) filter(where d.source_no<10000),0)+1 into target_no
      from public.local_delivery_profiles d where d.route_key=target;
   end if;
   insert into public.local_delivery_profiles(route_key,source_no,original_source_no,source_sheet,customer_name,alternate_name,
      company_name,phone,phone_display,delivery_type,local_company,destination_address,paid_by,notes,preferred,active,updated_at)
   values(target,target_no,case when local_split then case when s.delivery_type='city' then target_no-10000 else target_no end end,
      case when local_split then case when s.delivery_type='city' then '시내배송' else '지방배송' end end,s.customer_name,s.alternate_name,
      s.company_name,s.phone,s.phone_display,s.delivery_type,s.local_company,s.destination_address,s.paid_by,s.notes,s.preferred,s.active,s.updated_at) returning id into matched;
   insert into lk_private.base_delivery_copies values(matched) on conflict do nothing;
  end if;
 end loop;
end $$;

create function lk_private.copy_base_remark(
 s public.customer_statement_share_rules, old_key text, removing boolean, add_missing boolean, only_route text default null
) returns void language plpgsql set search_path='' as $$
declare target text; matched bigint; matches integer; incoming text; target_no integer;
begin
 incoming:=lk_private.base_contact_key(s.customer_name,s.phone);
 if incoming is null and old_key is null then return; end if;
 for target in select r.route_key from lk_private.base_rule_routes('remark') r where r.route_key<>s.route_key and (only_route is null or r.route_key=only_route) order by 1 loop
  select min(d.id),count(*) into matched,matches from public.customer_statement_share_rules d where d.route_key=target
    and lk_private.base_contact_key(d.customer_name,d.phone) in(old_key,incoming);
  if matches>1 then raise exception '동일 고객의 Remark가 여러 개입니다. 고객 연결을 확인해 주세요.'; end if;
  if removing then
   if matched is not null then delete from public.customer_statement_share_rules where id=matched; end if;
  elsif matched is not null then
   update public.customer_statement_share_rules d set
    (customer_name,phone,phone_display,content,active,updated_at)=(s.customer_name,s.phone,s.phone_display,s.content,s.active,s.updated_at)
   where d.id=matched and row(d.customer_name,d.phone,d.phone_display,d.content,d.active)
     is distinct from row(s.customer_name,s.phone,s.phone_display,s.content,s.active);
  elsif add_missing and incoming is not null then
   select coalesce(max(d.source_no),0)+1 into target_no from public.customer_statement_share_rules d where d.route_key=target;
   insert into public.customer_statement_share_rules(route_key,source_no,customer_name,phone,phone_display,content,active,updated_at)
    values(target,target_no,s.customer_name,s.phone,s.phone_display,s.content,s.active,s.updated_at) returning id into matched;
   insert into lk_private.base_remark_copies values(matched) on conflict do nothing;
  end if;
 end loop;
end $$;

-- On the first upload of a section, fill in all customers already present
-- on a peer after preserving the new route's own imported row numbers.
create function lk_private.fill_base_sections(p_route text)
returns void language plpgsql set search_path='' as $$
declare t text; d public.local_delivery_profiles; s public.customer_statement_share_rules;
begin
 for t in update lk_private.base_rule_sections set populated=true
   where route_key=p_route and not populated returning section loop
  if t='remark' then
   for s in select distinct on (k) p.* from public.customer_statement_share_rules p
    join lk_private.base_rule_routes(t) a on a.route_key=p.route_key
    cross join lateral (select lk_private.base_contact_key(p.customer_name,p.phone) k) c
    where p.route_key<>p_route and k is not null and not exists(
     select 1 from public.customer_statement_share_rules b where b.route_key=p_route
       and lk_private.base_contact_key(b.customer_name,b.phone)=k)
    order by k,p.updated_at desc nulls last,p.route_key,p.id
   loop perform lk_private.copy_base_remark(s,null,false,true,p_route); end loop;
  else
   for d in select distinct on (k) p.* from public.local_delivery_profiles p
    join lk_private.base_rule_routes(t) a on a.route_key=p.route_key
    cross join lateral (select lk_private.base_contact_key(p.customer_name,p.phone) k) c
    where p.route_key<>p_route and p.delivery_type=t and k is not null and not exists(
     select 1 from public.local_delivery_profiles b where b.route_key=p_route and b.delivery_type=t
       and lk_private.base_contact_key(b.customer_name,b.phone)=k)
    order by k,p.updated_at desc nulls last,p.route_key,p.id
   loop perform lk_private.copy_base_delivery(d,null,t,false,true,p_route); end loop;
  end if;
 end loop;
end $$;

-- A BASE upload used to delete and reinsert every Remark, even when only its
-- text changed. Update by identity so peer routes never receive a spurious delete.
create function lk_private.import_base_remarks(p_route text,p_rows jsonb)
returns void language plpgsql set search_path='' as $$
declare r jsonb; k text; n integer; matched bigint; matches integer;
begin
 if p_rows is null then return; end if;
 insert into lk_private.base_rule_sections values(p_route,'remark') on conflict do nothing;
 if exists(select 1 from jsonb_array_elements(p_rows) x
           group by lk_private.base_contact_key(x->>'customer_name',x->>'phone') having count(*)>1)
    or exists(select 1 from jsonb_array_elements(p_rows) x where lk_private.base_contact_key(x->>'customer_name',x->>'phone') is null)
 then raise exception 'Remark 고객의 이름과 연락처 또는 중복 항목을 확인해 주세요.'; end if;
 delete from public.customer_statement_share_rules d where d.route_key=p_route and not exists(select 1 from lk_private.base_remark_copies c where c.rule_id=d.id) and not exists(
   select 1 from jsonb_array_elements(p_rows) x where lk_private.base_contact_key(x->>'customer_name',x->>'phone')=lk_private.base_contact_key(d.customer_name,d.phone));
 for r in select value from jsonb_array_elements(p_rows) loop
  k:=lk_private.base_contact_key(r->>'customer_name',r->>'phone');
  select min(d.id), count(*) into matched,matches from public.customer_statement_share_rules d where d.route_key=p_route and lk_private.base_contact_key(d.customer_name,d.phone)=k;
  if matches>1 then raise exception '동일 고객의 Remark가 여러 개입니다.'; end if;
  if matched is null then
   n:=(r->>'source_no')::integer;
   if n is null or exists(select 1 from public.customer_statement_share_rules d where d.route_key=p_route and d.source_no=n) then
    select coalesce(max(source_no),0)+1 into n from public.customer_statement_share_rules where route_key=p_route;
   end if;
   insert into public.customer_statement_share_rules(route_key,source_no,customer_name,phone,phone_display,content,active)
   values(p_route,n,r->>'customer_name',r->>'phone',r->>'phone_display',r->>'content',coalesce((r->>'active')::boolean,true));
  else
   update public.customer_statement_share_rules d set (customer_name,phone,phone_display,content,active,updated_at)=
     (r->>'customer_name',r->>'phone',r->>'phone_display',r->>'content',coalesce((r->>'active')::boolean,true),now())
   where d.id=matched and row(d.customer_name,d.phone,d.phone_display,d.content,d.active) is distinct from
     row(r->>'customer_name',r->>'phone',r->>'phone_display',r->>'content',coalesce((r->>'active')::boolean,true));
  end if;
 end loop;
end $$;

-- A one-sheet BASE must not remove the other delivery section. Older
-- clients lack a section list, so use the row types they actually supplied.
create function lk_private.base_delivery_import_rows(p_route text, p_rows jsonb, p_sections jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare types text[]; result jsonb; input jsonb; k text; matches integer;
        prior public.local_delivery_profiles; incoming_no integer;
begin
 if p_rows is null then return null; end if;
 if jsonb_typeof(p_rows) <> 'array' then raise exception '배송 목록 형식을 확인해 주세요.'; end if;
 if jsonb_typeof(p_sections)='array' then
  select array_agg(distinct t) into types from jsonb_array_elements_text(p_sections) t;
  if types is null or not types <@ array['province','city'] or exists(
    select 1 from jsonb_array_elements(p_rows) x where not (x->>'delivery_type'=any(types)))
  then raise exception 'BASE 배송 구간을 확인해 주세요.'; end if;
 elsif jsonb_array_length(p_rows)>0 then
  select array_agg(distinct x->>'delivery_type') into types from jsonb_array_elements(p_rows) x;
 else
  -- Older apps submitted an explicit empty array to clear the authored list.
  types:=array['province','city'];
 end if;
 insert into lk_private.base_rule_sections select p_route,t from unnest(types) t on conflict do nothing;
 select coalesce(jsonb_agg(to_jsonb(d)),'[]') into result from public.local_delivery_profiles d
   where d.route_key=p_route and (not (d.delivery_type=any(types)) or
    (exists(select 1 from lk_private.base_delivery_copies c where c.profile_id=d.id) and not exists(
       select 1 from jsonb_array_elements(p_rows) x where x->>'delivery_type'=d.delivery_type and
         lk_private.base_contact_key(x->>'customer_name',x->>'phone')=lk_private.base_contact_key(d.customer_name,d.phone))));
 for input in select value from jsonb_array_elements(p_rows) loop
  k:=lk_private.base_contact_key(input->>'customer_name',input->>'phone');
  incoming_no:=(input->>'source_no')::integer;
  select count(*),min(d.id) into matches,prior.id from public.local_delivery_profiles d
   where d.route_key=p_route and d.delivery_type=input->>'delivery_type' and
     lk_private.base_contact_key(d.customer_name,d.phone)=k;
  if matches>1 then raise exception '동일 고객의 배송지가 여러 개입니다.'; end if;
  if matches=1 then
   select * into prior from public.local_delivery_profiles d where d.id=prior.id;
   if incoming_no is distinct from prior.source_no then
    input:=input||jsonb_build_object('source_no',prior.source_no,'original_source_no',prior.original_source_no,
      'source_sheet',prior.source_sheet,'source_row',prior.source_row);
   end if;
  elsif exists(select 1 from public.local_delivery_profiles d where d.route_key=p_route and d.source_no=incoming_no
       and public.lk_registry_name(d.customer_name)<>public.lk_registry_name(input->>'customer_name')) then
   raise exception '배송 번호에 다른 고객이 등록되어 있습니다. 최신 BASE를 다운로드해 주세요.';
  end if;
  result:=result||jsonb_build_array(input);
 end loop;
 return result;
end $$;

do $$
declare definition text:=pg_get_functiondef('public.import_excel_workbook_policy(text,integer,text,text,jsonb)'::regprocedure);
 old_call text:=$old$public.lk_import_excel_base_rules_impl(p_route_key,nullif(p_rules->'deliveries','null'::jsonb),$old$;
 new_call text:=$new$public.lk_import_excel_base_rules_impl(p_route_key,lk_private.base_delivery_import_rows(p_route_key,nullif(p_rules->'deliveries','null'::jsonb),p_rules->'delivery_sections'),$new$;
begin
 if strpos(definition,old_call)=0 then raise exception 'Unrecognized BASE delivery importer'; end if;
 execute replace(definition,old_call,new_call);
end $$;

-- Substitute only the existing Remark import. All freight, discount and other
-- code in this independently maintained procedure stays at its deployed version.
do $$
declare definition text:=pg_get_functiondef('public.lk_import_excel_base_rules_impl(text,jsonb,jsonb,jsonb)'::regprocedure);
        original text:=$old$  if p_shares is not null then
    delete from public.customer_statement_share_rules where route_key=p_route_key;
    for r in select value from jsonb_array_elements(p_shares) loop
      insert into public.customer_statement_share_rules(route_key,source_no,customer_name,phone,phone_display,content,active)
      values(p_route_key,(r->>'source_no')::integer,r->>'customer_name',r->>'phone',r->>'phone_display',r->>'content',true);
    end loop;
  end if;$old$;
begin
 if strpos(definition,original)=0 then raise exception 'Unrecognized BASE Remark importer'; end if;
 execute replace(definition,original,'  perform lk_private.import_base_remarks(p_route_key,p_shares); perform lk_private.fill_base_sections(p_route_key);');
end $$;

-- No client roles can call the cross-route implementation directly.
revoke all on function lk_private.base_rule_routes(text),lk_private.base_contact_key(text,text),
 lk_private.copy_base_delivery(public.local_delivery_profiles,text,text,boolean,boolean,text),
 lk_private.copy_base_remark(public.customer_statement_share_rules,text,boolean,boolean,text),
 lk_private.fill_base_sections(text),lk_private.base_delivery_import_rows(text,jsonb,jsonb),lk_private.import_base_remarks(text,jsonb) from public, anon, authenticated;

create function lk_private.mirror_base_rule_detail() returns trigger
language plpgsql security definer set search_path='' as $$
declare src record; old_key text; old_type text; section text; removing boolean:=tg_op='DELETE';
begin
 if pg_trigger_depth()>1 then return null; end if;
 if removing then src:=old; else src:=new; end if;
 if not exists(select 1 from public.route_definitions r where r.route_key=src.route_key and r.deleted_at is null and r.status='active') then return null; end if;
 if auth.uid() is not null and not exists(select 1 from public.profiles where id=auth.uid() and role='admin'
   and coalesce(approval_status,'approved')='approved' and coalesce(deletion_status,'active')='active' and deleted_at is null)
 then raise exception '총괄 관리자 권한이 필요합니다.' using errcode='42501'; end if;
 if tg_op='UPDATE' and old.route_key is distinct from new.route_key then raise exception '공통 배송정보의 경로는 변경할 수 없습니다.'; end if;
 if tg_op='UPDATE' then
  if tg_table_name='local_delivery_profiles' then
   if row(old.customer_name,old.alternate_name,old.company_name,old.phone,old.phone_display,old.delivery_type,old.local_company,old.destination_address,old.paid_by,old.notes,old.preferred,old.active)
     is not distinct from row(new.customer_name,new.alternate_name,new.company_name,new.phone,new.phone_display,new.delivery_type,new.local_company,new.destination_address,new.paid_by,new.notes,new.preferred,new.active)
   then return null; end if;
  elsif row(old.customer_name,old.phone,old.phone_display,old.content,old.active)
    is not distinct from row(new.customer_name,new.phone,new.phone_display,new.content,new.active) then return null;
  end if;
 end if;
 if tg_table_name='local_delivery_profiles' then section:=src.delivery_type; else section:='remark'; end if;
 if not removing then insert into lk_private.base_rule_sections values(src.route_key,section) on conflict do nothing; end if;
 if tg_op<>'INSERT' then old_key:=lk_private.base_contact_key(old.customer_name,old.phone); end if;
 if tg_table_name='local_delivery_profiles' then
  if tg_op<>'INSERT' then old_type:=old.delivery_type; end if;
  perform lk_private.copy_base_delivery(src::public.local_delivery_profiles,old_key,coalesce(old_type,section),removing,true);
 else
  perform lk_private.copy_base_remark(src::public.customer_statement_share_rules,old_key,removing,true);
 end if;
 return null;
end $$;
revoke all on function lk_private.mirror_base_rule_detail() from public,anon,authenticated;

-- The existing delivery/policy statement locks and the Remark lock serialize
-- upload, direct edits and allocation of route-local numbers.
create trigger a_common_remark_lock before insert or update or delete on public.customer_statement_share_rules
 for each statement execute function lk_private.lock_common_delivery();

-- Reconcile the latest record for each identity and type. Never delete an
-- existing row to make initial lists agree; its route-specific ID may be in use.
do $$
declare d public.local_delivery_profiles; s public.customer_statement_share_rules;
begin
 for d in select distinct on (i.k,p.delivery_type) p.* from public.local_delivery_profiles p
   cross join lateral (select lk_private.base_contact_key(p.customer_name,p.phone) k) i
   join public.route_definitions rd on rd.route_key=p.route_key and rd.deleted_at is null and rd.status='active'
   where i.k is not null order by i.k,p.delivery_type,p.updated_at desc nulls last,p.route_key,p.id
 loop perform lk_private.copy_base_delivery(d,null,d.delivery_type,false,true); end loop;
 for s in select distinct on (i.k) p.* from public.customer_statement_share_rules p
   cross join lateral (select lk_private.base_contact_key(p.customer_name,p.phone) k) i
   join public.route_definitions rd on rd.route_key=p.route_key and rd.deleted_at is null and rd.status='active'
   where i.k is not null order by i.k,p.updated_at desc nulls last,p.route_key,p.id
 loop perform lk_private.copy_base_remark(s,null,false,true); end loop;
end $$;

-- The older sea/air trigger can create its other Korean copy during the
-- initial reconciliation. Mark those new IDs too.
insert into lk_private.base_delivery_copies
select p.id from public.local_delivery_profiles p where not exists (
 select 1 from lk_private.delivery_base_backups b, jsonb_array_elements(b.payload->'deliveries') r
 where b.migration='20261209_shared_base_detail' and (r->>'id')::bigint=p.id
) on conflict do nothing;

insert into lk_private.base_remark_copies
select p.id from public.customer_statement_share_rules p where not exists (
 select 1 from lk_private.delivery_base_backups b, jsonb_array_elements(b.payload->'remarks') r
 where b.migration='20261209_shared_base_detail' and (r->>'id')::bigint=p.id
) on conflict do nothing;

update lk_private.base_rule_sections set populated=true;

create function lk_private.register_workbook_sections() returns trigger
language plpgsql security definer set search_path='' as $$
declare authored jsonb:=new.policy_summary->'integrity'->'base_rule_sections';
begin
 if not new.active or jsonb_typeof(authored) is distinct from 'array' or not exists(
  select 1 from public.route_definitions r where r.route_key=new.route_key and r.deleted_at is null and r.status='active') then return null; end if;
 if not exists(select 1 from jsonb_array_elements_text(authored) t where t in ('city','province','remark')
   and not exists(select 1 from lk_private.base_rule_sections s where s.route_key=new.route_key and s.section=t and s.populated)) then return null; end if;
 perform pg_advisory_xact_lock(hashtextextended('lk:shared-laos-delivery',0));
 insert into lk_private.base_rule_sections(route_key,section)
  select new.route_key,t from jsonb_array_elements_text(authored) t where t in ('city','province','remark') on conflict do nothing;
 perform lk_private.fill_base_sections(new.route_key);
 return null;
end $$;
revoke all on function lk_private.register_workbook_sections() from public,anon,authenticated;
create trigger register_base_rule_sections after insert or update of active,policy_summary on public.shipment_excel_base_templates
 for each row execute function lk_private.register_workbook_sections();

create trigger shared_base_delivery_detail after insert or update or delete on public.local_delivery_profiles
 for each row execute function lk_private.mirror_base_rule_detail();
create trigger shared_base_remark_detail after insert or update or delete on public.customer_statement_share_rules
 for each row execute function lk_private.mirror_base_rule_detail();
