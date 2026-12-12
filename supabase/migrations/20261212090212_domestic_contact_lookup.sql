-- The domestic-tracking Edge function supplies the authenticated account id.
-- No client role can invoke this RPC or choose the account used for a lookup.
create function lk_private.domestic_contact_matches(
  names text[], contact_phone text, wanted_name text, wanted_phone text
) returns boolean language sql immutable set search_path = '' as $$
  select (wanted_name = '' or exists (
    select from unnest(names) n where strpos(public.normalize_person_name(n), wanted_name) > 0
  )) and (wanted_phone = '' or exists (
    select from regexp_split_to_table(coalesce(contact_phone,''), '[/／,;；|[:cntrl:]]+') as ph
    where strpos(public.lk_registry_phone(ph),wanted_phone)>0
  ))
$$;
revoke all on function lk_private.domestic_contact_matches(text[],text,text,text) from public, anon, authenticated;

create function public.domestic_contact_parcel_groups(
  p_owner uuid, p_name text, p_phone text, p_route text default null,
  p_year integer default null, p_voyage text default null, p_page integer default 0
) returns table(group_key text, parcel_ids uuid[])
language plpgsql stable security definer set search_path = '' as $$
declare
  actor public.profiles%rowtype;
  wanted_name text := public.normalize_person_name(p_name);
  wanted_phone text := public.lk_registry_phone(p_phone);
  operator boolean;
  approved_aliases text[] := '{}';
  owner_name text;
  owner_phone text;
begin
  if (wanted_name = '' and wanted_phone = '') or
     (wanted_name <> '' and (length(regexp_replace(wanted_name,'[[:space:]]','','g')) < 2 or
         length(p_name) > 160 or wanted_name !~ '[[:alnum:]]')) or
     (coalesce(p_phone,'') <> '' and (length(p_phone) > 40 or btrim(p_phone) !~ '^\+?[0-9 ().-]+$'
         or length(regexp_replace(p_phone,'[^0-9]','','g')) not between 4 and 15)) or
     p_page is null or p_page not between 0 and 10000 or
     (p_year is not null and p_year not between 1900 and 2200) or
     length(p_route)>160 or length(p_voyage)>40 then
    raise exception 'INVALID_CONTACT_SEARCH' using errcode='22023';
  end if;
  select * into actor from public.profiles p where p.id=p_owner and p.deleted_at is null
    and coalesce(p.approval_status,'') not in ('pending','rejected')
    and coalesce(p.deletion_status,'') not in ('pending','deleted')
    and p.role in ('admin','staff','partner','member');
  if not found then return; end if;
  operator := actor.role in ('admin','staff','partner');
  if not operator then approved_aliases := lk_private.approved_member_company_aliases(p_owner); end if;
  owner_name := lower(regexp_replace(coalesce(actor.name,''),'[[:space:]]','','g'));
  owner_phone := right(regexp_replace(coalesce(actor.phone,''),'[^0-9]','','g'),8);

  return query
  with scoped as (
    select p as parcel, coalesce(p.link_route,p.statement_route,s.route) route,
      coalesce(p.link_year,p.statement_year,s.shipment_year) yr,
      coalesce(p.link_voyage,p.statement_voyage,s.voyage) voyage,
      coalesce(p.link_receipt_number,p.statement_receipt) receipt,
      (p.link_scope='statement' or p.statement_route is not null) is_statement,
      s.id direct_id, s.consignee_name, s.consignee_phone, s.customer_id,
      g.company_name, g.primary_name
    from public.domestic_parcels p
    left join public.shipments s on s.id=p.shipment_id
      and s.deleted_at is null and s.deletion_requested_at is null and s.excel_removed_at is null
    left join public.customer_identity_groups g on g.id=s.customer_identity_group_id and g.active
    where (p.shipment_id is null or s.id is not null)
      and (p_route is null or coalesce(p.link_route,p.statement_route,s.route)=p_route)
      and (p_year is null or coalesce(p.link_year,p.statement_year,s.shipment_year)=p_year)
      and (p_voyage is null or public.domestic_receipt_key(coalesce(p.link_voyage,p.statement_voyage,s.voyage))=public.domestic_receipt_key(p_voyage))
  ), matched as (
    select (x.parcel).id, (x.parcel).created_at, public.domestic_parcel_group_key(x.parcel) k
    from scoped x
    left join lateral (
      -- Mirror resolveStatement: numeric receipt aliases may identify a statement
      -- only when every linked shipment belongs to one unambiguous statement.
      select count(*) n, count(distinct public.domestic_receipt_key(s.receipt_number)) scopes,
        bool_and(coalesce(s.customer_id=p_owner,false)
          or coalesce(lk_private.company_tokens(s.consignee_name) && approved_aliases,false)
          or (owner_name <> '' and length(owner_phone)=8 and
            owner_name=lower(regexp_replace(coalesce(s.consignee_name,''),'[[:space:]]','','g')) and
            owner_phone=right(regexp_replace(coalesce(s.consignee_phone,''),'[^0-9]','','g'),8))) owns_all,
        bool_or(s.excel_removed_at is null and lk_private.domestic_contact_matches(
          array[s.consignee_name,g.primary_name,g.company_name],s.consignee_phone,wanted_name,wanted_phone)) contact_hit
      from public.shipments s left join public.customer_identity_groups g
        on g.id=s.customer_identity_group_id and g.active
      where x.is_statement and s.route=x.route and s.shipment_year=x.yr
        and s.deleted_at is null and s.deletion_requested_at is null
        and public.domestic_receipt_key(s.voyage)=public.domestic_receipt_key(x.voyage)
        and (public.domestic_receipt_key(s.receipt_number)=public.domestic_receipt_key(x.receipt)
          or (public.domestic_receipt_key(x.receipt) ~ '^[0-9]+$' and
            regexp_replace(public.domestic_receipt_key(s.receipt_number),'^[A-Z]+','')=public.domestic_receipt_key(x.receipt)))
    ) st on x.is_statement
    where (operator or case when x.is_statement then st.n between 1 and 500 and st.scopes=1 and st.owns_all
      else coalesce(x.customer_id=p_owner,false)
        or coalesce(lk_private.company_tokens(x.consignee_name) && approved_aliases,false)
        or (owner_name <> '' and length(owner_phone)=8
          and owner_name=lower(regexp_replace(coalesce(x.consignee_name,(x.parcel).receiver_name,''),'[[:space:]]','','g'))
          and owner_phone=right(regexp_replace(coalesce(x.consignee_phone,(x.parcel).receiver_phone,''),'[^0-9]','','g'),8))
      end)
      and (lk_private.domestic_contact_matches(array[(x.parcel).receiver_name],
             (x.parcel).receiver_phone,wanted_name,wanted_phone)
        or (x.direct_id is not null and lk_private.domestic_contact_matches(
           array[x.consignee_name,x.primary_name,x.company_name],x.consignee_phone,wanted_name,wanted_phone))
        or (st.scopes=1 and st.contact_hit))
  ), pages as (
    select m.k,max(m.created_at) latest from matched m group by m.k
      order by latest desc,m.k limit 11 offset 10*p_page
  )
  select page.k, array(select m.id from matched m where m.k=page.k order by m.created_at,m.id limit 201)
    from pages page order by page.latest desc,page.k;
end
$$;
revoke all on function public.domestic_contact_parcel_groups(uuid,text,text,text,integer,text,integer) from public, anon, authenticated;
grant execute on function public.domestic_contact_parcel_groups(uuid,text,text,text,integer,text,integer) to service_role;
