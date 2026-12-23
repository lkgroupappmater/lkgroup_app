-- Discount-only keys. Preserve original names, customer IDs and delivery matching.
-- Split first, then remove one whole English title before punctuation is lost.
set local lock_timeout = '400ms';

CREATE OR REPLACE FUNCTION public.lk_discount_name_parts(value text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select coalesce(array_agg(n) filter(where n<>''),array[]::text[]) from (
 select public.lk_excel_name(
   regexp_replace(translate(t, chr(160)||chr(9)||chr(8239)||chr(12288), '    '),
     '^[[:space:]]*(miss|mrs|mr|ms)([.][[:space:]]*|[[:space:]]+|$)', '', 'i')
 ) n from regexp_split_to_table(
 replace(replace(replace(replace(coalesce(value,''),E'\\r\\n',chr(10)),E'\\n',chr(10)),E'\\r',chr(10)),'／','/'),E'[/;|,\\r\\n()]+') t) x;
$function$;

do $check$
begin
 if public.lk_discount_rule_rank('mIss Sample Member', '02011110002', 'Other / Sample Member', '', '02011110001 / 02011110002') <> 0
    or public.lk_discount_rule_rank('Other / Mr.Sample Member25', '+856 20 1111 0002', 'Sample Member', '', '02011110002') <> 0
    or public.lk_discount_rule_rank('Sample Member', '02011110002', 'Other (Mrs. Sample Member)', '', '02011110002') <> 0
    or public.lk_discount_rule_rank('Ms. Sample Member', '02011110002', 'Other', 'Sample Member', '02011110002') <> 1
    or public.lk_discount_rule_rank('Miss Sample Member', '02011110003', 'Sample Member', '', '02011110002') <> 9999
    or public.lk_discount_rule_rank('Missy', '02011110002', 'Y', '', '02011110002') <> 9999
    or public.lk_discount_rule_rank('Mrinal', '02011110002', 'Inal', '', '02011110002') <> 9999
    or cardinality(public.lk_discount_name_parts('Miss / Mr. / Mrs / Ms.')) <> 0 then
  raise exception 'Discount title or phone matching invariant failed';
 end if;
end $check$;
