-- An approved BASE stays downloadable longer than its upload history. Keep one
-- last removed rule per physical contact and route, and forget it upon restoration.
create table lk_private.base_remark_removals (
 route_key text not null,
 customer_name text not null,
 phone text not null,
 phone_display text not null,
 content text not null,
 primary key (route_key,customer_name,phone)
);
alter table lk_private.base_remark_removals enable row level security;
revoke all on lk_private.base_remark_removals from public,anon,authenticated;
grant select on lk_private.base_remark_removals to service_role;

create function lk_private.record_base_remark_removal() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op<>'INSERT' and old.active and
   (tg_op='DELETE' or not new.active or (old.customer_name,old.phone) is distinct from (new.customer_name,new.phone)) and
   old.customer_name<>'' and old.phone<>'' and old.content<>'' then
  insert into lk_private.base_remark_removals (route_key,customer_name,phone,phone_display,content)
  values(old.route_key,old.customer_name,old.phone,old.phone_display,old.content)
  on conflict(route_key,customer_name,phone) do update set phone_display=excluded.phone_display,content=excluded.content;
 end if;
 if tg_op<>'DELETE' and new.active then
  delete from lk_private.base_remark_removals m where m.route_key=new.route_key and m.customer_name=new.customer_name and m.phone=new.phone;
 end if;
 return null;
end
$$;
revoke all on function lk_private.record_base_remark_removal() from public,anon,authenticated,service_role;
create trigger record_base_remark_removal after insert or delete or update of customer_name,phone,active
on public.customer_statement_share_rules for each row execute function lk_private.record_base_remark_removal();

-- Preserve other deployed identity-context fields, function attributes and ACL.
do $patch$
declare definition text:=pg_get_functiondef('public.lk_excel_identity_context(text)'::regprocedure);
        anchor text:=$a$ 'delivery_removals',(select$a$;
begin
 if strpos(definition,anchor)=0 or strpos(definition,$a$'remark_removals'$a$)>0 then
  raise exception 'Unexpected BASE export context definition';
 end if;
 execute replace(definition,anchor,$a$ 'remark_removals',(select coalesce(jsonb_agg(to_jsonb(r)),'[]')
   from lk_private.base_remark_removals r where r.route_key=p_route_key),
$a$||anchor);
end
$patch$;
