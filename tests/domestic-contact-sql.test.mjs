import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { PGlite } from '@electric-sql/pglite';

const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const roles=['admin','staff','partner','member','member','member','member','staff'];
test('private paginated parcel lookup matches one contact and preserves the domestic record scope',async t=>{
  const db=new PGlite();
  t.after(()=>db.close());
  await db.exec(`create role service_role;create role authenticated;create role anon;create schema lk_private;
    create table profiles(id uuid, role text, approval_status text default 'approved', deletion_status text, deleted_at timestamptz, name text,phone text);
    create table customer_identity_groups(id bigint,active boolean,primary_name text,company_name text);
    create table shipments(id bigint primary key,route text default 'R1',shipment_year integer default 2026,voyage text default '01',receipt_number text,
      consignee_name text,consignee_phone text,customer_identity_group_id bigint,customer_id uuid,deleted_at timestamptz,deletion_requested_at timestamptz,excel_removed_at timestamptz);
    create table domestic_parcels(id uuid primary key,shipment_id bigint,link_scope text default 'standalone',link_route text,link_year integer,link_voyage text,link_receipt_number text,
      statement_route text,statement_year integer,statement_voyage text,statement_receipt text,reference_type text,reference_number text,
      receiver_name text,receiver_phone text,created_at timestamptz default now());
    create function public.normalize_person_name(v text) returns text language sql immutable as $$select lower(regexp_replace(btrim(coalesce(v,'')),'[[:space:]]+',' ','g'))$$;
    create function lk_private.company_tokens(v text) returns text[] language sql immutable as $$select string_to_array(lower(v),'/')$$;
    create function lk_private.approved_member_company_aliases(v uuid) returns text[] language sql as $$
      select case when v='${uuid(6)}'::uuid then array['acme'] else array[]::text[] end$$;
    create function public.lk_registry_phone(v text) returns text language sql immutable as $$
      with p as (select regexp_replace(coalesce(v,''),'[^0-9]','','g') d) select case
      when d ~ '^00856[0-9]{8,10}$' then '0'||substr(d,6) when d ~ '^856[0-9]{8,10}$' then '0'||substr(d,4)
      when d ~ '^0082[0-9]{8,11}$' then '0'||substr(d,5) when d ~ '^82[0-9]{8,11}$' then '0'||substr(d,3) else d end from p$$;
    create function public.domestic_receipt_key(v text) returns text language sql immutable as $$select upper(regexp_replace(regexp_replace(btrim(v),'[[:space:]]','','g'),'^([A-Za-z]*)0+([0-9])', '\\1\\2'))$$;
    create function public.domestic_parcel_group_key(p domestic_parcels) returns text language sql stable as $$
      select case when coalesce(p.link_receipt_number,p.statement_receipt,s.receipt_number) is not null then
      jsonb_build_array('statement',coalesce(p.link_route,p.statement_route,s.route),coalesce(p.link_year,p.statement_year,s.shipment_year),
       public.domestic_receipt_key(coalesce(p.link_voyage,p.statement_voyage,s.voyage)),public.domestic_receipt_key(coalesce(p.link_receipt_number,p.statement_receipt,s.receipt_number)))::text
      when p.reference_number is not null then jsonb_build_array('reference',p.reference_type,p.reference_number)::text
      else p.id::text end from (values(1)) x(n) left join public.shipments s on s.id=p.shipment_id$$;
  `);
  const dir=new URL('../supabase/migrations/',import.meta.url), file=readdirSync(dir).find(f=>f.endsWith('_domestic_contact_lookup.sql'));
  await db.exec(readFileSync(new URL(file,dir),'utf8'));
  for(const [i,role] of roles.entries())await db.query('insert into profiles(id,role,name,phone) values($1,$2,$3,$4)',[uuid(i+1),role,'Fixture '+(i+1),'020 0000 123'+i]);
  await db.exec(`update profiles set approval_status='pending' where id='${uuid(7)}';
    update profiles set deleted_at=now() where id='${uuid(8)}';
    insert into customer_identity_groups values(1,true,'Cargo Person','Alpha Company');
    insert into shipments(id,receipt_number,consignee_name,consignee_phone,customer_identity_group_id,customer_id)
     values(10,'A01','A Cargo','020 4444 1111 / +856 20 4444 2222',1,'${uuid(4)}'),
       (11,'B02','Hidden Cargo','020 7777 2200',null,'${uuid(5)}'),
       (12,'C03','Hidden Cargo','020 7777 2200',null,'${uuid(5)}'),
       (13,'C03','Public Cargo','020 7777 1000',null,'${uuid(4)}'),
       (14,'A04','ACME','020 1111 5555',null,null),
       (15,'A05','Archived','020 1111 8888',null,'${uuid(4)}');
    update shipments set excel_removed_at=now() where id=15;
    insert into domestic_parcels(id,shipment_id,link_scope,receiver_name,receiver_phone)
      values('${uuid(20)}',10,'cargo','Parcel Alpha','020 0000 5678'), ('${uuid(21)}',11,'cargo','Private Name','020 0000 7777'),
       ('${uuid(22)}',14,'cargo','Company Alias','020 0000 7788'), ('${uuid(23)}',15,'cargo','Archived','020 0000 8888');
    insert into domestic_parcels(id,link_scope,link_route,link_year,link_voyage,link_receipt_number,receiver_name)
      values('${uuid(24)}','statement','R1',2026,'1','C03','Mixed Customer'), ('${uuid(25)}','statement','R1',2026,'1','A01','Statement Alpha');
    insert into domestic_parcels(id,link_scope,reference_type,reference_number,receiver_name,receiver_phone)
      values('${uuid(26)}','reference','ecommerce','EC-X','Fixture 4','020 0000 1233'),
        ('${uuid(27)}','reference','ecommerce','EC-X','Fixture 5','020 0000 1234');
    insert into domestic_parcels(id,receiver_name,receiver_phone)
      select ('00000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid,'Page Fixture','020 2222 4040' from generate_series(100,124) n;`);
  const list=async (account,name='',phone='',route=null,year=null,voyage=null,page=0)=>(await db.query('select * from public.domestic_contact_parcel_groups($1,$2,$3,$4,$5,$6,$7)',[uuid(account),name,phone,route,year,voyage,page])).rows;
  const ids=async (...args)=>(await list(...args)).flatMap(row=>row.parcel_ids).sort();
  for(const role of ['anon','authenticated']) {await db.exec('set role '+role);await assert.rejects(list(1,'Alpha'),/permission denied/);await db.exec('reset role');}
  await db.exec('set role service_role');
  for(const args of [[1,'',''],[1,'x'],[1,'%%'],[1,'','12'],[1,'','+856xyz'],[1,'n'.repeat(161)],[1,'Alpha','',null,1800],[1,'Alpha','',null,null,null,-1]]) await assert.rejects(list(...args),/INVALID_CONTACT_SEARCH/);
  for(const role of [1,2,3,4])assert.deepEqual(await ids(role,'alpha company','+856 20 4444 2222','R1',2026,'1'),[uuid(20),uuid(25)]);
  assert.deepEqual(await ids(4,'','020 4444 2222'),[uuid(20),uuid(25)]);
  assert.deepEqual(await ids(4,'','1111856'),[]);
  assert.deepEqual(await ids(4,'Parcel Alpha','4444'),[]); // do not combine parcel and cargo identities
  assert.deepEqual(await ids(4,'alpha','',null,2025),[]);
  assert.deepEqual(await ids(4,'alpha','','other'),[]);
  assert.deepEqual(await ids(4,'alpha','',null,null,'02'),[]);
  assert.deepEqual(await ids(4,'Hidden'),[]);assert.deepEqual(await ids(4,'Mixed'),[]);assert.deepEqual(await ids(4,'','7777'),[]);
  assert.deepEqual(await ids(5,'Hidden'),[uuid(21)]);assert.deepEqual(await ids(1,'Mixed'),[uuid(24)]);
  assert.deepEqual(await ids(4,'Fixture'),[uuid(26)]);assert.deepEqual(await ids(4,'Fixture','','R1'),[]);
  assert.deepEqual(await ids(6,'Company Alias'),[uuid(22)]);assert.deepEqual(await ids(5,'Company Alias'),[]);
  assert.deepEqual(await ids(4,'Archived'),[]);
  assert.deepEqual(await ids(7,'Alpha'),[]);assert.deepEqual(await ids(8,'Alpha'),[]);
  assert.deepEqual(await ids(99,'Alpha'),[]);
  const pages=await Promise.all([0,1,2].map(page=>list(1,'Page Fixture','',null,null,null,page)));
  assert.deepEqual(pages.map(p=>p.length),[11,11,5]);
  assert.equal(new Set(pages.flatMap(p=>p.slice(0,10).flatMap(x=>x.parcel_ids))).size,25);
});
