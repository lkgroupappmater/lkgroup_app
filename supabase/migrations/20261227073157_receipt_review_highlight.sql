-- Per-box workbook formatting. BASE rows have no shipments or shared color policy.
alter table public.shipments
  add column receipt_review_override text
    check (receipt_review_override in ('표시 없음','노랑','주황','초록','파랑','보라')),
  add column receipt_review_suggested boolean not null default false;

-- This is a display decision only. Billing, customer identity, unknown-cargo
-- claims, unloading zones and receipt numbering keep their own existing rules.
create function public.lk_receipt_review_color(
  p_override text, p_suggested boolean, p_name text, p_phone text,
  p_unknown boolean, p_manual_uncertain boolean, p_confirmed boolean
) returns text language sql immutable set search_path = '' as $$
  with contact as (
    select lower(regexp_replace(replace(coalesce(p_name,''),'／','/'),'[[:space:]　]+','','g')) as nm,
           coalesce(p_phone,'') as phone
  ), parts as (
    select *,
      split_part(regexp_replace(nm,'^((히)?수취인불명|수신인불명|비엔티엔픽업|시내픽업|운임따로지불)/',''), '/', 1) as first_name,
      nm ~ '^((히)?수취인불명|수신인불명)/.+' as recovered
    from contact
  )
  select case
    when p_override='표시 없음' then null
    when p_override is not null then p_override
    when coalesce(p_suggested,false) then '노랑'
    when coalesce(p_manual_uncertain,false) and not p_confirmed then '노랑'
    when coalesce(p_unknown,false) and not recovered and not p_confirmed then '노랑'
    when nm = 'n/a' or first_name in ('','na','none','미상','불명')
      or first_name ~ '[*?#＊？]|^(히?수취인불명|수신인불명|불확실|미확인|기호포함이름|unknown|unidentified)' then '노랑'
    when phone ~ '[^0-9[:space:]()+./／,;|　-]' or not exists (
      select 1 from regexp_split_to_table(phone,'[/／,;|\r\n]+') as t(token)
      cross join lateral (select regexp_replace(token,'[^0-9]','','g') as digits) d
      where length(digits) between 7 and 15 and digits !~ '^([0-9])\1+$'
    ) then '노랑'
    else null
  end from parts;
$$;
alter table public.shipments add column receipt_review_color text
  generated always as (public.lk_receipt_review_color(
    receipt_review_override, receipt_review_suggested, consignee_name, consignee_phone,
    recipient_unknown, manual_uncertain, recipient_unknown_confirmed_at is not null
  )) stored;

-- A pending suggestion applies to the exact contact typed for this box.
create function public.lk_reset_receipt_suggestion() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.receipt_review_suggested := false;
  return new;
end;
$$;
revoke all on function public.lk_reset_receipt_suggestion() from public, anon, authenticated;
create trigger shipments_reset_receipt_suggestion
  before update of consignee_name, consignee_phone on public.shipments for each row
  when (old.consignee_name is distinct from new.consignee_name or old.consignee_phone is distinct from new.consignee_phone)
  execute function public.lk_reset_receipt_suggestion();

-- Extend only the allowlist and typed write points inside the existing atomic
-- import/review procedures, retaining permission checks, locks, and audit IDs.
-- Fail the migration atomically if a later procedure revision moved an anchor.
do $migration$
declare
  patch record;
  definition text;
begin
  for patch in select * from (values
    ('public.lk_excel_import_changes(jsonb,public.shipments)',
     $old$  return v_changes;$old$,
     $new$  if p_item ? 'receipt_review_override' then
    v_text := p_item->>'receipt_review_override';
    if v_text is not null and v_text not in ('표시 없음','노랑','주황','초록','파랑','보라') then
      raise exception '확인 표시색을 확인해 주세요.';
    end if;
    if v_text is distinct from p_existing.receipt_review_override then
      v_changes := v_changes || jsonb_build_object('receipt_review_override',v_text);
    end if;
  end if;
  if p_item ? 'receipt_review_suggested' then
    if jsonb_typeof(p_item->'receipt_review_suggested') is distinct from 'boolean' then
      raise exception '추천 확인 상태를 확인해 주세요.';
    end if;
    if (p_item->>'receipt_review_suggested')::boolean is distinct from coalesce(p_existing.receipt_review_suggested,false)
       or ((p_item->>'receipt_review_suggested')::boolean and v_changes ?| array['consignee_name','consignee_phone']) then
      v_changes := v_changes || jsonb_build_object('receipt_review_suggested',p_item->'receipt_review_suggested');
    end if;
  end if;
  return v_changes;$new$),
    ('public.admin_apply_shipment_excel_sync(jsonb,text)',
     $old$unloading_zone,notes,received_at,status)$old$,
     $new$unloading_zone,notes,received_at,status,receipt_review_override,receipt_review_suggested)$new$),
    ('public.admin_apply_shipment_excel_sync(jsonb,text)',
     $old$new_row.received_at,'registered') returning$old$,
     $new$new_row.received_at,'registered',new_row.receipt_review_override,coalesce(new_row.receipt_review_suggested,false)) returning$new$),
    ('public.manager_import_shipment_differences_bulk(jsonb)',
     $old$receipt_number,unloading_zone,notes,received_at,status$old$,
     $new$receipt_number,unloading_zone,notes,received_at,status,receipt_review_override,receipt_review_suggested$new$),
    ('public.manager_import_shipment_differences_bulk(jsonb)',
     $old$coalesce(nullif(btrim(item->>'status'),''),'registered')$old$,
     $new$coalesce(nullif(btrim(item->>'status'),''),'registered'),
      item->>'receipt_review_override',coalesce((item->>'receipt_review_suggested')::boolean,false)$new$),
    ('public.review_shipment_change_requests(jsonb)',
     $old$'notes','received_at','_excel_action'$old$,
     $new$'notes','received_at','receipt_review_override','receipt_review_suggested','_excel_action'$new$),
    ('public.review_shipment_change_requests(jsonb)',
     $old$notes=desired_row.notes,received_at=desired_row.received_at,$old$,
     $new$notes=desired_row.notes,received_at=desired_row.received_at,
   receipt_review_override=desired_row.receipt_review_override,$new$),
    ('public.review_shipment_change_requests(jsonb)',
     $old$ update public.receipt_extra_costs e set receipt_number=m.new_receipt$old$,
     $new$ -- Identity updates reset stale suggestions first. Apply the reviewed flag
 -- only if the file supplied it for this contact. An administrator editing the
 -- name/phone during approval also resolves a pending candidate on that row.
 update public.shipments s
 set receipt_review_suggested = (p.final_values->>'receipt_review_suggested')::boolean
     and not (p.admin_changes ?| array['consignee_name','consignee_phone'])
 from pg_temp._lk_review p
 where p.shipment_id=s.id and p.action<>'reject' and p.final_values ? 'receipt_review_suggested'
   and s.receipt_review_suggested is distinct from (
     (p.final_values->>'receipt_review_suggested')::boolean and not (p.admin_changes ?| array['consignee_name','consignee_phone']));
 update public.receipt_extra_costs e set receipt_number=m.new_receipt$new$)
  ) as edits(signature,old_text,new_text) loop
    definition := pg_get_functiondef(patch.signature::regprocedure);
    if (length(definition)-length(replace(definition,patch.old_text,''))) <> length(patch.old_text) then
      raise exception 'Expected one Excel review integration point in %',patch.signature;
    end if;
    execute replace(definition,patch.old_text,patch.new_text);
  end loop;
end;
$migration$;
notify pgrst, 'reload schema';
