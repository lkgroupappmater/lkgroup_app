-- Read-only regression checks on a migrated database. No customer fields are printed.
-- Exercise both new contacts and ambiguous phone entries when present.
do $$
declare
  pair record;
  candidates uuid[];
begin
  if has_function_privilege('authenticated','lk_private.shipment_phone_pairs(text)','execute')
    or has_function_privilege('anon','lk_private.shipment_phone_matches(text,text)','execute')
    or not has_function_privilege('service_role','lk_private.shipment_phone_pairs(text)','execute')
  then raise exception 'Unexpected shipment lookup privileges'; end if;

  if cardinality(lk_private.shipment_phone_matches(null,'02012345678'))<>0
    or cardinality(lk_private.shipment_phone_matches('test',null))<>0
    or cardinality(lk_private.shipment_phone_matches('test',''))<>0
  then raise exception 'Blank contact was matched'; end if;

  -- Compute expected pairs independently from the customer registry.
  for pair in
    select r.name_key, t.phone_key, array_agg(distinct r.id) as ids
    from public.customer_registry r
    cross join lateral unnest(public.lk_registry_tokens(r.phone,true)) t(phone_key)
    where r.merged_into is null and r.name !~ '수취인[[:space:]]*불명'
      and r.name_key<>'' and r.phone ~ E'[/,;\\n\\r]'
      and length(t.phone_key) between 5 and 16
      and not exists (select 1 from public.customer_registry c
        where c.merged_into is null and c.name_key=r.name_key and c.phone_key=t.phone_key)
      and not exists (select 1 from public.customer_registry_aliases a
        join public.customer_registry c on c.id=a.customer_registry_id
        where c.merged_into is null and a.name_key=r.name_key and a.phone_key=t.phone_key)
    group by r.name_key,t.phone_key
  loop
    candidates := lk_private.shipment_phone_matches(pair.name_key,pair.phone_key);
    if not (candidates @> pair.ids and cardinality(candidates)=cardinality(pair.ids))
      then raise exception 'Secondary contact candidates differ'; end if;
    if cardinality(lk_private.shipment_phone_matches(pair.name_key,'*'||pair.phone_key))<>0
      then raise exception 'Partial number was matched'; end if;
  end loop;

  if exists (
    select 1 from lk_private.shipment_phone_pairs(null) p
    join public.customer_registry_aliases a on a.name_key=public.lk_registry_name(p.source_name)
      and a.phone_key=p.source_phone
    join public.customer_registry c on c.id=a.customer_registry_id and c.merged_into is null
  ) then raise exception 'An existing alias was shadowed'; end if;
end
$$;
