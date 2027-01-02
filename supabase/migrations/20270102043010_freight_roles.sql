-- Partners manage cargo intake; staff and administrators manage source workbooks,
-- discount rules and final decisions on requests to delete cargo.
CREATE OR REPLACE FUNCTION public.is_active_freight_staff()
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid()) AND p.role IN ('admin','staff')
      AND p.deleted_at IS NULL AND coalesce(p.approval_status,'approved') = 'approved'
      AND coalesce(p.deletion_status,'active') = 'active'
  );
$$;
REVOKE ALL ON FUNCTION public.is_active_freight_staff() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_active_freight_staff() TO authenticated, service_role;

-- Preserve the existing read policy for discount calculations; constrain writes.
ALTER POLICY customer_rules_staff_admin_write ON public.customer_rate_overrides
  TO authenticated USING ((SELECT public.is_active_freight_staff()))
  WITH CHECK ((SELECT public.is_active_freight_staff()));

ALTER POLICY "excel template managers read" ON public.shipment_excel_templates
  TO authenticated USING ((SELECT public.is_active_freight_staff()));
ALTER POLICY "excel template managers insert" ON public.shipment_excel_templates
  TO authenticated WITH CHECK ((SELECT public.is_active_freight_staff()));
ALTER POLICY "excel template managers update" ON public.shipment_excel_templates
  TO authenticated USING ((SELECT public.is_active_freight_staff()))
  WITH CHECK ((SELECT public.is_active_freight_staff()));
ALTER POLICY "excel base templates managers read" ON public.shipment_excel_base_templates
  TO authenticated USING ((SELECT public.is_active_freight_staff()));
ALTER POLICY "excel base templates managers insert" ON public.shipment_excel_base_templates
  TO authenticated WITH CHECK ((SELECT public.is_active_freight_staff()));
ALTER POLICY "excel base templates managers update" ON public.shipment_excel_base_templates
  TO authenticated USING ((SELECT public.is_active_freight_staff()))
  WITH CHECK ((SELECT public.is_active_freight_staff()));

-- There are no direct client DELETE grants on logistics source tables. Maintain
-- that rule and remove non-row privileges not covered by row-level policies.
REVOKE TRUNCATE ON public.customer_rate_overrides, public.shipment_excel_templates,
  public.shipment_excel_base_templates, public.shipment_excel_source_files FROM PUBLIC, anon, authenticated;

ALTER POLICY "excel managers read template objects" ON storage.objects TO authenticated
  USING (bucket_id='shipment-excel-templates' AND (SELECT public.is_active_freight_staff()));
ALTER POLICY "excel managers upload template objects" ON storage.objects TO authenticated
  WITH CHECK (bucket_id='shipment-excel-templates' AND (SELECT public.is_active_freight_staff()));
ALTER POLICY "excel managers update template objects" ON storage.objects TO authenticated
  USING (bucket_id='shipment-excel-templates' AND (SELECT public.is_active_freight_staff()))
  WITH CHECK (bucket_id='shipment-excel-templates' AND (SELECT public.is_active_freight_staff()));
ALTER POLICY "excel managers read export objects" ON storage.objects TO authenticated
  USING (bucket_id='shipment-excel-exports' AND (
    (SELECT public.is_active_freight_staff()) OR (
      split_part(name,'/',1)='partner-cargo' AND split_part(name,'/',2)=(SELECT auth.uid())::text
      AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=(SELECT auth.uid())
        AND p.role='partner' AND p.approval_status='approved'
        AND coalesce(p.deletion_status,'active')='active' AND p.deleted_at IS NULL)
    )
  ));
CREATE OR REPLACE FUNCTION public.admin_confirm_discount_rule(p_id bigint, p_customer_name text, p_company_name text, p_phone text, p_group_name text, p_discount_percent numeric, p_notes text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_phone text:=public.normalize_phone(p_phone);
begin
  if not public.is_active_freight_staff() then
    raise exception 'not authorized' using errcode='42501';
  end if;
  if v_phone='' then
    raise exception '전화번호를 입력해야 할인 고객으로 확정할 수 있습니다.';
  end if;
  if p_discount_percent is null or p_discount_percent<0 or p_discount_percent>1 then
    raise exception '할인율은 0~100%% 범위여야 합니다.';
  end if;

  update public.customer_rate_overrides
  set customer_name=btrim(coalesce(p_customer_name,'')),
      company_name=btrim(coalesce(p_company_name,'')),
      phone=v_phone,
      phone_display=btrim(coalesce(p_phone,'')),
      group_name=btrim(coalesce(p_group_name,'')),
      discount_percent=p_discount_percent,
      notes=btrim(coalesce(p_notes,'')),
      active=true
  where id=p_id;

  if not found then
    raise exception '할인 규칙을 찾지 못했습니다.';
  end if;

  IF public.current_role()='admin' THEN
    PERFORM public.admin_refresh_shipment_special_notes();
  ELSE
    -- Staff may confirm this customer's rule without rewriting locked cargo.
    UPDATE public.shipments AS s
    SET special_note_auto=public.compute_shipment_special_note(s.route,s.consignee_name,s.consignee_phone)
    WHERE NOT coalesce(s.data_locked,false)
      AND public.normalize_phone(s.consignee_phone)=v_phone
      AND s.special_note_auto IS DISTINCT FROM public.compute_shipment_special_note(s.route,s.consignee_name,s.consignee_phone);
  END IF;
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_discount_rules_with_identity()
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_active_freight_staff() then
    raise exception '관리자 권한이 필요합니다.';
  end if;

  return query
  select to_jsonb(r) ||
         jsonb_build_object(
           'statement_mode',
           coalesce(g.statement_mode,r.statement_mode,'separate')
         )
  from public.customer_rate_overrides r
  left join public.customer_identity_groups g on g.id=r.customer_group_id
  order by r.route_key,r.group_name,r.customer_name,r.id;
end
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_customer_statement_mode(p_name text, p_company text, p_phone text, p_mode text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_gid bigint;
begin
  if not public.is_active_freight_staff() then
    raise exception '관리자 권한이 필요합니다.';
  end if;
  if p_mode not in ('combined','separate') then
    raise exception '명세서 방식이 올바르지 않습니다.';
  end if;

  v_gid := coalesce(
    public.resolve_customer_identity_group(p_name,p_phone),
    public.resolve_customer_identity_group(p_company,p_phone)
  );

  if v_gid is not null then
    update public.customer_identity_groups
       set statement_mode=p_mode,updated_at=now()
     where id=v_gid;
  end if;

  return v_gid;
end
$function$;

CREATE OR REPLACE FUNCTION public.manager_cancel_shipment_deletion(p_shipment_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_row public.shipments%rowtype;
  v_prefix text;
  v_current_number integer;
  v_next_number integer;
  v_digits integer;
  v_new_box text;
  v_conflict boolean := false;
begin
  if not public.is_active_freight_staff() then
    raise exception 'not authorized';
  end if;

  select *
  into v_row
  from public.shipments
  where id = p_shipment_id
    and deletion_requested_at is not null
  for update;

  if not found then
    raise exception 'pending shipment not found';
  end if;

  -- 원래 박스번호가 활성 화물에 이미 사용 중인지 확인합니다.
  select exists(
    select 1
    from public.shipments s
    where s.id <> v_row.id
      and s.route = v_row.route
      and s.shipment_year = v_row.shipment_year
      and lpad(regexp_replace(coalesce(s.voyage,''), '[^0-9]', '', 'g'), 2, '0')
          = lpad(regexp_replace(coalesce(v_row.voyage,''), '[^0-9]', '', 'g'), 2, '0')
      and lower(trim(coalesce(s.box_number,'')))
          = lower(trim(coalesce(v_row.box_number,'')))
      and s.deletion_requested_at is null
  )
  into v_conflict;

  if v_conflict then
    -- 박스번호의 끝 숫자를 기준으로 prefix / 자릿수를 유지합니다.
    v_prefix := regexp_replace(coalesce(v_row.box_number,''), '[0-9]+$', '');
    v_digits := greatest(
      3,
      length(coalesce(substring(v_row.box_number from '([0-9]+)$'), ''))
    );

    select coalesce(max(
      nullif(
        substring(s.box_number from '([0-9]+)$'),
        ''
      )::integer
    ), 0)
    into v_current_number
    from public.shipments s
    where s.route = v_row.route
      and s.shipment_year = v_row.shipment_year
      and lpad(regexp_replace(coalesce(s.voyage,''), '[^0-9]', '', 'g'), 2, '0')
          = lpad(regexp_replace(coalesce(v_row.voyage,''), '[^0-9]', '', 'g'), 2, '0')
      and s.deletion_requested_at is null
      and s.box_number like v_prefix || '%';

    v_next_number := v_current_number + 1;
    v_new_box := v_prefix || lpad(v_next_number::text, v_digits, '0');

    update public.shipments
    set box_number = v_new_box,
        import_key = trim(v_row.route) || '|' ||
                     coalesce(v_row.shipment_year::text, '') || '|' ||
                     lpad(regexp_replace(coalesce(v_row.voyage,''), '[^0-9]', '', 'g'), 2, '0') || '|' ||
                     v_new_box,
        deletion_requested_at = null,
        deletion_requested_by = null,
        excel_removed_at = null
    where id = p_shipment_id;
  else
    update public.shipments
    set import_key = concat(v_row.route,'|',v_row.shipment_year,'|',v_row.voyage,'|',v_row.box_number),
        deletion_requested_at = null,
        deletion_requested_by = null,
        excel_removed_at = null
    where id = p_shipment_id;
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.manager_delete_shipment_now(p_shipment_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_active_freight_staff() then
    raise exception 'not authorized';
  end if;

  delete from public.shipments
  where id = p_shipment_id
    and deletion_requested_at is not null;

  if not found then
    raise exception 'pending shipment not found';
  end if;
end;
$function$;

-- Shipment edits have a separate, existing row permission for partners. A
-- request may set deletion_requested_at; clearing a request or marking a row
-- deleted is a staff decision, including when a direct row patch is used.
CREATE OR REPLACE FUNCTION lk_private.guard_shipment_deletion_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_active_freight_staff() THEN
    IF TG_OP='DELETE' THEN
      RAISE EXCEPTION 'not authorized' USING ERRCODE='42501';
    ELSIF (OLD.deletion_requested_at IS NOT NULL AND NEW.deletion_requested_at IS NULL)
       OR OLD.deleted_at IS DISTINCT FROM NEW.deleted_at THEN
      RAISE EXCEPTION 'not authorized' USING ERRCODE='42501';
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION lk_private.guard_shipment_deletion_decision() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS freight_shipment_deletion_decision ON public.shipments;
CREATE TRIGGER freight_shipment_deletion_decision
BEFORE UPDATE OF deleted_at,deletion_requested_at OR DELETE ON public.shipments
FOR EACH ROW EXECUTE FUNCTION lk_private.guard_shipment_deletion_decision();
