-- Preserve manual translations while allowing generated copy to follow source edits.
-- Existing translations have no provenance and keep their current value.
alter table public.shipping_schedules add column auto_content_translations jsonb not null default '{}';
alter table public.notices add column auto_content_translations jsonb not null default '{}';
alter table public.website_articles add column auto_content_translations jsonb not null default '{}';

create function lk_private.schedule_local_translation(field_name text, source_text text, lang text)
returns text language plpgsql immutable strict set search_path='' as $$
declare
  txt text := btrim(source_text);
  en boolean := lang='en';
  phrase record;
  months text[];
  mon integer;
begin
  if lang not in ('en','lo') or txt='' then return null; end if;
  if field_name='status' then
    select case when en then s.english else s.lao end into txt
    from (values ('scheduled','Scheduled','ຕາມກຳນົດ'),('in_transit','In transit','ກຳລັງຂົນສົ່ງ'),
      ('arrived','Arrived','ມາຮອດແລ້ວ'),('completed','Completed','ສຳເລັດແລ້ວ'),
      ('delayed','Delayed','ລ່າຊ້າ'),('cancelled','Cancelled','ຍົກເລີກ')) as s(code,english,lao)
    where s.code=lower(btrim(source_text));
    return txt;
  end if;
  if txt !~ '[가-힣]' then return null; end if;
  -- Only translate complete known schedule wording. Unrecognised prose stays
  -- available for post-save translation or an explicitly supplied translation.
  if field_name <> 'detail' and txt ~ '[[:cntrl:]]' then return null; end if;
  if field_name='detail' then
    txt := replace(txt,'LK무역(한국➡라오스)정기 해상물류 안내드립니다.',case when en then 'LK Trading regular sea freight service (Korea → Laos).' else 'ບໍລິການຂົນສົ່ງປະຈຳທາງທະເລຂອງ LK Trading (ເກົາຫຼີ → ລາວ).' end);
    txt := replace(txt,'항시 접수 중, 단 항차별 운송',case when en then 'Cargo is accepted at all times and shipped by voyage.' else 'ຮັບສິນຄ້າຕະຫຼອດ ແລະ ຂົນສົ່ງຕາມແຕ່ລະຖ້ຽວ.' end);
    months := case when en then array['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec']
      else array['ມັງກອນ','ກຸມພາ','ມີນາ','ເມສາ','ພຶດສະພາ','ມິຖຸນາ','ກໍລະກົດ','ສິງຫາ','ກັນຍາ','ຕຸລາ','ພະຈິກ','ທັນວາ'] end;
    for mon in 1..12 loop
      txt := regexp_replace(txt, '([0-9]{4})년[[:blank:]]*0?'||mon||'월[[:blank:]]*([0-9]{1,2})일',
        '\2 '||months[mon]||' \1','g');
      txt := regexp_replace(txt, '\m0?'||mon||'월[[:blank:]]*([0-9]{1,2})일','\1 '||months[mon],'g');
    end loop;
    txt := regexp_replace(txt,'([0-9]{4})년','\1','g');
    txt := regexp_replace(txt,'([0-9]+)항차',(case when en then 'Voyage ' else 'ຖ້ຽວທີ ' end)||'\1','g');
    txt := regexp_replace(txt,'낮[[:blank:]]*12시',(case when en then 'noon' else '12:00' end),'g');
    txt := regexp_replace(txt,'오후[[:blank:]]*([0-9]{1,2})시[[:blank:]]*([0-9]{2})분',
      (case when en then '\1:\2 PM' else '\1:\2 ຕອນບ່າຍ' end),'g');
    txt := regexp_replace(txt,'오전[[:blank:]]*([0-9]{1,2})시[[:blank:]]*([0-9]{2})분',
      (case when en then '\1:\2 AM' else '\1:\2 ຕອນເຊົ້າ' end),'g');
  end if;
  for phrase in select * from (values
    ('한국 인천항','Incheon Port, Korea','ທ່າເຮືອອິນຊອນ, ເກົາຫຼີ'),('인천 국제 공항','Incheon International Airport','ສະໜາມບິນສາກົນອິນຊອນ'),
    ('인천 국제공항','Incheon International Airport','ສະໜາມບິນສາກົນອິນຊອນ'),
    ('라오스 왓따이 공항','Wattay International Airport, Laos','ສະໜາມບິນສາກົນວັດໄຕ, ລາວ'),
    ('라오스 비엔티엔','Vientiane, Laos','ວຽງຈັນ, ລາວ'),('라오스 비엔티안','Vientiane, Laos','ວຽງຈັນ, ລາວ'),
    ('안녕하세요!','Hello!','ສະບາຍດີ!'),('도착/출고','Arrival/dispatch','ມາຮອດ/ຈ່າຍສິນຄ້າ'),
    ('도착/반출','Arrival/release','ມາຮອດ/ນຳສິນຄ້າອອກ'),('라오스 도착','Arrival in Laos','ມາຮອດລາວ'),
    ('태국 도착','Arrival in Thailand','ມາຮອດໄທ'),('물품 출고','Cargo dispatch','ຈ່າຍສິນຄ້າ'),
    ('항차 마감','Voyage cutoff','ປິດຮັບສິນຄ້າ'),('출항 날짜','Departure date','ວັນອອກເຮືອ'),
    ('해상물류','Sea freight','ຂົນສົ່ງທາງທະເລ'),('항공 물류','Air freight','ຂົນສົ່ງທາງອາກາດ'),
    ('공지','Notice','ແຈ້ງການ'),('일 정','Schedule','ຕາຕະລາງ'),('일정','Schedule','ຕາຕະລາງ'),
    ('예정','estimated','ຄາດຄະເນ'),('예상','estimated','ຄາດຄະເນ'),('마감','Cutoff','ປິດຮັບສິນຄ້າ'),
    ('한국','Korea','ເກົາຫຼີ'),('라오스','Laos','ລາວ'),('태국','Thailand','ໄທ'),('베트남','Vietnam','ຫວຽດນາມ'),
    ('중국','China','ຈີນ'),('캄보디아','Cambodia','ກຳປູເຈຍ'),('항공 특송','Air Express','ດ່ວນທາງອາກາດ'),
    ('해상','Sea','ທາງທະເລ'),('항공','Air','ທາງອາກາດ'),('육로','Land','ທາງບົກ')
  ) as d(korean,english,lao) order by length(korean) desc loop
    txt:=replace(txt,phrase.korean,case when en then phrase.english else phrase.lao end);
  end loop;
  if txt ~ '[가-힣]' then return null; end if;
  return replace(txt,'->',' → ');
end;
$$;
revoke all on function lk_private.schedule_local_translation(text,text,text) from public,anon,authenticated;

-- Use a private trigger to call the restricted, pure lookup helper. This
-- function only modifies NEW; the writer's ordinary table RLS still applies.
create function lk_private.content_translation_inputs()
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
      if source ~ '[가-힣]' and btrim(value)=btrim(source) and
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
revoke all on function lk_private.content_translation_inputs() from public,anon,authenticated;

create trigger content_translation_inputs before insert or update on public.shipping_schedules
for each row execute function lk_private.content_translation_inputs('route','origin','destination','status','detail');
create trigger content_translation_inputs before insert or update on public.notices
for each row execute function lk_private.content_translation_inputs('title','content');
create trigger content_translation_inputs before insert or update on public.website_articles
for each row execute function lk_private.content_translation_inputs('title','summary','body');

-- A background translation PATCH can happen long after the original save. It
-- must not advance the revision of an older announcement for the same voyage.
drop trigger member_voyage_dates_capture on public.shipping_schedules;
create trigger member_voyage_dates_capture after insert or delete or update of
  route,route_category,year,voyage,origin,destination,status,detail,attachments,
  booking_close_date,eta,etd,arrival_date,departure_date,estimated_arrival_date,
  estimated_dispatch_date,laos_arrived_on,laos_dispatched_on,is_visible,deletion_status,deleted_at
on public.shipping_schedules for each row execute function lk_private.remember_member_voyage_dates();
