-- Shared Naver editing is confined to the three company blog categories.
create function lk_private.editor_team_role() returns text language sql stable security definer set search_path='' as $$
  select role from public.profiles where id=(select auth.uid()) and role in ('admin','staff')
  and approval_status='approved' and deletion_status='active' and deleted_at is null
$$;
revoke all on function lk_private.editor_team_role() from public,anon;
grant execute on function lk_private.editor_team_role() to authenticated;

create policy naver_team_read on public.naver_article_sources for select to authenticated
  using ((select lk_private.editor_team_role()) is not null);
create policy naver_team_read_linked_articles on public.website_articles for select to authenticated
  using ((select lk_private.editor_team_role()) is not null and category in ('company','activity','csr') and exists
    (select 1 from public.naver_article_sources s where s.article_id=website_articles.id));

create function lk_private.sync_team_naver_article(p_log_no text, p_article_id uuid, p_version bigint, p_article_revision timestamp with time zone, p_snapshot jsonb, p_patch jsonb, p_category text) returns text
language plpgsql security definer set search_path='' as $$
declare
  state public.naver_article_sources%rowtype;
  current_row public.website_articles%rowtype;
  edited public.website_articles%rowtype;
  actor uuid:=auth.uid(); canonical bytea; attachment jsonb;
begin
  if actor is null or not exists(select 1 from public.profiles where id=actor and role in ('admin','staff')
      and approval_status='approved' and deletion_status='active' and deleted_at is null)
  then raise insufficient_privilege; end if;
  if p_log_no is null or p_log_no !~ '^[1-9][0-9]{0,19}$' or p_category is null or
      p_category not in ('company','activity','csr') or p_article_id is null or
      jsonb_typeof(p_patch) is distinct from 'object' or jsonb_typeof(p_snapshot) is distinct from 'object'
      or not (p_snapshot ?& array['title','body','summary','images','languages','originalDate'])
      or jsonb_typeof(p_snapshot->'images') is distinct from 'array' or jsonb_typeof(p_snapshot->'languages') is distinct from 'object'
      or octet_length(p_snapshot::text)>4000000 then raise exception 'Invalid source'; end if;
  -- Same lock order for insert and update. Readers use a version and article
  -- timestamp captured before fetching the source, so a stale response cannot win.
  perform pg_advisory_xact_lock(hashtextextended('lk.naver.'||p_log_no,0));
  select * into state from public.naver_article_sources where log_no=p_log_no for update;
  select * into current_row from public.website_articles where id=p_article_id for update;
  if current_row.id is not null and (current_row.category <> p_category or current_row.status='archived') then return 'conflict'; end if;
  if lk_private.editor_team_role()='staff' then
    if p_version=0 then
      canonical:=substring(sha256(convert_to('naver-blog/lkgrouplaos/'||p_log_no,'UTF8')) from 1 for 16);
      canonical:=set_byte(set_byte(canonical,6,(get_byte(canonical,6)&15)|128),8,(get_byte(canonical,8)&63)|128);
      if p_article_id<>encode(canonical,'hex')::uuid then raise insufficient_privilege; end if;
    end if;
    if p_patch?'attachments' then
      for attachment in select value from jsonb_array_elements(p_patch->'attachments') loop
        if not coalesce(current_row.attachments,'[]') @> jsonb_build_array(attachment)
          and (coalesce(attachment->>'path','') !~ '^naver:https://(postfiles|blogfiles)[.]pstatic[.]net/'
          or coalesce(attachment->>'mime','') not in ('image/png','image/jpeg','image/webp','image/gif'))
        then raise insufficient_privilege; end if;
      end loop;
    end if;
  end if;
  if p_version=0 then
    if exists(select 1 from public.website_articles a cross join lateral jsonb_array_elements(a.sources) src
      where src->>'url' in ('https://blog.naver.com/lkgrouplaos/'||p_log_no,'https://m.blog.naver.com/lkgrouplaos/'||p_log_no))
      then return 'conflict'; end if;
    if state.log_no is not null or current_row.id is not null then return 'conflict'; end if;
    edited:=jsonb_populate_record(null::public.website_articles,p_patch);
    insert into public.website_articles(id,category,title,title_en,title_lo,body,body_en,body_lo,summary,summary_en,summary_lo,
      original_published_at,status,verified,published_at,updated_by,featured,featured_order,sources,attachments,content_source_languages)
    values(p_article_id,p_category,coalesce(edited.title,''),coalesce(edited.title_en,''),coalesce(edited.title_lo,''),
      coalesce(edited.body,''),coalesce(edited.body_en,''),coalesce(edited.body_lo,''),coalesce(edited.summary,''),
      coalesce(edited.summary_en,''),coalesce(edited.summary_lo,''),(p_snapshot->>'originalDate')::date,
      'published',true,now(),actor,false,null,jsonb_build_array(jsonb_build_object('url','https://blog.naver.com/lkgrouplaos/'||p_log_no)),
      coalesce(edited.attachments,'[]'),p_snapshot->'languages')
    on conflict(id) do nothing;
    if not found then return 'conflict'; end if;
    insert into public.naver_article_sources(log_no,article_id,mode,source_snapshot) values(p_log_no,p_article_id,'managed',p_snapshot);
    return 'published';
  end if;
  if state.version is distinct from p_version or state.mode is distinct from 'managed' or state.article_id is distinct from p_article_id or
      current_row.id is null or current_row.updated_at is distinct from p_article_revision then return 'conflict'; end if;
  if (p_patch-array['title','summary','body','title_en','summary_en','body_en','title_lo','summary_lo','body_lo','attachments'])<>'{}'
    then raise exception 'Invalid source fields'; end if;
  if p_patch<>'{}' then
    edited:=jsonb_populate_record(current_row,p_patch);
    update public.website_articles set title=edited.title,summary=edited.summary,body=edited.body,
      title_en=edited.title_en,summary_en=edited.summary_en,body_en=edited.body_en,
      title_lo=edited.title_lo,summary_lo=edited.summary_lo,body_lo=edited.body_lo,attachments=edited.attachments,
      updated_at=clock_timestamp(),updated_by=actor where id=p_article_id;
  end if;
  update public.naver_article_sources set version=version+1, source_snapshot=p_snapshot, checked_at=clock_timestamp() where log_no=p_log_no;
  return case when p_patch='{}' then 'existing' else 'updated' end;
end $$;
revoke all on function lk_private.sync_team_naver_article(text,uuid,bigint,timestamptz,jsonb,jsonb,text) from public,anon;
grant execute on function lk_private.sync_team_naver_article(text,uuid,bigint,timestamptz,jsonb,jsonb,text) to authenticated;
create or replace function public.sync_naver_article(p_log_no text, p_article_id uuid, p_version bigint, p_article_revision timestamp with time zone, p_snapshot jsonb, p_patch jsonb, p_category text) returns text
language sql security invoker set search_path='' as $$
  select lk_private.sync_team_naver_article(p_log_no,p_article_id,p_version,p_article_revision,p_snapshot,p_patch,p_category)
$$;

create table lk_private.naver_deletion_requests (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.website_articles(id) on delete cascade,
  requested_by uuid not null, requested_at timestamptz not null default now(),
  decision text check (decision in ('approve','reject')), decided_by uuid, decided_at timestamptz
);
create unique index naver_deletion_pending_article on lk_private.naver_deletion_requests(article_id) where decision is null;
alter table lk_private.naver_deletion_requests enable row level security;
revoke all on lk_private.naver_deletion_requests from public,anon,authenticated;

create function lk_private.naver_editor_rows(p_category text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if lk_private.editor_team_role() is null or p_category is null or p_category not in ('company','activity','csr') then
    raise insufficient_privilege; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'title',coalesce(nullif(a.title,''),nullif(a.title_en,''),a.title_lo),
    'status',a.status,'updated_at',a.updated_at,'managed',exists(select 1 from public.naver_article_sources s
      where s.article_id=a.id and s.mode='managed'),'request_id',r.id) order by (r.id is not null) desc,a.original_published_at desc nulls last,a.id)
    from public.website_articles a left join lk_private.naver_deletion_requests r on r.article_id=a.id and r.decision is null
    where a.category=p_category and (a.status<>'archived' or r.id is not null) and exists
    (select 1 from public.naver_article_sources s where s.article_id=a.id)), '[]'::jsonb);
end $$;

create function lk_private.manage_naver_post(p_action text,p_id uuid,p_revision timestamptz,p_input jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  team_role text:=lk_private.editor_team_role(); article public.website_articles%rowtype; edits public.website_articles%rowtype;
  actor uuid:=auth.uid(); key text; target bigint; pending bigint; managed boolean;
  editable text[]:=array['title','summary','body','title_en','summary_en','body_en','title_lo','summary_lo','body_lo'];
begin
  if team_role is null then raise insufficient_privilege; end if;
  if p_action is null or p_action not in ('save','translate','request','approve','reject') or jsonb_typeof(p_input) is distinct from 'object' then
    raise exception 'Invalid action'; end if;
  select * into article from public.website_articles where id=p_id for update;
  if not found or article.category not in ('company','activity','csr') or not exists
    (select 1 from public.naver_article_sources where article_id=p_id) then raise insufficient_privilege; end if;
  if article.updated_at is distinct from p_revision then raise exception 'conflict' using errcode='40001'; end if;
  select id into pending from lk_private.naver_deletion_requests where article_id=p_id and decision is null for update;
  if p_action in ('approve','reject') then
    if team_role<>'admin' then raise insufficient_privilege; end if;
    target:=(p_input->>'request_id')::bigint;
    if pending is null or target is distinct from pending then raise exception 'conflict' using errcode='40001'; end if;
    update lk_private.naver_deletion_requests set decision=p_action,decided_by=actor,decided_at=now() where id=pending;
    if p_action='approve' and article.status<>'archived' then
      update public.website_articles set status='archived',published_at=null,updated_by=actor,updated_at=clock_timestamp() where id=p_id;
    end if;
    return jsonb_build_object('decision',p_action);
  end if;
  if article.status='archived' then raise exception 'archived'; end if;
  if p_action='request' then
    if pending is null then insert into lk_private.naver_deletion_requests(article_id,requested_by) values(p_id,actor); end if;
    return jsonb_build_object('decision','pending');
  end if;
  managed:=exists(select 1 from public.naver_article_sources where article_id=p_id and mode='managed');
  if not managed or p_input='{}'::jsonb or p_input-editable<>'{}'::jsonb then raise insufficient_privilege; end if;
  for key in select jsonb_object_keys(p_input) loop
    if jsonb_typeof(p_input->key)<>'string' or length(p_input->>key)>60000 then raise exception 'Invalid content'; end if;
    if p_action='translate' and (nullif(to_jsonb(article)->>key,'') is not null or btrim(p_input->>key)='') then
      raise exception 'conflict' using errcode='40001'; end if;
  end loop;
  edits:=jsonb_populate_record(article,p_input);
  if p_action='save' and (coalesce(nullif(btrim(edits.title),''),nullif(btrim(edits.title_en),''),nullif(btrim(edits.title_lo),'')) is null
     or coalesce(nullif(btrim(edits.body),''),nullif(btrim(edits.body_en),''),nullif(btrim(edits.body_lo),'')) is null)
  then raise exception 'Incomplete article'; end if;
  update public.website_articles set title=edits.title,summary=edits.summary,body=edits.body,
      title_en=edits.title_en,summary_en=edits.summary_en,body_en=edits.body_en,title_lo=edits.title_lo,summary_lo=edits.summary_lo,body_lo=edits.body_lo,
      status=case when p_action='save' then 'published' else article.status end,
      verified=case when p_action='save' then true else article.verified end,
      published_at=case when p_action='save' and article.status<>'published' then now() else article.published_at end,
      auto_content_translations=case when p_action='translate' then coalesce(article.auto_content_translations,'{}')||p_input else article.auto_content_translations end,
      updated_by=actor,updated_at=clock_timestamp() where id=p_id returning * into article;
  return to_jsonb(article);
end $$;
create function public.naver_editor_rows(p_category text) returns jsonb language sql security invoker set search_path='' as $$
  select lk_private.naver_editor_rows(p_category) $$;
create function public.manage_naver_post(p_action text,p_id uuid,p_revision timestamptz,p_input jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select lk_private.manage_naver_post(p_action,p_id,p_revision,p_input) $$;
revoke all on function lk_private.naver_editor_rows(text),public.naver_editor_rows(text),
  lk_private.manage_naver_post(text,uuid,timestamptz,jsonb),public.manage_naver_post(text,uuid,timestamptz,jsonb) from public,anon;
grant execute on function lk_private.naver_editor_rows(text),public.naver_editor_rows(text),
  lk_private.manage_naver_post(text,uuid,timestamptz,jsonb),public.manage_naver_post(text,uuid,timestamptz,jsonb) to authenticated;

-- Keep the modifier's name as observed at the time, even after a message or account is removed.
create table lk_private.support_reply_audit (
  event_id bigint generated always as identity primary key, quote_id bigint not null references public.quote_requests(id) on delete cascade,
  message_id bigint not null, action text not null check(action in ('send','edit','delete')),
  actor_id uuid not null, actor_name text not null, acted_at timestamptz not null default clock_timestamp()
);
create index support_reply_audit_thread on lk_private.support_reply_audit(quote_id,event_id desc);
alter table lk_private.support_reply_audit enable row level security;
revoke all on lk_private.support_reply_audit from public,anon,authenticated;
create function lk_private.change_unread_team_reply(p_message_id bigint,p_action text,p_body text)
returns void language plpgsql security definer set search_path='' as $$
declare thread_id bigint; actor uuid:=auth.uid(); actor_name text;
begin
  if lk_private.editor_team_role() is null then raise insufficient_privilege; end if;
  if p_action not in ('edit','delete') or p_action is null or
      (p_action='edit' and (p_body is null or length(btrim(p_body)) not between 1 and 10000)) then raise exception 'Invalid reply'; end if;
  select quote_id into thread_id from public.quote_messages where id=p_message_id;
  perform 1 from public.quote_requests where id=thread_id and hidden_at is null and deletion_requested_at is null for update;
  if not found then raise exception 'This conversation is no longer editable'; end if;
  perform 1 from public.quote_messages where id=p_message_id and quote_id=thread_id and sender_role='admin' and viewed_at is null for update;
  if not found then raise exception '고객이 확인했거나 삭제된 답신은 변경할 수 없습니다.'; end if;
  select coalesce(nullif(btrim(p.name),''),actor::text) into actor_name from public.profiles p where p.id=actor;
  if p_action='edit' then
    update public.quote_messages set message=btrim(p_body),updated_at=now() where id=p_message_id;
  else
    delete from public.user_notifications where related_quote_message_id=p_message_id and is_read=false;
    delete from public.quote_messages where id=p_message_id;
    if not exists(select 1 from public.quote_messages where quote_id=thread_id and sender_role='admin') then
      update public.quote_requests set status='pending',updated_at=now() where id=thread_id;
    end if;
  end if;
  insert into lk_private.support_reply_audit(quote_id,message_id,action,actor_id,actor_name) values(thread_id,p_message_id,p_action,actor,actor_name);
end $$;
create or replace function public.update_special_quote_admin_reply(p_message_id bigint,p_message text)
returns void language sql security invoker set search_path='' as $$ select lk_private.change_unread_team_reply(p_message_id,'edit',p_message) $$;
create or replace function public.delete_special_quote_admin_reply(p_message_id bigint)
returns void language sql security invoker set search_path='' as $$ select lk_private.change_unread_team_reply(p_message_id,'delete',null) $$;
revoke all on function lk_private.change_unread_team_reply(bigint,text,text),public.update_special_quote_admin_reply(bigint,text),
  public.delete_special_quote_admin_reply(bigint) from public,anon;
grant execute on function lk_private.change_unread_team_reply(bigint,text,text),public.update_special_quote_admin_reply(bigint,text),
  public.delete_special_quote_admin_reply(bigint) to authenticated;

create or replace function public.open_support_request(p_quote_id bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare q public.quote_requests%rowtype; manager boolean:=coalesce(public.current_role(),'') in ('admin','staff'); result jsonb;
begin
 if auth.uid() is null then raise exception '로그인이 필요합니다.'; end if;
 select * into q from public.quote_requests where id=p_quote_id and hidden_at is null for update;
 if not found or not (manager or q.requested_by=auth.uid()) then raise exception '요청을 찾을 수 없거나 조회 권한이 없습니다.'; end if;
 if manager then
   update public.quote_requests set admin_viewed_at=coalesce(admin_viewed_at,now()),admin_viewed_by=coalesce(admin_viewed_by,auth.uid()) where id=q.id returning * into q;
   update public.user_notifications n set is_read=true,read_at=now()
     where n.related_quote_id=q.id and not n.is_read and n.notification_type in ('support_request','support_followup');
   update public.quote_messages set viewed_at=coalesce(viewed_at,now()) where quote_id=q.id and sender_role='member' and viewed_at is null;
 end if;
 if q.requested_by=auth.uid() then
   update public.quote_messages set viewed_at=coalesce(viewed_at,now()) where quote_id=q.id and sender_role='admin' and viewed_at is null;
   update public.user_notifications set is_read=true,read_at=now() where related_quote_id=q.id and user_id=auth.uid() and not is_read;
 end if;
 result:=to_jsonb(q)-'client_request_id';
 if manager and lk_private.editor_team_role() is not null then
   result:=result || jsonb_build_object('team_reply_history',coalesce((select jsonb_agg(jsonb_build_object(
     'message_id',h.message_id,'action',h.action,'actor',h.actor_name,'at',h.acted_at) order by h.event_id desc)
     from lk_private.support_reply_audit h where h.quote_id=q.id),'[]'::jsonb));
 end if;
 if not manager then result:=result-'admin_note'-'admin_viewed_by'-'deleted_by'; end if;
 return result || jsonb_build_object('messages',coalesce((select jsonb_agg(to_jsonb(m)-'client_message_id' order by m.created_at,m.id) from public.quote_messages m where m.quote_id=q.id),'[]'::jsonb));
end $$;
revoke all on function public.open_support_request(bigint) from public,anon;
grant execute on function public.open_support_request(bigint) to authenticated;

create or replace function public.send_support_reply(p_quote_id bigint, p_message text, p_contact text DEFAULT ''::text, p_attachments jsonb DEFAULT '[]'::jsonb, p_client_id uuid DEFAULT NULL::uuid) returns bigint language plpgsql security definer set search_path='' as $$
declare q public.quote_requests%rowtype; manager boolean:=coalesce(public.current_role(),'') in ('admin','staff'); v_id bigint; a jsonb; clean jsonb:='[]'; v_meta jsonb;
begin
 if manager and lk_private.editor_team_role() is null then raise insufficient_privilege; end if;
 if auth.uid() is null then raise exception '로그인이 필요합니다.'; end if;
 select * into q from public.quote_requests where id=p_quote_id and hidden_at is null for update;
 if not found or not (manager or q.requested_by=auth.uid()) then raise exception '회신 권한이 없습니다.'; end if;
 if q.deletion_requested_at is not null then raise exception '삭제 대기 중인 요청에는 회신할 수 없습니다.'; end if;
 if p_client_id is not null then select id into v_id from public.quote_messages where quote_id=q.id and sender_id=auth.uid() and client_message_id=p_client_id; if found then return v_id; end if; end if;
 if length(trim(coalesce(p_message,'')))=0 or length(p_message)>10000 or length(coalesce(p_contact,''))>500 then raise exception '회신 내용과 연락처를 확인해 주세요.'; end if;
 if p_attachments is null or jsonb_typeof(p_attachments)<>'array' or jsonb_array_length(p_attachments)>5 then raise exception '첨부파일은 최대 5개입니다.'; end if;
 for a in select value from jsonb_array_elements(p_attachments) loop
   if split_part(a->>'path','/',1)<>q.id::text or not coalesce(public.support_file_access(a->>'path',true),false) or length(coalesce(a->>'name','')) not between 1 and 180 then raise exception '첨부파일을 확인해 주세요.'; end if;
   select metadata into v_meta from storage.objects where bucket_id='quote-attachments' and name=a->>'path';
   if not found or coalesce((v_meta->>'size')::bigint,0)>10485760 then raise exception '첨부파일 업로드를 확인해 주세요.'; end if;
   clean:=clean||jsonb_build_array(jsonb_build_object('path',a->>'path','name',a->>'name','size',coalesce((v_meta->>'size')::bigint,0)));
 end loop;
 if manager then perform public.open_support_request(q.id); end if;
 insert into public.quote_messages(quote_id,sender_id,sender_role,message,reply_contact,attachments,client_message_id)
 values(q.id,auth.uid(),case when manager then 'admin' else 'member' end,trim(p_message),trim(coalesce(p_contact,'')),clean,p_client_id) returning id into v_id;
 update public.quote_requests set status=case when manager then 'replied' else 'pending' end,updated_at=now() where id=q.id;
 if manager then
   insert into lk_private.support_reply_audit(quote_id,message_id,action,actor_id,actor_name)
     select q.id,v_id,'send',auth.uid(),coalesce(nullif(btrim(p.name),''),p.id::text) from public.profiles p where p.id=auth.uid();
 end if;
 return v_id;
end $$;
revoke all on function public.send_support_reply(bigint,text,text,jsonb,uuid) from public,anon;
grant execute on function public.send_support_reply(bigint,text,text,jsonb,uuid) to authenticated;
