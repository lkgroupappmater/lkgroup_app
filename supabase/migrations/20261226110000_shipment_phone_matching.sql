-- Shipment intake only. Never add inferred contacts to account aliases.
-- NULL key enumerates the same pairs for administrator Excel lookups.
create or replace function lk_private.shipment_phone_pairs(p_name_key text)
returns table (customer_registry_id uuid, customer_no bigint, source_name text, source_phone text)
language sql stable set search_path = ''
as $$
  select c.id,c.customer_no,c.name,t.phone_key
  from public.customer_registry c
  cross join lateral unnest(public.lk_registry_tokens(c.phone,true)) t(phone_key)
  where c.merged_into is null and c.name !~ '수취인[[:space:]]*불명'
    and (p_name_key is null or c.name_key=p_name_key)
    and c.name_key<>'' and c.phone ~ E'[/,;\\n\\r]'
    and length(t.phone_key) between 5 and 16
    -- Existing full pairs and reviewed aliases have priority, including separate payers.
    and not exists (
      select 1 from public.customer_registry r
      where r.merged_into is null and r.name_key=c.name_key and r.phone_key=t.phone_key)
    and not exists (
      select 1 from public.customer_registry_aliases a
      join public.customer_registry r on r.id=a.customer_registry_id and r.merged_into is null
      where a.name_key=c.name_key and a.phone_key=t.phone_key);
$$;

-- Compare one complete incoming number, never a suffix, fragment or name alone.
-- Keep all candidates so an ambiguous pair does not create another customer.
create or replace function lk_private.shipment_phone_matches(p_name text, p_phone text)
returns uuid[] language sql stable set search_path = ''
as $$
  select case when p_phone ~ '^[+0-9().[:space:]-]+$'
    and length(public.lk_registry_phone(p_phone)) between 5 and 16 then
    array(select p.customer_registry_id
          from lk_private.shipment_phone_pairs(public.lk_registry_name(p_name)) p
          where p.source_phone=public.lk_registry_phone(p_phone))
  else '{}'::uuid[] end;
$$;

revoke all on function lk_private.shipment_phone_pairs(text),
  lk_private.shipment_phone_matches(text,text) from public,anon,authenticated;
grant execute on function lk_private.shipment_phone_pairs(text),
  lk_private.shipment_phone_matches(text,text) to service_role;

CREATE OR REPLACE FUNCTION public.admin_register_excel_customers(p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item jsonb; n text; p text; target uuid; created integer:=0;
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and role='admin' and deleted_at is null and coalesce(deletion_status,'active')='active' and coalesce(approval_status,'approved')='approved') then raise exception 'FORBIDDEN'; end if;
 if jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>5000 then raise exception 'INVALID_CUSTOMERS'; end if;
 perform pg_advisory_xact_lock(7092601);
 for item in select value from jsonb_array_elements(p_rows) loop
  n:=public.lk_customer_base_name(item->>'name');p:=coalesce(item->>'phone','');
  if n is null or length(n)>200 or length(p)>200 then continue; end if;
  target:=public.customer_registry_match(n,p,false);
  if target is null and cardinality(lk_private.shipment_phone_matches(n,p))=0 then
   insert into public.customer_registry(name,phone) values(n,p) returning id into target;
   insert into public.customer_registry_aliases values(public.lk_registry_name(n),public.lk_registry_phone(p),target,now()) on conflict do nothing;
   created:=created+1;
  end if;
 end loop;
 return jsonb_build_object('created',created);
end $function$;

CREATE OR REPLACE FUNCTION lk_private.register_shipment_customer()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare target uuid; matches uuid[]; n text:=public.lk_customer_base_name(new.consignee_name); unknown_name boolean:=coalesce(new.consignee_name,'') ~ '수취인[[:space:]]*불명';
begin
 if new.deleted_at is not null or n is null or (coalesce(new.recipient_unknown,false) and not unknown_name) then return new; end if;
 perform pg_advisory_xact_lock(7092601);
 -- Preserve normal customer links. Only a user edit that removes the unknown
 -- prefix may replace a legacy unknown-only link with the actual customer.
 if exists(select 1 from public.customer_registry_sources where source_kind='shipment' and source_id=new.id::text)
 and (unknown_name or exists(
  select 1 from public.customer_registry_sources s join public.customer_registry r on r.id=s.customer_registry_id
  where s.source_kind='shipment' and s.source_id=new.id::text and r.name !~ '수취인[[:space:]]*불명'
 )) then return new; end if;
 target:=public.customer_registry_match(new.consignee_name,new.consignee_phone,unknown_name);
 if target is null then
  if unknown_name then return new; end if;
  matches:=lk_private.shipment_phone_matches(n,new.consignee_phone);
  if cardinality(matches)>1 then return new; end if;
  target:=matches[1];
  if target is null then
   insert into public.customer_registry(name,phone) values(n,coalesce(new.consignee_phone,'')) returning id into target;
  end if;
 end if;
 -- A number added in column F remains removable. Only original full matches
 -- and new registrations continue to write permanent aliases.
 if not unknown_name and coalesce(cardinality(matches),0)=0 then
  insert into public.customer_registry_aliases values(public.lk_registry_name(n),public.lk_registry_phone(new.consignee_phone),target,now()) on conflict do nothing;
 end if;
 insert into public.customer_registry_sources values('shipment',new.id::text,target)
 on conflict(source_kind,source_id) do update set customer_registry_id=excluded.customer_registry_id;
 return new;
end $function$;

-- Excel context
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
 'customers',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'customer_no',customer_no,'name',name,'phone',phone,'name_key',name_key,'phone_key',phone_key) order by customer_no),'[]') from public.customer_registry where merged_into is null and name !~ '수취인[[:space:]]*불명'),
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

-- Keep the mismatch column consistent for newly linked ordinary shipments.
create or replace view public.customer_registry_source_status with (security_invoker=true) as
 WITH source AS (
         SELECT 'shipment'::text AS source_kind,
            s_1.id::text AS source_id,
            s_1.consignee_name AS name,
            COALESCE(s_1.consignee_phone, ''::text) AS phone,
            concat_ws(' · '::text, s_1.route, s_1.shipment_year, s_1.voyage, s_1.receipt_number, s_1.box_number) AS label
           FROM public.shipments s_1
          WHERE s_1.deleted_at IS NULL AND s_1.deletion_requested_at IS NULL
        UNION ALL
         SELECT 'profile'::text AS text,
            p.id::text AS id,
            p.name,
            COALESCE(p.phone, ''::text) AS "coalesce",
            p.role
           FROM public.profiles p
          WHERE p.deleted_at IS NULL AND COALESCE(p.deletion_status, 'active'::text) = 'active'::text
        )
 SELECT s.source_kind,
    s.source_id,
    r.id AS customer_registry_id,
    s.name,
    s.phone,
    s.label,
        CASE
            WHEN s.source_kind = 'profile'::text THEN NOT lk_private.member_link_confirmed(s.source_id::uuid, s.name, s.phone, r.id)
            WHEN r.phone ~ E'[/,;\\n\\r]' AND s.name !~ '수취인[[:space:]]*불명'
              AND public.lk_registry_name(public.lk_customer_base_name(s.name)) = r.name_key
              AND lk_private.shipment_phone_matches(public.lk_customer_base_name(s.name),s.phone) = array[r.id]
              THEN false
            ELSE NOT (public.lk_registry_name(public.lk_customer_base_name(s.name)) = r.name_key AND public.lk_registry_phone(s.phone) = r.phone_key OR (EXISTS ( SELECT 1
               FROM public.customer_registry_aliases a
              WHERE a.customer_registry_id = r.id AND (a.name_key = ANY (ARRAY[public.lk_registry_name(s.name), public.lk_registry_name(public.lk_customer_base_name(s.name))])) AND a.phone_key = public.lk_registry_phone(s.phone))))
        END AS mismatch,
    public.lk_customer_statement_code(r.customer_no, false) AS customer_code,
    public.lk_customer_statement_code(r.customer_no, s.name ~ '수취인[[:space:]]*불명'::text) AS statement_customer_code,
    s.name ~ '수취인[[:space:]]*불명'::text AS is_unknown_name
   FROM source s
     LEFT JOIN public.customer_registry_sources l USING (source_kind, source_id)
     JOIN public.customer_registry r ON r.id =
        CASE
            WHEN s.source_kind = 'shipment'::text AND s.name ~ '수취인[[:space:]]*불명'::text THEN public.customer_registry_match(s.name, s.phone, true)
            ELSE l.customer_registry_id
        END
  WHERE r.merged_into IS NULL AND r.name !~ '수취인[[:space:]]*불명'::text;
