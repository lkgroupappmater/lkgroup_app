create or replace function lk_private.content_translation_inputs()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  data jsonb := to_jsonb(new);
  previous jsonb := case when tg_op='UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  prior_marks jsonb := coalesce(previous->'auto_content_translations','{}'::jsonb);
  requested jsonb := data->'auto_content_translations';
  marks jsonb := '{}'::jsonb;
  changes jsonb := '{}'::jsonb;
  name text;
  lang text;
  key text;
  source text;
  value text;
  generated boolean;
begin
  foreach name in array tg_argv loop
    source := data->>name;
    foreach lang in array array['en','lo'] loop
      key := name||'_'||lang;
      value := data->>key;
      generated := false;
      if prior_marks->>key=md5(previous->>key) and value is not distinct from previous->>key then
        if source is distinct from previous->>name then value := null;
        else generated := true; end if;
      elsif requested is distinct from prior_marks and requested->>key=value and nullif(btrim(value),'') is not null then
        generated := true;
      end if;
      -- Older clients require a nonempty reply from their translator. A Korean
      -- source echo is a deferred field, not an English/Lao translation.
      if (source ~ '[가-힣]' or (tg_table_name='shipping_schedules' and name='status'))
         and btrim(value)=btrim(source) and
         (tg_op='INSERT' or source is distinct from previous->>name or value is distinct from previous->>key or generated) then
        value := null;
        generated := false;
      end if;
      if nullif(btrim(value),'') is null and tg_table_name='shipping_schedules' then
        value := lk_private.schedule_local_translation(name,source,lang);
        generated := value is not null;
      end if;
      if tg_table_name='website_articles' and value is null then value:=''; end if;
      if value is distinct from data->>key then changes:=changes||jsonb_build_object(key,value); end if;
      if generated and value is not null then marks:=marks||jsonb_build_object(key,md5(value)); end if;
    end loop;
  end loop;
  return jsonb_populate_record(new,changes||jsonb_build_object('auto_content_translations',marks));
end;
$$;
