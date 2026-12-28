-- Customer links determine the route-specific sources in lk_excel_identity_context.
-- Keep the customer's global registry/alias triggers and the existing worker contract.
set local lock_timeout = '3s';

create function lk_private.queue_excel_base_shipment_links()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  source_ids text[];
  customer_ids uuid[];
begin
  if tg_op = 'INSERT' then
    select array_agg(source_id), array_agg(customer_registry_id)
    into source_ids, customer_ids
    from new_links where source_kind = 'shipment';
  elsif tg_op = 'DELETE' then
    select array_agg(source_id), array_agg(customer_registry_id)
    into source_ids, customer_ids
    from old_links where source_kind = 'shipment';
  else
    -- The source PK itself can change. Handle both removed and added assignments.
    -- An upsert to the same customer or a change to an unrelated column is a no-op.
    with previous as (
      select source_id, customer_registry_id from old_links where source_kind = 'shipment'
    ), current_links as (
      select source_id, customer_registry_id from new_links where source_kind = 'shipment'
    ), changed as (
      (table previous except table current_links)
      union all
      (table current_links except table previous)
    )
    select array_agg(source_id), array_agg(customer_registry_id)
    into source_ids, customer_ids from changed;
  end if;

  if source_ids is null then return null; end if;
  insert into public.excel_base_sync_state as queue (route_key)
  select distinct rd.route_key
  from unnest(source_ids, customer_ids) as link(source_id, customer_id)
  join public.shipments s
    on s.id = case when pg_input_is_valid(link.source_id, 'bigint') then link.source_id::bigint end
   and s.id::text = link.source_id
   and s.deleted_at is null and s.deletion_requested_at is null
  join public.customer_registry r
    on r.id = link.customer_id and r.merged_into is null and r.name !~ '수취인[[:space:]]*불명'
  left join lk_private.excel_recipient_history h on h.shipment_id = s.id
  join public.route_definitions rd on rd.display_name = s.route and rd.deleted_at is null
  join public.shipment_excel_base_templates b on b.route_key = rd.route_key and b.active
  where (public.lk_statement_special_prefix(s.consignee_name) is not true or h.customer_registry_id = link.customer_id)
    -- Bulk imports may run many separate source upserts inside one transaction.
    -- A request already made in this transaction includes all of its committed data.
    and not exists (
      select 1 from public.excel_base_sync_state q
      where q.route_key = rd.route_key and q.xmin = pg_current_xact_id()::xid
        and q.requested_at = transaction_timestamp() and q.revision is distinct from q.completed_revision
    )
  order by rd.route_key
  on conflict(route_key) do update set
    revision = nextval('public.excel_base_revision_seq'),
    status = case when queue.lease_until > now() then 'running' else 'pending' end,
    requested_at = now(), retry_after = null, last_error = null;
  return null;
end;
$$;

revoke all on function lk_private.queue_excel_base_shipment_links() from public, anon, authenticated, service_role;

create trigger excel_base_shipment_link_inserted
after insert on public.customer_registry_sources
referencing new table as new_links for each statement
execute function lk_private.queue_excel_base_shipment_links();

create trigger excel_base_shipment_link_updated
after update on public.customer_registry_sources
referencing old table as old_links new table as new_links for each statement
execute function lk_private.queue_excel_base_shipment_links();

create trigger excel_base_shipment_link_deleted
after delete on public.customer_registry_sources
referencing old table as old_links for each statement
execute function lk_private.queue_excel_base_shipment_links();
