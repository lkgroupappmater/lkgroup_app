-- Keep the historical order ID on issued documents when an administrator purges a draft.
-- Both foreign keys point to the same durable identity. A retired ID cannot become a new order.
lock table public.purchase_orders, public.purchase_documents in share row exclusive mode;
create table purchase_private.order_identities (
  id uuid primary key,
  retired_at timestamptz,
  retired_by uuid
);
revoke all on purchase_private.order_identities from public, anon, authenticated;
insert into purchase_private.order_identities (id) select id from public.purchase_orders;
alter table public.purchase_orders add constraint purchase_order_identity_fk
  foreign key (id) references purchase_private.order_identities (id);
alter table public.purchase_documents drop constraint purchase_documents_order_id_fkey,
  add constraint purchase_document_identity_fk foreign key (order_id)
    references purchase_private.order_identities (id);

create function purchase_private.reserve_order_id() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into purchase_private.order_identities(id) values (new.id) on conflict do nothing;
  if not found then raise exception 'purchase:conflict' using errcode='40001'; end if;
  return new;
end $$;
revoke all on function purchase_private.reserve_order_id() from public, anon, authenticated;
create trigger purchase_reserve_order_id before insert on public.purchase_orders
  for each row execute function purchase_private.reserve_order_id();

create function public.purge_purchase_orders(p_orders jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  target record;
  item public.purchase_orders;
  result jsonb := '[]';
begin
  if not purchase_private.allowed() or not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then raise exception 'purchase:forbidden' using errcode='42501'; end if;
  if jsonb_typeof(p_orders) is distinct from 'array' then raise exception 'purchase:selection'; end if;
  if jsonb_array_length(p_orders) not between 1 and 200 or
     (select count(distinct (v->>'id')::uuid) from jsonb_array_elements(p_orders) v) <> jsonb_array_length(p_orders)
  then raise exception 'purchase:selection'; end if;

  -- Use the same job/order lock ordering as the worker and the existing trash/restore RPC.
  perform j.id from purchase_private.shop_jobs j
    where j.order_id in (select (v->>'id')::uuid from jsonb_array_elements(p_orders) v)
    order by j.id for update;
  for target in select (v->>'id')::uuid id, (v->>'version')::integer version
    from jsonb_array_elements(p_orders) v order by 1
  loop
    select * into item from public.purchase_orders where id=target.id for update;
    if not found or item.version is distinct from target.version or item.deleted_at is null
    then raise exception 'purchase:conflict' using errcode='40001'; end if;
    if exists (select 1 from purchase_private.shop_jobs where order_id=item.id
               and state in ('queued','running','paused'))
    then raise exception 'purchase:cart_active'; end if;
    delete from purchase_private.shop_jobs where order_id=item.id;
    update purchase_private.order_identities set retired_at=now(), retired_by=auth.uid() where id=item.id;
    delete from public.purchase_orders where id=item.id;
    result := result || jsonb_build_array(jsonb_build_object('id',item.id,'deleted_at',item.deleted_at));
  end loop;
  return result;
end $$;
revoke all on function public.purge_purchase_orders(jsonb) from public, anon, authenticated;
grant execute on function public.purge_purchase_orders(jsonb) to authenticated;
revoke delete, truncate, trigger, references on public.purchase_orders, public.purchase_documents
  from public, anon, authenticated;

create or replace function public.is_content_manager() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles where id=(select auth.uid())
    and role in ('admin','staff') and approval_status='approved'
    and deletion_status='active' and deleted_at is null)
$$;

-- Existing SELECT rules still control the public calendar and published notices.
do $$
declare rel regclass;
begin
  foreach rel in array array['public.notices'::regclass,'public.shipping_schedules'::regclass,
                             'public.exchange_rate_settings'::regclass] loop
    execute format('revoke insert, update, delete, truncate, trigger, references on %s from anon, public',rel);
    execute format('revoke truncate, trigger, references on %s from authenticated',rel);
    execute format('create policy active_manager_insert on %s as restrictive for insert to authenticated with check ((select public.is_content_manager()))',rel);
    execute format('create policy active_manager_update on %s as restrictive for update to authenticated using ((select public.is_content_manager())) with check ((select public.is_content_manager()))',rel);
    execute format('create policy active_manager_delete on %s as restrictive for delete to authenticated using ((select public.is_content_manager()))',rel);
  end loop;
end $$;
create or replace function public.purge_expired_content() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_content_manager()
     and coalesce(current_setting('role',true),'none') not in ('service_role','postgres','supabase_admin')
     and not (coalesce(current_setting('role',true),'none') in ('none','')
              and session_user in ('postgres','supabase_admin','service_role'))
  then raise exception 'permission denied' using errcode='42501'; end if;
  delete from public.shipping_schedules where deletion_status='pending' and purge_after<=now();
  delete from public.notices where deletion_status='pending' and purge_after<=now();
end $$;
revoke all on function public.purge_expired_content() from public, anon, authenticated;
grant execute on function public.purge_expired_content() to authenticated, service_role;
