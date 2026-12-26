-- Read-only preflight for an authenticated voyage import. The selected pair is
-- supplied to the existing preview / approval flow; no alias or ID is written here.
create or replace function lk_private.excel_phone_gap(entered text, registered text)
returns boolean language plpgsql immutable strict set search_path = '' as $$
declare i int := 1; j int;
begin
  if length(entered)<6 or length(registered) not between 8 and 16
     or length(registered)-length(entered) not in (1,2) then return false; end if;
  for j in 1..length(registered) loop
    if substr(registered,j,1)=substr(entered,i,1) then i:=i+1; end if;
    if i>length(entered) then return true; end if;
  end loop;
  return false;
end $$;
revoke all on function lk_private.excel_phone_gap(text,text) from public, anon, authenticated;

create or replace function public.review_excel_customers(p_rows jsonb)
returns jsonb language plpgsql stable security definer set search_path='' set statement_timeout='12s' as $$
declare result jsonb;
begin
  if auth.uid() is null or not exists (
    select from public.profiles p where p.id=auth.uid() and p.role in ('admin','staff')
      and p.deleted_at is null and coalesce(p.deletion_status,'active')='active'
      and coalesce(p.approval_status,'approved')='approved'
  ) then raise exception 'FORBIDDEN' using errcode='42501'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'INVALID_CUSTOMERS'; end if;
  if jsonb_array_length(p_rows)>1000 or exists(
    select from jsonb_array_elements(p_rows) e where jsonb_typeof(e)<>'object'
      or jsonb_typeof(e->'name') not in ('string','null') or jsonb_typeof(e->'phone') not in ('string','null')
      or length(e->>'name')>200 or length(e->>'phone')>200
  ) then raise exception 'INVALID_CUSTOMERS'; end if;
  if p_rows='[]'::jsonb then return '{"groups":[]}'::jsonb; end if;

  with raw as materialized (
    select btrim(coalesce(e->>'name','')) nm,btrim(coalesce(e->>'phone','')) ph,
      min(ix-1) k, array_agg(ix-1 order by ix) indices
    from jsonb_array_elements(p_rows) with ordinality t(e,ix) group by 1,2
  ), input as materialized (
    select r.*, public.lk_registry_name(b.n) nk,public.lk_registry_phone(r.ph) pk,
      case when public.lk_statement_special_prefix(r.nm) then
        substr(r.nm,1,strpos(r.nm,'/'))||' ' else '' end prefix
    from raw r cross join lateral (select public.lk_customer_base_name(r.nm) n) b
    where b.n is not null and b.n !~ '수취인[[:space:]]*불명'
  ), registry as materialized (
    select c.id,c.customer_no,c.name,coalesce(c.phone,'') phone,c.name_key nk,c.phone_key pk
    from public.customer_registry c where c.merged_into is null
      and c.name !~ '수취인[[:space:]]*불명' and c.name_key<>''
  ), pairs as materialized (
    select id,nk,pk from registry union
    select a.customer_registry_id,a.name_key,a.phone_key from public.customer_registry_aliases a
      join registry r on r.id=a.customer_registry_id
  ), known as (
    -- Respect a unique exact pair, a confirmed alias and a single number from
    -- a multi-phone registration, just as the existing allocation paths do.
    select i.k from input i join pairs a on a.nk=i.nk and a.pk=i.pk
      group by i.k having count(*)=1
    union all
    select i.k from input i join lk_private.shipment_phone_pairs(null) p
      on p.source_phone=i.pk and public.lk_registry_name(p.source_name)=i.nk
      where i.ph ~ '^[+0-9().[:space:]-]+$' group by i.k having count(*)=1
  ), pending as materialized (
    select i.* from input i where not exists(select from known k where k.k=i.k)
  ), reg_names as materialized (
    select id,nk from pairs where nk<>'' and nk !~ '[?*＊？]|수취인불명'
    union
    select r.id,t from registry r cross join lateral unnest(public.lk_registry_tokens(r.name,false)) t
      where length(t)>=2 and t !~ '[?*＊？]|수취인불명'
  ), reg_phones as materialized (
    select distinct r.id,public.lk_registry_phone(t) pk from registry r
      cross join lateral regexp_split_to_table(r.phone,'[/,;|[:cntrl:]]+') t
      where t ~ '^[+0-9().[:space:]-]+$' and length(public.lk_registry_phone(t)) between 8 and 16
        and public.lk_registry_phone(t) !~ '^(.)\1+$'
  ), entered as materialized (
    select distinct i.k,public.lk_registry_phone(t) pk from pending i
      cross join lateral regexp_split_to_table(i.ph,'[/,;|[:cntrl:]]+') t
      where t ~ '^[+0-9().[:space:]-]+$' and length(public.lk_registry_phone(t)) between 6 and 16
        and public.lk_registry_phone(t) !~ '^(.)\1+$'
  ), by_name as materialized (
    select i.k,n.id from pending i join reg_names n on n.nk=i.nk
    union
    select i.k,n.id from pending i cross join lateral unnest(string_to_array(i.nk,'/')) s
      join reg_names n on n.nk=s where i.nk like '%/%' and length(s)>=2
  ), hits as (
    select n.k,n.id,case when exists(
      select from entered e join reg_phones rp on rp.id=n.id
      where e.k=n.k and lk_private.excel_phone_gap(e.pk,rp.pk)
    ) then 1 else 3 end priority from by_name n
    union all
    select e.k,rp.id,2 from entered e join reg_phones rp on rp.pk=e.pk
    union all
    select i.k,p.id,0 from pending i join pairs p on p.nk=i.nk and p.pk=i.pk
  ), distinct_hits as materialized (
    select k,id,min(priority) priority from hits group by 1,2
  ), protected as materialized (
    select distinct a.id from pairs a join public.customer_registry_separation_names s on s.name_key=a.nk
  ), ranked as (
    select i.k,h.priority,c.customer_no,c.name,c.phone,
      (count(*) over(partition by i.k)>1 or p.id is not null or
       exists(select from public.customer_registry_separation_names s where s.name_key=i.nk)) caution,
      row_number() over(partition by i.k order by h.priority,c.customer_no) pos
    from distinct_hits h join pending i using(k) join registry c on c.id=h.id
    left join protected p on p.id=c.id
    where length(i.prefix||c.name)<=200 and public.lk_customer_base_name(c.name)=c.name
      -- An ambiguous destination cannot reliably be selected by contact.
      and not exists(select from pairs a where a.nk=c.nk and a.pk=c.pk and a.id<>c.id)
  ), options as (
    select r.k,bool_or(r.caution) caution,
      jsonb_agg(jsonb_build_object('customer_no',r.customer_no,'name',i.prefix||r.name,
        'phone',r.phone,'protected',r.caution,
        'reason',case r.priority when 0 then 'exact' when 1 then 'missing_digits'
                             when 2 then 'same_phone' else 'same_name' end) order by r.pos) candidates
    from ranked r join pending i using(k) where r.pos<=8 group by r.k
  )
  select jsonb_build_object('groups',coalesce(jsonb_agg(jsonb_build_object(
    'indices',i.indices,'name',i.nm,'phone',i.ph,'protected',o.caution,
    'candidates',o.candidates) order by i.k),'[]'::jsonb))
    into result from options o join pending i using(k);
  return result;
end $$;
revoke all on function public.review_excel_customers(jsonb) from public, anon, authenticated;
grant execute on function public.review_excel_customers(jsonb) to authenticated;
