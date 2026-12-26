-- Run after the review_excel_customers migration. Only routine definitions
-- and immutable normalizers are used. All input and writes are synthetic.
begin;
set local search_path=pg_catalog,pg_temp;
create temp table profiles (id uuid default gen_random_uuid(),role text,approval_status text,deletion_status text,deleted_at timestamptz);
create function pg_temp.actor() returns uuid language sql stable as $$
  select id from pg_temp.profiles limit 1
$$;
create temp table customer_registry (
  id uuid primary key default gen_random_uuid(),customer_no bigint,name text,phone text,merged_into uuid,
  name_key text generated always as (public.lk_registry_name(name)) stored,
  phone_key text generated always as (public.lk_registry_phone(phone)) stored
);
create temp table customer_registry_aliases(customer_registry_id uuid,name_key text,phone_key text);
create temp table customer_registry_separation_names(name_key text);
insert into pg_temp.customer_registry(customer_no,name,phone) values
  (101,'Sample Alpha','010-0000-0123'),
  (102,'Sample Beta','010-0000-0313 / 020-0000-0145'),
  (103,'Shared Person','020-0000-0123'),
  (104,'Shared Person','020-0000-0124'),
  (105,'Different Payer','020-0000-0123'),
  (106,'Separate','020-0000-0125'),
  (107,'Retired','020-0000-0126'),
  (108,'수취인 불명 / Unverified','020-0000-0127');
update pg_temp.customer_registry set merged_into=gen_random_uuid() where customer_no=107;
insert into pg_temp.customer_registry_aliases select id,'formername','02000000777' from pg_temp.customer_registry where customer_no=101;
insert into pg_temp.customer_registry_separation_names values ('separate');
do $copy$
declare d text; f text;
begin
  foreach f in array array['lk_private.shipment_phone_pairs(text)','lk_private.excel_phone_gap(text,text)','public.review_excel_customers(jsonb)'] loop
    d:=pg_get_functiondef(f::regprocedure);
    d:=replace(replace(d,'lk_private.','pg_temp.'),'public.review_excel_customers','pg_temp.review_excel_customers');
    d:=replace(replace(replace(d,'public.customer_registry','pg_temp.customer_registry'),'public.profiles','pg_temp.profiles'),'auth.uid()','pg_temp.actor()');
    d:=replace(d,'SECURITY DEFINER','SECURITY INVOKER');
    if d not like 'CREATE OR REPLACE FUNCTION pg_temp.%' then raise exception 'Bad test target'; end if;
    execute d;
  end loop;
end $copy$;

do $test$
declare g jsonb; item jsonb; state text; user_role text;
begin
  -- Include anonymous callers and disabled or unapproved staff.
  foreach state in array array['anonymous','partner','member','pending','deleted','inactive'] loop
    truncate pg_temp.profiles;
    if state<>'anonymous' then
      insert into pg_temp.profiles(role,approval_status,deletion_status,deleted_at)
      values(case when state in ('partner','member') then state else 'staff' end,
        case when state='pending' then 'pending' else 'approved' end,
        case when state='inactive' then 'inactive' else 'active' end,
        case when state='deleted' then now() else null end);
    end if;
    begin
      perform pg_temp.review_excel_customers('[]');
      raise exception 'Access allowed for %',state;
    exception when insufficient_privilege then null;
    end;
  end loop;
  foreach user_role in array array['staff','admin'] loop
    truncate pg_temp.profiles;
    insert into pg_temp.profiles(role) values(user_role);
    g:=pg_temp.review_excel_customers('[
      {"name":"Sample Alpha","phone":"+82 10 0000 0123"},
      {"name":"Sample Beta","phone":"+856 20 0000 0145"},
      {"name":"Former Name","phone":"02000000777"},
      {"name":"Retired","phone":"0200000126"},
      {"name":"New Recipient","phone":"02000000345"},
      {"name":"수취인 불명 / ???","phone":"02000000123"},
      {"name":"Unknown","phone":""},
      {"name":"Unverified","phone":"02000000127"}
    ]');
    if g is distinct from '{"groups":[]}'::jsonb then raise exception 'Unexpected candidate'; end if;
    g:=pg_temp.review_excel_customers('[
      {"name":"Sample Alpha","phone":"0100000123"},
      {"name":"Sample Alpha","phone":"0100000123"},
      {"name":"Sample Alpha","phone":"010000023"},
      {"name":"Sample Alphx","phone":"01000000123"},
      {"name":"Sample Beta","phone":"02011111111"},
      {"name":"Shared Person","phone":"02033333333"},
      {"name":"Separate","phone":"02011111111"},
      {"name":"수취인 불명 / Sample Alpha","phone":"0100000123"},
      {"name":"Other","phone":"02000000123"}
    ]')->'groups';
    if jsonb_array_length(g)<>8 or g#>'{0,indices}' is distinct from '[0,1]'::jsonb
       or g#>>'{0,candidates,0,reason}' is distinct from 'missing_digits'
       or g#>>'{1,candidates,0,reason}' is distinct from 'missing_digits'
       or g#>>'{2,candidates,0,reason}' is distinct from 'same_phone'
       or g#>>'{3,candidates,0,reason}' is distinct from 'same_name'
       or g#>>'{4,protected}' is distinct from 'true' or jsonb_array_length(g#>'{4,candidates}')<>2
       or g#>>'{5,protected}' is distinct from 'true'
       or g#>>'{6,candidates,0,name}' is distinct from '수취인 불명 / Sample Alpha'
       or g#>>'{7,protected}' is distinct from 'true' or jsonb_array_length(g#>'{7,candidates}')<>2
       then raise exception 'Mismatch in candidate list %',g;
    end if;
    for item in select c from jsonb_array_elements(g) z cross join lateral jsonb_array_elements(z->'candidates') c loop
      if not exists(select from pg_temp.customer_registry r where r.customer_no=(item->>'customer_no')::bigint
          and r.name=public.lk_customer_base_name(item->>'name') and r.phone=item->>'phone')
          or item ?| array['id','name_key','phone_key'] then raise exception 'Invalid projected contact'; end if;
    end loop;
    begin
      perform pg_temp.review_excel_customers((select jsonb_agg('{}'::jsonb) from generate_series(1,1001)));
      raise exception 'Batch limit not enforced';
    exception when raise_exception then if sqlerrm<>'INVALID_CUSTOMERS' then raise; end if;
    end;
  end loop;
  if (select count(*) from pg_temp.customer_registry)<>8 then raise exception 'Unexpected write'; end if;
end $test$;
select 'preflight verified' as result;
rollback;
