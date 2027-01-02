-- Shared by the website and Flutter; approvers remain distinct from submitters.
create or replace function lk_private.recipient_actor_has_role(variadic permitted text[])
returns boolean language sql stable security invoker set search_path = '' as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = any(permitted)
      and p.approval_status = 'approved' and p.deletion_status = 'active'
      and p.deleted_at is null
  );
$$;
revoke all on function lk_private.recipient_actor_has_role(text[]) from public, anon, authenticated;

create or replace function public.admin_resolve_unknown_recipient_from_search(
  p_shipment_id bigint, p_consignee_name text, p_consignee_phone text, p_notes text default ''
) returns void language plpgsql security definer set search_path = '' as $$
declare
  shipment public.shipments%rowtype;
begin
  if not lk_private.recipient_actor_has_role('staff', 'admin') then
    raise exception '직원 또는 총괄 권한이 필요합니다.' using errcode = '42501';
  end if;
  if btrim(coalesce(p_consignee_name,'')) = '' and btrim(coalesce(p_consignee_phone,'')) = '' then
    raise exception '이름 또는 연락처 중 하나 이상 입력해 주세요.';
  end if;
  select * into shipment from public.shipments where id = p_shipment_id for update;
  if not found or not public.lk_cargo_needs_owner_check(shipment) then
    raise exception '현재 수취인 확인이 필요한 화물을 찾을 수 없습니다.';
  end if;
  -- Standard shipment locks and normalization still apply; this action does not approve claims.
  update public.shipments set consignee_name = btrim(coalesce(p_consignee_name,'')),
    consignee_phone = btrim(coalesce(p_consignee_phone,'')), notes = coalesce(p_notes,shipment.notes),
    recipient_unknown = false, manual_uncertain = false, updated_at = now()
    where id = p_shipment_id;
  perform public.normalize_shipment_batch(shipment.route, shipment.shipment_year, shipment.voyage);
end $$;

create or replace function public.create_invoice_correction_request(
  p_shipment_id bigint, p_invoice_suffix text, p_claimant_name text, p_claimant_phone text, p_note text default ''
) returns bigint language plpgsql security definer set search_path = '' as $$
declare
  requester uuid := auth.uid();
  suffix text := regexp_replace(lower(coalesce(p_invoice_suffix,'')), '[^a-z0-9]', '', 'g');
  request_id bigint;
begin
  if not lk_private.recipient_actor_has_role('member', 'staff') then
    raise exception '승인된 회원 또는 직원 계정이 필요합니다.' using errcode = '42501';
  end if;
  if length(suffix) not between 4 and 32 then
    raise exception '송장번호 뒤 4~32자리를 입력해 주세요.';
  end if;
  if nullif(btrim(p_claimant_name),'') is null or length(public.only_digits(coalesce(p_claimant_phone,''))) < 8 then
    raise exception '수취인 이름과 연락처를 정확히 입력해 주세요.';
  end if;
  perform 1 from public.shipments s where s.id = p_shipment_id and s.deleted_at is null
    and s.deletion_requested_at is null
    and right(regexp_replace(lower(coalesce(s.invoice_number,'')), '[^a-z0-9]', '', 'g'),length(suffix)) = suffix
    for share;
  if not found then
    raise exception '송장번호가 일치하는 화물을 찾을 수 없습니다.';
  end if;

  -- requester_id identifies the signed-in submitter, even when entering a customer's details.
  insert into public.invoice_correction_requests
    (shipment_id, requester_id, invoice_suffix, claimant_name, claimant_phone, note)
  values (p_shipment_id, requester, suffix, btrim(p_claimant_name), btrim(p_claimant_phone), coalesce(p_note,''))
  on conflict (shipment_id,requester_id) where (status='pending') do nothing
  returning id into request_id;
  if request_id is null then raise exception '이미 관리자 확인 대기 중인 요청이 있습니다.'; end if;
  return request_id;
end $$;

CREATE OR REPLACE FUNCTION public.admin_list_invoice_correction_requests()
 RETURNS TABLE(request_id bigint, shipment_id bigint, route text, shipment_year integer, voyage text, box_number text, invoice_number text, current_name text, current_phone text, claimant_name text, claimant_phone text, requester_email text, note text, data_locked boolean, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not lk_private.recipient_actor_has_role('admin') then
    raise exception '관리자(총괄) 권한이 필요합니다.' using errcode='42501';
  end if;

  return query
  select
    r.id,
    r.shipment_id,
    s.route,
    s.shipment_year,
    s.voyage,
    s.box_number,
    s.invoice_number,
    s.consignee_name,
    s.consignee_phone,
    r.claimant_name,
    r.claimant_phone,
    coalesce(p.email, ''),
    r.note,
    s.data_locked,
    r.created_at
  from public.invoice_correction_requests r
  join public.shipments s on s.id = r.shipment_id
  left join public.profiles p on p.id = r.requester_id
  where r.status = 'pending'
  order by r.created_at;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_list_unknown_recipient_claims()
 RETURNS TABLE(claim_id bigint, shipment_id bigint, route text, shipment_year integer, voyage text, box_number text, invoice_number text, current_unknown_name text, current_unknown_phone text, claimant_name text, claimant_phone text, requester_email text, note text, data_locked boolean, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not lk_private.recipient_actor_has_role('admin') then
    raise exception '관리자(총괄) 권한이 필요합니다.' using errcode='42501';
  end if;

  return query
  select
    c.id,
    c.shipment_id,
    s.route,
    s.shipment_year,
    s.voyage,
    s.box_number,
    s.invoice_number,
    s.consignee_name,
    s.consignee_phone,
    c.claimant_name,
    c.claimant_phone,
    coalesce(p.email, ''),
    c.note,
    s.data_locked,
    c.created_at
  from public.unknown_recipient_claims c
  join public.shipments s on s.id = c.shipment_id
  left join public.profiles p on p.id = c.requester_id
  where c.status = 'pending'
  order by c.created_at;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_review_invoice_correction_request(p_request_id bigint, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_request public.invoice_correction_requests%rowtype;
begin
  if not lk_private.recipient_actor_has_role('admin') then
    raise exception '관리자(총괄) 권한이 필요합니다.' using errcode='42501';
  end if;
  if p_action is null or p_action not in ('approve', 'reject') then
    raise exception '처리 방식이 올바르지 않습니다.';
  end if;

  select * into v_request
  from public.invoice_correction_requests
  where id = p_request_id and status = 'pending'
  for update;

  if not found then
    raise exception '대기 중인 요청을 찾을 수 없습니다.';
  end if;

  if p_action = 'approve' then
    update public.shipments
    set consignee_name = btrim(v_request.claimant_name),
        consignee_phone = btrim(v_request.claimant_phone),
        recipient_unknown = false,
        manual_uncertain = false,
        recipient_unknown_confirmed_at = case when recipient_unknown then now() else recipient_unknown_confirmed_at end,
        recipient_unknown_confirmed_by = case when recipient_unknown then auth.uid() else recipient_unknown_confirmed_by end,
        updated_at = now()
    where id = v_request.shipment_id;
  end if;

  update public.invoice_correction_requests
  set status = case when p_action = 'approve' then 'approved' else 'rejected' end,
      reviewed_by = auth.uid(),
      reviewed_at = now()
  where id = p_request_id;

  if p_action = 'approve' then
    update public.invoice_correction_requests
    set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now()
    where shipment_id = v_request.shipment_id
      and id <> p_request_id
      and status = 'pending';
  end if;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_review_unknown_recipient_claim(p_claim_id bigint, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.unknown_recipient_claims%rowtype;
  s public.shipments%rowtype;
  next_receipt text;
begin
  if not lk_private.recipient_actor_has_role('admin') then
    raise exception '관리자(총괄) 권한이 필요합니다.' using errcode='42501';
  end if;

  if p_action is null or p_action not in ('approve','reject') then
    raise exception '처리 방식이 올바르지 않습니다.';
  end if;

  select * into c
  from public.unknown_recipient_claims
  where id = p_claim_id
    and status = 'pending'
  for update;

  if not found then
    raise exception '대기 중인 요청을 찾을 수 없습니다.';
  end if;

  select * into s from public.shipments where id = c.shipment_id for update;
  if not found then
    raise exception '화물을 찾을 수 없습니다.';
  end if;

  if p_action = 'reject' then
    update public.unknown_recipient_claims
    set status='rejected', reviewed_by=auth.uid(), reviewed_at=now()
    where id=p_claim_id;
    return;
  end if;

  next_receipt := public.next_receipt_after_last(
    s.route, s.shipment_year, s.voyage
  );

  update public.shipments
  set
    consignee_name = '수취인 불명 / ' || btrim(c.claimant_name),
    consignee_phone = btrim(c.claimant_phone),
    receipt_number = next_receipt,
    recipient_unknown = false,
    recipient_unknown_confirmed_at = now(),
    recipient_unknown_confirmed_by = auth.uid()
  where id = c.shipment_id;

  update public.unknown_recipient_claims
  set status='approved', reviewed_by=auth.uid(), reviewed_at=now()
  where id=p_claim_id;

  -- 같은 화물에 다른 회원이 올린 중복 대기 요청은 자동 거절.
  update public.unknown_recipient_claims
  set status='rejected', reviewed_by=auth.uid(), reviewed_at=now()
  where shipment_id = c.shipment_id
    and id <> p_claim_id
    and status='pending';
end;
$function$
;

revoke all on function public.admin_resolve_unknown_recipient_from_search(bigint,text,text,text),
  public.create_invoice_correction_request(bigint,text,text,text,text),
  public.admin_list_invoice_correction_requests(), public.admin_list_unknown_recipient_claims(),
  public.admin_review_invoice_correction_request(bigint,text), public.admin_review_unknown_recipient_claim(bigint,text)
  from public, anon;
grant execute on function public.admin_resolve_unknown_recipient_from_search(bigint,text,text,text),
  public.create_invoice_correction_request(bigint,text,text,text,text),
  public.admin_list_invoice_correction_requests(), public.admin_list_unknown_recipient_claims(),
  public.admin_review_invoice_correction_request(bigint,text), public.admin_review_unknown_recipient_claim(bigint,text)
  to authenticated;

