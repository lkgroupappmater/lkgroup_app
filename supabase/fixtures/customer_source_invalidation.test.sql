-- Run on an EMPTY disposable PostgreSQL 17 database, with psql -X -v ON_ERROR_STOP=1 -f.
-- Setup intentionally fails on an existing application schema.
create schema lk_private;
create role anon; create role authenticated; create role service_role;
create sequence public.excel_base_revision_seq;
create table public.customer_registry_sources (
  source_kind text, source_id text, customer_registry_id uuid, primary key(source_kind, source_id)
);
create table public.shipments (id bigint primary key, route text, consignee_name text, deleted_at timestamptz, deletion_requested_at timestamptz);
create table public.customer_registry (id uuid primary key, name text, merged_into uuid);
create table lk_private.excel_recipient_history (shipment_id bigint primary key, customer_registry_id uuid);
create table public.route_definitions (route_key text primary key, display_name text unique, deleted_at timestamptz);
create table public.shipment_excel_base_templates (route_key text primary key, active boolean);
create table public.excel_base_sync_state (
  route_key text primary key, revision bigint default nextval('public.excel_base_revision_seq'),
  completed_revision bigint default 0, status text default 'pending', requested_at timestamptz default now(),
  lease_token uuid, lease_until timestamptz, retry_after timestamptz, last_error text
);
create function public.lk_statement_special_prefix(text) returns boolean language sql immutable as $$select $1 like 'special%'$$;
create function pg_temp.assert_ok(ok boolean, label text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'assertion failed: %', label; end if; end; $$;
insert into public.route_definitions values ('a','A',null),('b','B',null),('other','C',null),('off','D',null),('deleted','E',now());
insert into public.shipment_excel_base_templates select route_key, route_key<>'off' from public.route_definitions;
insert into public.customer_registry values
 ('00000000-0000-0000-0000-000000000001','One',null),('00000000-0000-0000-0000-000000000002','Two',null),
 ('00000000-0000-0000-0000-000000000003','Merged','00000000-0000-0000-0000-000000000001'),
 ('00000000-0000-0000-0000-000000000004','수취인 불명',null);
insert into public.shipments values
 (1,'A','normal',null,null),(2,'A','normal',null,null),(3,'B','normal',null,null),(4,'A','normal',now(),null),
 (5,'A','normal',null,now()),(6,'A','special',null,null),(7,'B','special',null,null),
 (8,'D','normal',null,null),(9,'E','normal',null,null),(10,'A','normal',null,null),(11,'A','normal',null,null);
insert into lk_private.excel_recipient_history values (7,'00000000-0000-0000-0000-000000000002');
insert into public.excel_base_sync_state(route_key, revision, completed_revision,status,lease_token,lease_until,retry_after,last_error)
 values('b',0,0,'failed','00000000-0000-0000-0000-000000000010',now()+interval '1 hour',now()+interval '1 day','old failure');
insert into public.customer_registry_sources values('shipment','11','00000000-0000-0000-0000-000000000001');
begin;
\ir ../migrations/20261228075051_invalidate_base_on_customer_source_changes.sql
commit;
select pg_temp.assert_ok((select count(*)=1 and max(revision)=0 from public.excel_base_sync_state),'DDL causes no queue writes');

insert into public.customer_registry_sources
 select kind,id,'00000000-0000-0000-0000-000000000001' from (values
 ('other','1'),('shipment','nonnumeric'),('shipment','9223372036854775808'),('shipment','01'),('shipment','4'),
 ('shipment','5'),('shipment','6'),('shipment','8'),('shipment','9')) f(kind,id);
insert into public.customer_registry_sources values('shipment','10','00000000-0000-0000-0000-000000000003');
update public.customer_registry_sources set customer_registry_id='00000000-0000-0000-0000-000000000004' where source_id='10';
insert into public.customer_registry_sources values('shipment','7','00000000-0000-0000-0000-000000000001');
select pg_temp.assert_ok((select count(*)=1 and max(revision)=0 from public.excel_base_sync_state),'irrelevant links never enqueue');

begin;
insert into public.customer_registry_sources
 select 'shipment',id,'00000000-0000-0000-0000-000000000001'::uuid from unnest(array['1','2','3']) id;
create temp table saved as select * from public.excel_base_sync_state;
select pg_temp.assert_ok((select count(*)=2 and count(distinct route_key)=2 from saved),'two affected routes only');
select pg_temp.assert_ok((select status='running' and lease_token is not null and lease_until>now() and retry_after is null and last_error is null from saved where route_key='b'),'in-flight generation keeps lease');
update public.customer_registry_sources set customer_registry_id='00000000-0000-0000-0000-000000000002' where source_kind='shipment' and source_id in ('1','2','3');
select pg_temp.assert_ok(not exists (select route_key,revision from public.excel_base_sync_state except select route_key,revision from saved),'multiple changes in one transaction coalesce');
commit;
insert into public.customer_registry_sources values('shipment','3','00000000-0000-0000-0000-000000000002')
 on conflict(source_kind,source_id) do update set customer_registry_id=excluded.customer_registry_id;
update public.customer_registry_sources set customer_registry_id=customer_registry_id;
select pg_temp.assert_ok(not exists (select route_key,revision from public.excel_base_sync_state except select route_key,revision from saved),'no-op bulk update and unchanged upsert');
update public.customer_registry_sources set customer_registry_id='00000000-0000-0000-0000-000000000002' where source_id='7';
select pg_temp.assert_ok((select q.revision>s.revision from public.excel_base_sync_state q join saved s using(route_key) where q.route_key='b'),'special recovered customer is eligible');
select pg_temp.assert_ok((select q.revision=s.revision from public.excel_base_sync_state q join saved s using(route_key) where q.route_key='a'),'unrelated route unchanged');
update saved set revision=q.revision from public.excel_base_sync_state q where saved.route_key=q.route_key;
update public.customer_registry_sources set source_id='1', source_kind='moved-to-other' where source_kind='shipment' and source_id='3';
select pg_temp.assert_ok((select q.revision>s.revision from public.excel_base_sync_state q join saved s using(route_key) where q.route_key='b'),'old source on PK change');
update saved set revision=q.revision from public.excel_base_sync_state q where saved.route_key=q.route_key;
update public.customer_registry_sources set source_id='3', source_kind='shipment' where source_kind='moved-to-other';
update public.customer_registry_sources set source_id='12' where source_kind='shipment' and source_id='2';
select pg_temp.assert_ok((select bool_and(q.revision>s.revision) from public.excel_base_sync_state q join saved s using(route_key)),'new side and old side update independently');
update saved set revision=q.revision from public.excel_base_sync_state q where saved.route_key=q.route_key;
delete from public.customer_registry_sources where source_kind='shipment' and source_id='1';
select pg_temp.assert_ok((select q.revision>s.revision from public.excel_base_sync_state q join saved s using(route_key) where q.route_key='a'),'deleting an eligible mapping requests only its route');
select pg_temp.assert_ok((select q.revision=s.revision from public.excel_base_sync_state q join saved s using(route_key) where q.route_key='b'),'unrelated lease unchanged');
update saved set revision=q.revision from public.excel_base_sync_state q where saved.route_key=q.route_key;
-- Moving a shipment PK between two *eligible* routes dirties each route once.
update public.customer_registry_sources set source_id='1' where source_kind='shipment' and source_id='3';
select pg_temp.assert_ok((select bool_and(q.revision>s.revision) from public.excel_base_sync_state q join saved s using(route_key)),'moving an eligible PK queues both routes');
update saved set revision=q.revision from public.excel_base_sync_state q where saved.route_key=q.route_key;
begin;
update public.customer_registry_sources set customer_registry_id='00000000-0000-0000-0000-000000000001' where source_kind='shipment' and source_id='1';
rollback;
select pg_temp.assert_ok(not exists (select route_key,revision from public.excel_base_sync_state except select route_key,revision from saved),'rolled-back link change does not enqueue');
select pg_temp.assert_ok(not has_function_privilege('authenticated','lk_private.queue_excel_base_shipment_links()','execute'),'trigger function private');
