-- Choose the display permission before sending any waybill search results to the client.
-- A legacy customer/company association alone must not replace a masked recovery card.
create function public.search_member_waybill_cargo(p_route text, p_year integer, p_voyage text,
  p_box_number text, p_invoice text, p_recipient text, p_phone text)
returns jsonb language sql volatile security invoker set search_path = '' as $$
  with cards as materialized (
    select value as card, ordinality as position from jsonb_array_elements(public.lookup_member_contact_cargo(
      p_route,p_year,p_voyage,p_box_number,p_invoice,p_recipient,p_phone)) with ordinality
  ), eligible as materialized (
    select (card->>'id')::bigint as id from cards where card->>'invoice_suffix_match' = 'false'
  ), owned as (
    select s.id,to_jsonb(s) as record from public.search_shipments_for_current_user(
      p_route,p_year,p_voyage,p_box_number,p_invoice,p_recipient,p_phone) s
      join eligible e on e.id = s.id
  )
  select coalesce(jsonb_agg(coalesce(o.record,c.card) order by c.position),'[]'::jsonb)
    from cards c left join owned o on o.id = (c.card->>'id')::bigint
$$;
revoke all on function public.search_member_waybill_cargo(text,integer,text,text,text,text,text) from public,anon;
grant execute on function public.search_member_waybill_cargo(text,integer,text,text,text,text,text) to authenticated;
