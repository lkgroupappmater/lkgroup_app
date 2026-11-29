-- The account's two lookup identities are private and independent of customer codes.
create function lk_private.cargo_contact_phone(value text)
returns text language sql immutable set search_path = '' as $$
  select case when btrim(value) ~ '^[+0-9][0-9(). +\-]*$'
    and length(public.lk_registry_phone(value)) between 8 and 15
    then public.lk_registry_phone(value) end
$$;
create function lk_private.cargo_contact_name(value text)
returns text language sql immutable set search_path = '' as $$
  select case when btrim(value) <> '' and value !~ '[?*]'
    and public.normalize_person_name(value) not in ('-', 'unknown', '수취인 불명', '수령인 불명', '수취인불명', '수령인불명')
    then public.normalize_person_name(value) end
$$;

create table lk_private.member_cargo_contacts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  sender_name text not null, sender_phone text not null,
  receiver_name text not null, receiver_phone text not null,
  check (length(sender_name) <= 120 and length(sender_phone) <= 32 and
    ((sender_name = '' and sender_phone = '') or
     (lk_private.cargo_contact_name(sender_name) is not null and lk_private.cargo_contact_phone(sender_phone) is not null))),
  check (length(receiver_name) <= 120 and length(receiver_phone) <= 32 and
    ((receiver_name = '' and receiver_phone = '') or
     (lk_private.cargo_contact_name(receiver_name) is not null and lk_private.cargo_contact_phone(receiver_phone) is not null)))
);
alter table lk_private.member_cargo_contacts enable row level security;
revoke all on lk_private.member_cargo_contacts from public, anon, authenticated;

create function lk_private.capture_signup_cargo_contacts()
returns trigger language plpgsql security definer set search_path = '' as $$
declare c jsonb := new.raw_user_meta_data -> 'cargo_contacts';
begin
  if coalesce(new.raw_user_meta_data->>'requested_role','member') = 'member' then
    insert into lk_private.member_cargo_contacts values (new.id,
      btrim(coalesce(c->>'sender_name','')), btrim(coalesce(c->>'sender_phone','')),
      btrim(coalesce(c->>'receiver_name','')), btrim(coalesce(c->>'receiver_phone','')));
  end if;
  -- Keep the signup payload out of subsequent auth tokens and profile edits.
  update auth.users set raw_user_meta_data = raw_user_meta_data - 'cargo_contacts' where id = new.id;
  return new;
end $$;
create trigger capture_signup_cargo_contacts after insert on auth.users for each row
when (new.raw_user_meta_data ? 'cargo_contacts') execute function lk_private.capture_signup_cargo_contacts();

create function public.my_member_cargo_contacts()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select to_jsonb(c) - 'user_id' from lk_private.member_cargo_contacts c
    join public.profiles p on p.id = c.user_id where p.id = (select auth.uid())
    and p.role = 'member' and p.approval_status = 'approved' and p.deletion_status = 'active'), '{}'::jsonb)
$$;
create function public.save_member_cargo_contacts(p_sender_name text, p_sender_phone text, p_receiver_name text, p_receiver_phone text)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if not exists (select from public.profiles p where p.id = uid and p.role = 'member'
    and p.approval_status = 'approved' and p.deletion_status = 'active') then
    raise exception 'Active member required' using errcode = '42501';
  end if;
  insert into lk_private.member_cargo_contacts values (uid,
    btrim(coalesce(p_sender_name,'')), btrim(coalesce(p_sender_phone,'')),
    btrim(coalesce(p_receiver_name,'')), btrim(coalesce(p_receiver_phone,'')))
  on conflict (user_id) do update set sender_name = excluded.sender_name, sender_phone = excluded.sender_phone,
    receiver_name = excluded.receiver_name, receiver_phone = excluded.receiver_phone;
end $$;

-- Return customer-facing cargo fields only. Existing statement, company, correction
-- and customer-ID permissions continue to be checked by their original endpoints.
create function public.lookup_member_contact_cargo(p_route text default '', p_year integer default null,
  p_voyage text default '', p_box_number text default '', p_invoice text default '',
  p_recipient text default '', p_phone text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  profile public.profiles%rowtype;
  invoice text := regexp_replace(lower(coalesce(p_invoice,'')), '[^a-z0-9]', '', 'g');
  contact_name text := public.normalize_person_name(p_recipient);
  phone_digits text := public.only_digits(p_phone);
  result jsonb;
begin
  select * into profile from public.profiles p where p.id = uid and p.role = 'member'
    and p.approval_status = 'approved' and p.deletion_status = 'active';
  if not found then raise exception 'Active member required' using errcode = '42501'; end if;
  if btrim(coalesce(p_invoice,'')) <> '' then
    if length(invoice) not between 4 and 32 then
      raise exception '송장번호는 영문·숫자 4~32자로 입력해 주세요.' using errcode = '22023';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text, 16039));
    if (select count(*) from public.invoice_suffix_search_audit a where a.requester_id = uid
        and a.queried_at >= now() - interval '1 hour') >= 30 then
      raise exception '송장번호 검색 횟수를 초과했습니다. 잠시 후 다시 시도해 주세요.';
    end if;
    insert into public.invoice_suffix_search_audit(requester_id) values (uid);
  elsif not exists (select from lk_private.member_cargo_contacts c
      where c.user_id = uid and (c.sender_name <> '' or c.receiver_name <> '')) then
    return '[]'::jsonb;
  end if;

  with account_pairs as materialized (
    select lk_private.cargo_contact_name(n) n, lk_private.cargo_contact_phone(p) p, bool_or(sender_or_account) sender_or_account
      from (select profile.name, profile.phone, true union all
        select c.sender_name,c.sender_phone,true from lk_private.member_cargo_contacts c where c.user_id = uid union all
        select c.receiver_name,c.receiver_phone,false from lk_private.member_cargo_contacts c where c.user_id = uid) v(n,p,sender_or_account)
      where lk_private.cargo_contact_name(n) is not null and lk_private.cargo_contact_phone(p) is not null
      group by 1,2
  ), scoped as not materialized (
    select s.id,s.route,s.shipment_year,s.voyage,s.box_number,s.invoice_number,s.consignee_name,s.consignee_phone,
      s.quantity,s.weight_kg,s.length_cm,s.width_cm,s.height_cm,s.received_at,s.status,s.recipient_unknown,
      lk_private.cargo_contact_name(s.consignee_name) n, lk_private.cargo_contact_phone(s.consignee_phone) p,
      nullif(ltrim(btrim(s.voyage),'0'),'') voyage_key,
      regexp_replace(lower(s.invoice_number),'[^a-z0-9]','','g') tracking
    from public.shipments s where s.deleted_at is null and s.deletion_requested_at is null and s.excel_removed_at is null
    and (coalesce(p_route,'') = '' or s.route = p_route) and (p_year is null or s.shipment_year = p_year)
    and (coalesce(p_voyage,'') = '' or ltrim(btrim(s.voyage),'0') = ltrim(btrim(p_voyage),'0'))
  ), suffix_hits as materialized (
    select s.id,s.route,s.shipment_year,s.voyage_key,s.n,s.p,s.recipient_unknown,s.tracking = invoice exact
    from scoped s where invoice <> '' and right(s.tracking,length(invoice)) = invoice
      and strpos(lower(coalesce(s.box_number,'')), lower(coalesce(p_box_number,''))) > 0
  ), anchors as materialized (
    select h.* from suffix_hits h where h.exact or not exists (select from suffix_hits e where e.exact)
  ), groups as (
    select distinct a.route,a.shipment_year,a.voyage_key,a.n,a.p from anchors a
    where not coalesce(a.recipient_unknown,false) and a.n is not null and a.p is not null
      and btrim(a.route) <> '' and a.shipment_year is not null and a.voyage_key is not null
      and a.voyage_key !~* '^(x+|[-?*]+|unknown)$'
      and (a.exact or not exists (select from anchors other
            where other.recipient_unknown or (other.route,other.shipment_year,other.voyage_key,other.n,other.p)
              is distinct from (a.route,a.shipment_year,a.voyage_key,a.n,a.p)))
  ), direct as (
    select a.id from anchors a order by a.exact desc, a.shipment_year desc nulls last,a.id desc limit 20
  ), matches as (
    select s.*, d.id is not null direct_hit,
      exists(select from account_pairs k where k.n = s.n and k.p = s.p)
        and not coalesce(s.recipient_unknown,false) as linked
    from scoped s left join direct d on d.id = s.id
    where (invoice = '' and strpos(lower(coalesce(s.box_number,'')),lower(coalesce(p_box_number,''))) > 0)
       or d.id is not null or (not coalesce(s.recipient_unknown,false) and exists
          (select from groups g where (g.route,g.shipment_year,g.voyage_key,g.n,g.p)
                                    = (s.route,s.shipment_year,s.voyage_key,s.n,s.p)))
  ), visible as (
    select m.* from matches m where invoice <> '' or (m.linked and (
      ((contact_name = '' or strpos(m.n,contact_name) > 0) and
       (phone_digits = '' or right(public.only_digits(m.consignee_phone),length(phone_digits)) = phone_digits
          or m.p = lk_private.cargo_contact_phone(p_phone)))
      or exists (select from account_pairs a where a.sender_or_account and (contact_name = '' or contact_name = a.n)
             and (phone_digits = '' or lk_private.cargo_contact_phone(p_phone) = a.p))))
    order by m.direct_hit desc,m.shipment_year desc nulls last,m.received_at desc nulls last,m.id desc
    limit case when invoice = '' then 500 end
  )
  select coalesce(jsonb_agg(to_jsonb(v) order by v.direct_hit desc,v.shipment_year desc nulls last,
      v.received_at desc nulls last,v.id desc), '[]'::jsonb) into result from (
    select v.id,v.route,v.shipment_year,v.voyage,v.box_number,
      case when v.linked then v.invoice_number when v.direct_hit then '••••' || invoice else '••••' end invoice_number,
      case when v.linked then v.consignee_name when v.recipient_unknown then '수취인 불명'
        else public.lk_mask_recipient_name(v.consignee_name) end consignee_name,
      case when v.linked then v.consignee_phone else public.lk_mask_recipient_phone(v.consignee_phone) end consignee_phone,
      v.quantity,v.weight_kg,v.length_cm,v.width_cm,v.height_cm,v.received_at,v.status,v.recipient_unknown,
      not v.linked invoice_suffix_match, v.direct_hit, true contact_lookup,
      (v.direct_hit and not v.linked and exists (select from public.invoice_correction_requests r
          where r.shipment_id = v.id and r.requester_id = uid and r.status = 'pending')) correction_pending
    from visible v
  ) v;
  return result;
end $$;
revoke all on function lk_private.capture_signup_cargo_contacts(), lk_private.cargo_contact_name(text),
  lk_private.cargo_contact_phone(text) from public,anon,authenticated;
revoke all on function public.my_member_cargo_contacts(), public.save_member_cargo_contacts(text,text,text,text),
  public.lookup_member_contact_cargo(text,integer,text,text,text,text,text) from public,anon;
grant execute on function public.my_member_cargo_contacts(), public.save_member_cargo_contacts(text,text,text,text),
  public.lookup_member_contact_cargo(text,integer,text,text,text,text,text) to authenticated;
