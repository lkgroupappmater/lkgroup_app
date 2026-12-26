-- Run after the recovered-history migration in a fresh PostgreSQL session.
-- Read function definitions only. All fixtures, routine copies and writes
-- are confined to pg_temp and rolled back. No production triggers are run.
begin;
set local search_path = pg_catalog, pg_temp;
set local statement_timeout = '20s';
set local lock_timeout = '2s';

do $verify$
begin
  create temp table pg_temp.route_definitions (
    route_key text primary key, display_name text, receipt_prefix text
  );
  create temp table pg_temp.customer_registry (
    id uuid primary key, customer_no bigint, merged_into uuid
  );
  create temp table pg_temp.customer_registry_sources (
    source_kind text, source_id text, customer_registry_id uuid
  );
  create temp table pg_temp.shipments (
    id bigint primary key, route text default 'Fixture route', shipment_year int default 2030,
    voyage text, receipt_number text, receipt_number_override text,
    consignee_name text default '수취인 불명 / Fixture', recipient_recovered_order bigint,
    data_locked boolean default false, receipt_number_locked boolean default false,
    recipient_unknown boolean default false, deleted_at timestamptz,
    deletion_requested_at timestamptz, excel_removed_at timestamptz
  );
  create temp table pg_temp.receipt_extra_costs (
    route text, shipment_year int, voyage text, receipt_number text
  );
  create temp table pg_temp.receipt_discount_overrides (
    route_key text, shipment_year int, voyage text, receipt_number text
  );
  create temp table pg_temp.voyage_settlement_snapshots (
    route_key text, shipment_year int, voyage text
  );
  create temp table pg_temp.domestic_parcels (
    fixture_id bigint primary key,
    statement_route text, statement_year int, statement_voyage text, statement_receipt text,
    link_route text, link_year int, link_voyage text, link_receipt_number text
  );
  create temp table pg_temp.excel_recipient_history (
    shipment_id bigint primary key, customer_registry_id uuid not null,
    prior_receipt text, mode text not null, reviewed_at timestamptz default now()
  );

  -- Exercise the installed code, including the real formatting and era rules.
  -- Replace references in the definitions as well as in the bodies, because
  -- these routines deliberately use explicit schema names and an empty path.
  declare sig text; ddl text;
  begin
    foreach sig in array array[
      'public.lk_customer_statement_code(bigint,boolean)',
      'public.lk_uses_customer_id_receipts(text,integer,text)',
      'lk_private.excel_recovered_plan(uuid[],bigint)',
      'lk_private.excel_keep_history(uuid[],uuid,bigint,jsonb)'
    ] loop
      ddl := pg_get_functiondef(sig::regprocedure);
      ddl := replace(replace(ddl,'lk_private.','pg_temp.'),'public.','pg_temp.');
      ddl := replace(ddl,'CREATE OR REPLACE FUNCTION','CREATE FUNCTION');
      if ddl not like 'CREATE FUNCTION pg_temp.%' or ddl ~* 'security[[:space:]]+definer' then
        raise exception 'Unexpected routine definition for %', sig;
      end if;
      execute ddl;
    end loop;
  end;

  -- Multiple recovered numbers and a matching destination share voyage 11.
  -- A null mode denotes a row outside the approved plan.
  create temp table pg_temp.expected (
    id bigint primary key, voyage text, old_no text, mode text
  );
  insert into pg_temp.expected values
   (1,'11','ZZ 0061','renumber'), (2,'11','ZZ 9061','renumber'), (3,'11','ZZ 9037','same'),
   (4,'09','ZZ 81','issued'), (5,'12','ZZ 0061','manual'), (6,'13','ZZ 88','manual'),
   (7,'14','ZZ 0061','locked'), (8,'15','ZZ 0061','locked'), (9,'16',null,'unissued'),
   (10,'17','ZZ XX','unresolved'), (11,'18','ZZ 0061','unresolved'),
   (12,'19','ZZ 0061','shared'), (13,'20','ZZ 0061','shared'),
   (14,'21','ZZ 0061','settlement'), (15,'22','ZZ 0061','settlement'),
   (16,'23','ZZ 0061','settlement'), (17,'24','ZZ 0061','settlement'),
   (18,'25','ZZ 0037','renumber'),
   (19,'19','ZZ 0061',null), (20,'20','ZZ 9037',null), (21,'11','ZZ 0037',null),
   (22,'26','ZZ 0061',null), (23,'27','ZZ 0061',null),
   (24,'28','ZZ 0061',null), (25,'29','ZZ 0061',null), (26,'30','ZZ 0061',null);

  insert into pg_temp.route_definitions values ('test_fixture_route','Fixture route','ZZ');
  insert into pg_temp.shipments(id,voyage,receipt_number)
    select id,voyage,old_no from pg_temp.expected;
  update pg_temp.shipments set shipment_year=2025 where id=4;
  update pg_temp.shipments set receipt_number_override='ZZ 77' where id=5;
  update pg_temp.shipments set data_locked=true where id=7;
  update pg_temp.shipments set receipt_number_locked=true where id=8;
  update pg_temp.shipments set recipient_unknown=true where id=11;
  update pg_temp.shipments set consignee_name='Fixture' where id between 18 and 21;
  update pg_temp.shipments set recipient_recovered_order=7 where id=18;
  update pg_temp.shipments set deleted_at=now() where id=22;
  update pg_temp.shipments set deletion_requested_at=now() where id=23;
  update pg_temp.shipments set excel_removed_at=now() where id=24;
  insert into pg_temp.receipt_extra_costs values ('Fixture route',2030,'21','ZZ 0061');
  insert into pg_temp.receipt_discount_overrides values ('test_fixture_route',2030,'22','ZZ 9037');
  insert into pg_temp.voyage_settlement_snapshots values
    ('test_fixture_route',2030,'23'), ('Fixture route',2030,'24');
  insert into pg_temp.domestic_parcels
    select id,route,shipment_year,voyage,receipt_number,route,shipment_year,voyage,receipt_number
    from pg_temp.shipments;
  -- Same literal receipt, wrong year in one link and wrong route in the other.
  insert into pg_temp.domestic_parcels values
    (99,'Fixture route',2029,'11','ZZ 0061','Other route',2030,'11','ZZ 0061');
  create temp table pg_temp.before_rows as select * from pg_temp.shipments;
  create temp table pg_temp.before_links as select * from pg_temp.domestic_parcels;

  declare
    target uuid := gen_random_uuid();
    source uuid := gen_random_uuid();
    outsider uuid := gen_random_uuid();
    ids uuid[] := array[target,source];
    plan jsonb;
    previous_setting text := coalesce(current_setting('lkgroup.normalizing_shipments',true),'');
  begin
    insert into pg_temp.customer_registry values (target,37,null),(source,61,null),(outsider,9037,null);
    insert into pg_temp.customer_registry_sources
      select case when id=25 then 'profile' else 'shipment' end, id::text,
        case when id in (3,18,21) then target when id in (19,20,26) then outsider else source end
      from pg_temp.shipments;

    if (select mode from pg_temp.excel_recovered_plan(ids,37) where shipment_id=1)
        is distinct from 'conflict' then
      raise exception 'Existing ordinary customer 9037 must block renumbering';
    end if;
    update pg_temp.customer_registry set merged_into=target where id=outsider;

    if exists (
      select from pg_temp.expected e full join pg_temp.excel_recovered_plan(ids,37) p
        on p.shipment_id=e.id
      where e.mode is distinct from p.mode
        or (p.shipment_id is not null and (p.old_no is distinct from e.old_no
          or p.new_no is distinct from 'ZZ 9037' or p.history_code is distinct from '9037'))
    ) then raise exception 'Preview modes or receipt numbers differ from fixtures'; end if;

    select jsonb_agg(to_jsonb(p) order by shipment_id) into plan
      from pg_temp.excel_recovered_plan(ids,37) p;
    if jsonb_array_length(plan) is distinct from 18 then raise exception 'Unexpected plan size'; end if;

    -- A new lock after preview must invalidate the entire plan.
    update pg_temp.shipments set data_locked=true where id=1;
    begin
      perform pg_temp.excel_keep_history(ids,target,37,plan);
      raise exception 'Stale plan was accepted';
    exception when raise_exception then
      if sqlerrm <> 'RECORD_CHANGED:37' then raise; end if;
    end;
    if exists (select from pg_temp.excel_recipient_history) then
      raise exception 'Stale plan wrote history';
    end if;
    update pg_temp.shipments set data_locked=false where id=1;
    perform pg_temp.excel_keep_history(ids,target,37,plan);

    -- Apply only the three allowed changes to the expected full-row snapshots.
    update pg_temp.before_rows set receipt_number='ZZ 9037',receipt_number_override='ZZ 9037'
      where id in (1,2,18);
    update pg_temp.before_links set statement_receipt='ZZ 9037',link_receipt_number='ZZ 9037'
      where fixture_id in (1,2,18);
    for pass in 1..2 loop
      if exists (select from pg_temp.before_rows e full join pg_temp.shipments s using(id)
                 where to_jsonb(e) is distinct from to_jsonb(s)) then
        raise exception 'Receipt, override, source spelling, recovery order or guard changed';
      end if;
      if exists (select from pg_temp.before_links e full join pg_temp.domestic_parcels p using(fixture_id)
                 where to_jsonb(e) is distinct from to_jsonb(p)) then
        raise exception 'Domestic receipt or statement link moved outside its scope';
      end if;
      if exists (
        select from pg_temp.expected e full join pg_temp.excel_recipient_history h on h.shipment_id=e.id
        where h.mode is distinct from
          (case when pass=2 and e.mode='renumber' then 'same' else e.mode end)
          or (h.shipment_id is not null and (h.customer_registry_id is distinct from target
              or h.prior_receipt is distinct from e.old_no))
      ) then raise exception 'Original history, owner or reviewed mode mismatch'; end if;
      if coalesce(current_setting('lkgroup.normalizing_shipments',true),'') <> previous_setting then
        raise exception 'Normalization flag leaked';
      end if;
      if pass=1 then
        select jsonb_agg(to_jsonb(p) order by shipment_id) into plan
          from pg_temp.excel_recovered_plan(ids,37) p;
        perform pg_temp.excel_keep_history(ids,target,37,plan);
      end if;
    end loop;
  end;

  perform set_config('lk_fixture.result', json_build_object(
    'fixture_shipments', (select count(*) from pg_temp.shipments),
    'preserved_histories', (select count(*) from pg_temp.excel_recipient_history),
    'renumbered', (select count(*) from pg_temp.shipments where receipt_number_override='ZZ 9037')
  )::text, true);
end $verify$;

select current_setting('lk_fixture.result')::jsonb as result;
rollback;
