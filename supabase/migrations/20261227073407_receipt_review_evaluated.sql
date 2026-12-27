-- Distinguish an explicit decision from cargo imported before workbook review
-- metadata existed. The original migration briefly assigned false to every row.
-- Retain any actual suggestion and manual override already recorded.
alter table public.shipments drop column receipt_review_color;
alter table public.shipments alter column receipt_review_suggested drop not null,
                          alter column receipt_review_suggested drop default;
alter table public.shipments alter column receipt_review_suggested type boolean
  using (case when receipt_review_suggested or receipt_review_override is not null
              then receipt_review_suggested else null end);
comment on column public.shipments.receipt_review_suggested is
  'NULL = not evaluated, true = pending, false = evaluated/resolved for the current contact.';

create or replace function public.lk_receipt_review_color(
  p_override text, p_suggested boolean, p_name text, p_phone text,
  p_unknown boolean, p_manual_uncertain boolean, p_confirmed boolean
) returns text language sql immutable set search_path = '' as $$
  with contact as (
    select lower(regexp_replace(replace(replace(coalesce(p_name,''),'／','/'),chr(160),''),'[[:space:]　]+','','g')) as nm,
           replace(coalesce(p_phone,''),chr(160),'') as phone
  ), parts as (
    select *,
      split_part(regexp_replace(nm,'^((히)?수취인불명|수신인불명|비엔티엔픽업|시내픽업|운임따로지불)(/|$)',''), '/', 1) as first_name,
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

create or replace function public.lk_reset_receipt_suggestion() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.receipt_review_suggested := null;
  return new;
end;
$$;

-- Keep caller privileges for stores running with restrictive defaults.
grant execute on function public.lk_receipt_review_color(text,boolean,text,text,boolean,boolean,boolean)
  to authenticated,service_role;

do $migration$
declare
  patch record;
  definition text;
begin
  for patch in select * from (values
    ('public.lk_excel_import_changes(jsonb,public.shipments)',
     $old$jsonb_typeof(p_item->'receipt_review_suggested') is distinct from 'boolean'$old$,
     $new$jsonb_typeof(p_item->'receipt_review_suggested') not in ('boolean','null')$new$),
    ('public.lk_excel_import_changes(jsonb,public.shipments)',
     $old$is distinct from coalesce(p_existing.receipt_review_suggested,false)$old$,
     $new$is distinct from p_existing.receipt_review_suggested$new$),
    ('public.admin_apply_shipment_excel_sync(jsonb,text)',
     $old$coalesce(new_row.receipt_review_suggested,false)$old$,
     $new$new_row.receipt_review_suggested$new$),
    ('public.manager_import_shipment_differences_bulk(jsonb)',
     $old$coalesce((item->>'receipt_review_suggested')::boolean,false)$old$,
     $new$(item->>'receipt_review_suggested')::boolean$new$)
  ) as edits(signature,old_text,new_text) loop
    definition := pg_get_functiondef(patch.signature::regprocedure);
    if (length(definition)-length(replace(definition,patch.old_text,''))) <> length(patch.old_text) then
      raise exception 'Expected one optional review flag integration point in %',patch.signature;
    end if;
    execute replace(definition,patch.old_text,patch.new_text);
  end loop;
end;
$migration$;
notify pgrst, 'reload schema';
