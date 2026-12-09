import {test, before, after} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {PGlite} from '@electric-sql/pglite';

const source = path => readFileSync(new URL(path, import.meta.url), 'utf8');
const migration = path => source('../supabase/migrations/' + path);
let db;
const query = async (sql, params=[]) => (await db.query(sql,params)).rows;
const policies = (route, voyage, rules) => query('select import_excel_workbook_policy($1,2026,$2,$3,$4)', [route,voyage,voyage==='00'?'example_BASE.xlsm':'example_V12.xlsm',rules]);
const shipments = () => query('select id,route_key,source_no,customer_name,destination_address,local_company from local_delivery_profiles order by id');
const remarks = () => query('select id,route_key,source_no,content from customer_statement_share_rules order by id');
const identity = rows => rows.map(({id,route_key,source_no})=>[id,route_key,source_no]);
before(async()=>{
 db=new PGlite();
 await db.exec(source('./fixtures/shared-delivery-before.sql'));
 await db.exec(migration('20261113020352_synchronize_kr_la_sea_air_delivery_base.sql'));
 await db.exec(`
  alter table route_definitions add column status text default 'active';
  create table shipment_excel_base_templates(route_key text,active boolean,policy_summary jsonb);
  create table customer_registry(id uuid primary key,merged_into uuid);
  create table customer_registry_aliases(customer_registry_id uuid references customer_registry,name_key text,phone_key text,unique(name_key,phone_key));
  alter table customer_statement_share_rules add column updated_at timestamptz default now(), add unique(route_key,source_no), add primary key(id);
  insert into customer_registry values ('00000000-0000-4000-8000-000000000099',null);
  insert into customer_registry_aliases select '00000000-0000-4000-8000-000000000099',public.lk_registry_name(n),'02011111111' from unnest(array['Example A','Alias A']) n;
  insert into local_delivery_profiles(route_key,source_no,customer_name,phone,delivery_type,destination_address,local_company,preferred,active,updated_at) values
    ('kr_la_sea',51,'Example A','02011111111','province','latest','NEW',true,true,'2026-12-01'),
    ('th_la_land',40,'Alias A','02011111111','province','old','OLD',true,true,'2026-09-01'),
    ('th_la_land',51,'Independent','02022222222','province','separate','OTHER',true,true,'2026-09-01'),
    ('kr_la_sea',10001,'City A','02033333333','city','city latest','CITY',false,true,'2026-12-01'),
    ('th_la_land',65,'City A','02033333333','city','old city','CITY',false,true,'2026-09-01');
  insert into customer_statement_share_rules(route_key,source_no,customer_name,phone,phone_display,content,active,updated_at) values
    ('kr_la_sea',2,'Example A','02011111111','020 1111 1111','current notice',true,'2026-12-01'),
    ('kr_la_air',5,'Alias A','02011111111','020 1111 1111','old notice',true,'2026-09-01'),
    ('th_la_land',8,'Example A','02011111111','020 1111 1111','old notice',true,'2026-10-01');
  insert into customer_rate_overrides(customer_name,phone,route_key,discount_percent) values
    ('Example A','02011111111','kr_la_sea',0.2),('Example A','02011111111','kr_la_air',0.05);
  insert into excel_workbook_policies(route_key,shipment_year,voyage,changes) values('th_la_land',2026,'12','{"deliveries":{"province|40":{"patch":{"paid_by":"voyage-only"}}}}');
 `);
 const before=await shipments(),oldRemarks=await remarks();
 await db.exec('begin;'+migration('20261209030517_share_base_delivery_and_remarks.sql')+'commit;');
 const snapshot=await shipments(),afterRemarks=await remarks();
 for(const [prev,next] of [[before,snapshot],[oldRemarks,afterRemarks]])assert.deepEqual(identity(next.filter(x=>prev.some(y=>y.id===x.id))),identity(prev));
 await db.query("select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false)");
});
after(async()=>{await db?.close();});

test('reconciles by verified customer even when source numbers overlap, with no unrelated route',async()=>{
 const data=await shipments();
 assert.equal(data.find(x=>x.route_key==='th_la_land'&&x.source_no===40).local_company,'NEW');
 assert.equal(data.find(x=>x.route_key==='th_la_land'&&x.source_no===51).local_company,'OTHER');
 assert.equal(data.find(x=>x.route_key==='th_la_land'&&x.source_no===65).destination_address,'city latest');
 assert.ok((await remarks()).every(x=>x.content==='current notice'));
 assert.equal(data.some(x=>x.route_key==='la_kr_air'),false);
 assert.equal(data.filter(x=>x.customer_name==='Independent').length,3);
 assert.equal(data.find(x=>x.route_key==='kr_la_sea'&&x.customer_name==='Independent').source_no,52);
});
test('an empty phone resolves only through an unambiguous registered customer ID',async()=>{
 await query("insert into customer_registry values('00000000-0000-4000-8000-000000000098',null)");
 await query("insert into customer_registry_aliases values ('00000000-0000-4000-8000-000000000099','empty','')");
 assert.match((await query("select lk_private.base_contact_key('Empty','') k"))[0].k,/^id:/);
 await query("insert into customer_registry_aliases values ('00000000-0000-4000-8000-000000000098','empty','02000000000')");
 assert.equal((await query("select lk_private.base_contact_key('Empty','') k"))[0].k,null);
});
test('Thai admin edit and partial sea BASE propagate by customer and keep the other worksheet',async()=>{
 const existing=identity(await shipments());
 await query("update local_delivery_profiles set destination_address='from Thai' where route_key='th_la_land' and source_no=40");
 const data=await shipments();
 assert.equal(data.filter(x=>x.destination_address==='from Thai').length,3);
 const list=await query("select * from local_delivery_profiles where route_key='kr_la_sea' and delivery_type='province'");
 list.find(x=>x.source_no===51).local_company='UPDATE';
 await policies('kr_la_sea','00',{deliveries:list,delivery_sections:['province']});
 const updated=await shipments();
 assert.deepEqual(identity(updated),existing);
 assert.equal(updated.filter(x=>x.local_company==='UPDATE').length,3);
 assert.equal(updated.filter(x=>x.destination_address==='city latest').length,3);
 assert.deepEqual((await query('select discount_percent from customer_rate_overrides order by discount_percent')).map(r=>Number(r.discount_percent)),[0.05,0.2]);
 assert.equal((await query("select changes#>>'{deliveries,province|40,patch,paid_by}' v from excel_workbook_policies where voyage='12'"))[0].v,'voyage-only');
});
test('Remark import preserves per-route row numbers and IDs; a voyage note does not change BASE',async()=>{
 const before=await remarks(), rows=await query("select * from customer_statement_share_rules where route_key='th_la_land'");
 rows[0].content='shared update';
 await policies('th_la_land','00',{shares:rows});
 const after=await remarks();assert.deepEqual(identity(after),identity(before));assert.ok(after.every(x=>x.content==='shared update'));
 rows[0].content='only voyage 12';
 await policies('th_la_land','12',{shares:rows});assert.deepEqual(await remarks(),after);
 await policies('th_la_land','00',{});assert.deepEqual(await remarks(),after);
});
test('reopening an older BASE retains imported customers absent from that file',async()=>{
 const all=await shipments();
 const rows=await query("select * from local_delivery_profiles where route_key='kr_la_sea' and delivery_type='province' and customer_name<>'Independent'");
 await policies('kr_la_sea','00',{deliveries:rows,delivery_sections:['province']});
 assert.deepEqual(await shipments(),all);
});
test('explicit city clear affects only eligible copies of those city records',async()=>{
 const province=(await shipments()).filter(x=>x.local_company!=='CITY');
 await policies('kr_la_sea','00',{deliveries:[],delivery_sections:['city']});
 assert.deepEqual(await shipments(),province);
});
test('a newly verified regional BASE receives just its authored section, including later edits',async()=>{
 await query("insert into shipment_excel_base_templates values ('la_kr_air',true,$1)",[{integrity:{base_rule_sections:['remark']}}]);
 const newRows=await query("select * from customer_statement_share_rules where route_key='la_kr_air'");
 assert.equal(newRows.length,1);assert.equal(newRows[0].content,'shared update');
 assert.equal((await query("select * from local_delivery_profiles where route_key='la_kr_air'")).length,0);
 await query("update customer_statement_share_rules set content='new route edit' where route_key='la_kr_air'");
 assert.ok((await remarks()).every(r=>r.content==='new route edit'));
});
test('a non-admin cannot use cross-route delivery and Remark updates',async()=>{
 await query("select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false)");
 await assert.rejects(query("update local_delivery_profiles set local_company='DENIED' where route_key='th_la_land' and source_no=40"));
 await assert.rejects(query("update customer_statement_share_rules set content='DENIED' where route_key='th_la_land'"));
});
