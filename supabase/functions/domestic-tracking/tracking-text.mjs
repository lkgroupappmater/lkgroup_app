// Only decorate the already-authorized response. Keep raw carrier history intact,
// including original date formats, scan codes, names and telephone numbers.
const lao = /[\u0E80-\u0EFF]/u;
const clean = value => String(value ?? '').normalize('NFC').replace(/[\u200B-\u200D\uFEFF]/gu,'')
  .replace(/ໍາ/gu,'ຳ').replace(/\s+/gu,' ').trim();
const pair = (ko,en) => ({ko,en});
const places = new Map([
  ['ສະພານທອງ', '사판통', 'Saphanthong'],
  ['ດົງປ່າລານ', '동팔란', 'Dongpalan'],
  ['ໂພນປາເປົ້າ', '폰파빠오', 'Phonpapao'],
  ['ອັດຕະປື', '앗따쁘', 'Attapeu'],
  ['ສາມັກຄີໄຊ', '사막키싸이', 'Samakkhixay'],
  ['ຍອດລ້ຽງ', '욧리앙', 'Yot Liang'],
  ['ນາເລົ່າ', '나라오', 'Na Lao'],
  ['ໄກສອນ', '카이손', 'Kaysone'],
  ['ນ້ຳເຮ້ຍ', '남히아', 'Nam Hia'],
  ['ພຽງ', '피앙', 'Phieng'],
  ['ບ້ານອອມ', '반옴', 'Ban Om'],
  ['ແຟຣນຊິບມໍ', '프렌드십 몰', 'Friendship Mall'],
  ['ລົມສັກເໜືອ', '롬삭느아', 'Lomsak Neua'],
  ['ບາຈຽງ', '바찌앙', 'Bachiang'],
  ['ໜອງບົວວຽງ', '농부아비앙', 'Nong Bua Vieng'],
  ['ຫ້ວຍກອງ', '후아이꽁', 'Houay Kong'],
  ['ຊຽງຂວາງ', '씨엥쿠앙', 'Xieng Khouang'],
  ['ເຊໂນ', '세노', 'Seno'],
  ['ນະຄອນຫຼວງວຽງຈັນ', '비엔티안', 'Vientiane'],
  ['ນະຄອນຫຼວງ', '수도 비엔티안', 'Vientiane Capital'],
  ['ວຽງຈັນ', '비엔티안', 'Vientiane'],
  ['ປາກເຊ', '팍세', 'Pakse'],
  ['ປາກລາຍ', '팍라이', 'Pak Lay'],
  ['ຫຼວງນ້ຳທາ', '루앙남타', 'Luang Namtha'],
  ['ຫຼວງພະບາງ', '루앙프라방', 'Luang Prabang'],
  ['ສະຫວັນນະເຂດ', '사완나켓', 'Savannakhet'],
  ['ທ່າແຂກ', '타켁', 'Thakhek'],
  ['ວັງວຽງ', '방비엥', 'Vang Vieng'],
  ['ຈຳປາສັກ', '참파삭', 'Champasak']
].map(([name,ko,en])=>[clean(name),pair(ko,en)]));
const facilities = new Map([
  ['ສາງສາຂາ',pair('지점 창고','branch warehouse')],
  ['สางสาจา',pair('지점 창고','branch warehouse')],
  ['ສາຂາ',pair('지점','branch')],
  ['ສູນຄັດແຍກ',pair('분류센터','sorting center')],
  ['ສາງ',pair('창고','warehouse')]
]);
const phrases = new Map([
  ['ສຳເລັດການຮັບຝາກ ຂອບໃຈທີ່ໃຊ້ບໍລິການ',pair('물품 인수 처리가 완료되었습니다. 이용해 주셔서 감사합니다.','Parcel handover complete. Thank you for using our service.')],
  ['ຮັບພັດສະດຸແລ້ວ',pair('물품을 인수했습니다.','Parcel received.')],
  ['ຮັບພັດສະດຸ',pair('물품 접수','Parcel accepted')],
  ['ຮອດສາຂາແລ້ວ',pair('지점에 도착했습니다.','The parcel has arrived at the branch.')],
  ['ຮັບແລ້ວ',pair('접수 완료','Received')],
  ['ພັດສະດຸຖືກຕີກັບສາຂາຕົ້ນທາງແລ້ວ',pair('발송 지점으로 반송되었습니다.','The parcel has been returned to the sending branch.')],
  ['ສາງຫລືສູນທີ່ຍິງຮັບບໍ່ຖືກກັບປາຍທາງຂອງບິນ',pair('입고 스캔한 창고 또는 센터가 송장에 적힌 목적지와 다릅니다.','The receiving warehouse or center does not match the destination on the waybill.')],
  ['ຍິງເຄື່ອງເຂົ້າອັດຕະໂນມັດກ່ອນຍິງອອກ',pair('출고 스캔 전에 자동으로 입고 처리되었습니다.','The parcel was checked in automatically before the outbound scan.')],
  ['ຈັດສົ່ງສຳເລັດ',pair('배송이 완료되었습니다.','Delivery complete.')],
  ['ກຳລັງຈັດສົ່ງ',pair('배송 중입니다.','In transit.')],
  ['ພັດສະດຸຮອດປາຍທາງແລ້ວ',pair('목적지에 도착했습니다.','The parcel has arrived at its destination.')]
]);

function translator(lang,lookup){
  const ko=lang==='ko';
  function name(raw){
    const value=clean(raw);
    if(!lao.test(value))return value;
    const [,base,n]=value.match(/^(.*?)(\d*)$/u);
    return (places.get(base.trim())?.[lang]||lookup(base.trim(),lang)||base.trim())+(n?' '+n:'');
  }
  function place(raw){
    let value=clean(raw),suffix='';
    // A HAL scan may include a coded distribution center in either field.
    // Only localize recognized place names here. Never translate the code.
    const center=value.match(/^(DC-\d+)([ -]+)(.+)$/iu);
    if(center)return center[1]+center[2]+(places.get(center[3])?.[lang]||center[3]);
    for(const [prefix,label] of facilities){
      if(!value.startsWith(prefix))continue;
      suffix=label[lang];
      value=value.slice(prefix.length).trim();
      break;
    }
    const parts=value.match(/^([^()]+?)\s*\(([^()]+)\)$/u);
    if(parts){
      const district=/^(ມ\.|ເມືອງ)\s*/u;
      const sub=name(parts[2].replace(district,''))+(district.test(parts[2])?(ko?'군':' District'):'');
      value=name(parts[1])+' ('+sub+')';
    }else value=name(value);
    return [value,suffix].filter(Boolean).join(' ');
  }
  function segment(value,primary){
    if(phrases.has(value))return phrases.get(value)[lang];
    let m=value.match(/^ພັດສະດຸ(ຕີກັບຮອດສາຂາ.+?|ຮອດປາຍທາງ)ແລ້ວ ທ່ານສາມາດເຂົ້າຮັບພັດສະດຸໄດ້ທີ່(.+?) ກ່ອນວັນທີ (\d{1,2}\/\d{1,2}\/\d{4}) ຫາກເກີນກຳນົດ(ພັດສະດຸຈະຖືກຕີກັບສາຂາຕົ້ນທາງ|ຖືວ່າລູກຄ້າສະລະສິດໃນການຮັບເຄື່ອງ)$/u);
    if(m){
      const returned=m[1].startsWith('ຕີກັບ'), branch=place(m[2]), deadline=m[3], forfeit=m[4].startsWith('ຖືວ່າ');
      if(ko)return (returned?'반송 물품이 '+place(m[1].slice('ຕີກັບຮອດ'.length))+'에 도착했습니다. ':'물품이 목적지에 도착했습니다. ')+deadline+' 이전에 '+branch+'에서 수령해 주세요. 기한이 지나면 '+(forfeit?'수령 권리를 포기한 것으로 간주됩니다.':'발송 지점으로 반송됩니다.');
      return (returned?'The returned parcel has arrived at '+place(m[1].slice('ຕີກັບຮອດ'.length))+'. ':'The parcel has arrived at its destination. ')+'Collect it at '+branch+' before '+deadline+'. After that, '+(forfeit?'you will forfeit your right to collect it.':'it will be returned to the sending branch.');
    }
    for(const [prefix,before,after] of [
      ['ກຳລັງຈັດສົ່ງໄປ',ko?'':'In transit to ',ko?' 방면으로 이동 중입니다.':'.'],
      ['ພັດສະດຸຮອດ',ko?'':'The parcel has arrived at ',ko?'에 도착했습니다.':'.'],
      ['ມີເຄື່ອງຝາກເຖິງທ່ານ-',ko?'':'A parcel has been sent to you from ',ko?'에서 고객님께 보낼 물품을 접수했습니다.':'.'],
      ['ພັດສະດຸຖືກຈັດສົ່ງທີ່',ko?'':'The parcel was processed at ',ko?'에서 발송 처리되었습니다.':'.']
    ]){
      if(!value.startsWith(prefix))continue;
      const rest=value.slice(prefix.length).trim();
      if(rest&&[...facilities.keys()].some(key=>rest.startsWith(key)))return before+place(rest)+after;
    }
    if(/^DC-\d+[ -]/iu.test(value)||places.has(value)||
       [...facilities.keys()].some(prefix=>value.startsWith(prefix)))return place(value);
    if(value.startsWith('ເບີໂທ'))return (ko?'전화 ':'Tel. ')+value.slice('ເບີໂທ'.length).trim();
    if(value.startsWith('ເຄື່ອງ:'))return (ko?'장비 ':'Machine ')+value.slice('ເຄື່ອງ:'.length).trim();
    if(value.startsWith('ຊ່ອງ:'))return (ko?'분류구 ':'Chute ')+value.slice('ຊ່ອງ:'.length).trim();
    // Localize the title only. Never send personal names or attached IDs
    // to the translation endpoint, even if a name is the first segment.
    const person=value.match(/^((?:[A-Z0-9]+(?:-[A-Z0-9]+)*[ -]+)?)(ທ້າວ |ນາງ |ທ\.|ນ\.)\s*(.+)$/iu);
    if(person){
      const [,code,title,fullName]=person;
      return code+(ko?fullName+'님':(title.startsWith('ທ')?'Mr. ':'Ms. ')+fullName);
    }
    if(!primary||!lao.test(value))return value;
    return lookup(value,lang)||value;
  }
  return {place,message:raw=>clean(raw).split(/ +[-–—] */u).map((v,i)=>segment(v,i===0)).join(' · ')};
}

// Only new, short Lao phrases/locations go to LK's existing translation endpoint.
// Never send the parcel, rider suffix, contacts, numbers, staff notes or storage URLs.
async function translateMissing(missing,token,fetcher){
  if(!missing.size||!token)return;
  // The translation API accepts eight unique strings per request.
  // Share one deadline so older scans cannot delay the lookup.
  const pending=[...missing.keys()];
  const signal=AbortSignal.timeout(3500);
  await Promise.all(['ko','en'].map(async lang=>{
    for(let start=0;start<pending.length&&!signal.aborted;start+=8){
      const texts=pending.slice(start,start+8);
      if(!await translateBatch(lang,texts))break;
    }
  }));
  async function translateBatch(lang,texts){
    try{
      const response=await fetcher('https://lkgrouptrading.com/api/translate',{
        method:'POST',redirect:'error',signal,
        headers:{Authorization:'Bearer '+token,'Content-Type':'application/json'},
        body:JSON.stringify({source_lang:'lo',target_lang:lang,texts})
      });
      if(!response.ok)return;
      const {translations}=await response.json();
      if(!Array.isArray(translations)||translations.length!==texts.length)return;
      translations.forEach((t,i)=>{
        if(typeof t==='string'&&t.length<=400&&
          (lang==='ko'?/[가-힣]/u:/[a-z]/iu).test(t)&&!/[<>\d]/u.test(t))missing.get(texts[i])[lang]=t.trim();
      });
      return true;
    }catch{return false;}
  }
}

export async function localizeTracking(parcels,token,fetcher=globalThis.fetch){
  const missing=new Map(),tasks=[];
  let unresolved=false;
  function lookup(text,lang){
    if(/^[\u0E81-\u0EDF ]{2,120}$/u.test(text)&&
       !/^[ທນ]\.|^(?:ທ້າວ|ນາງ)|[໐-໙]/u.test(text)&&!missing.has(text))missing.set(text,{});
    if(missing.has(text))unresolved=true;
    return missing.get(text)?.[lang];
  }
  const ko=translator('ko',lookup),en=translator('en',lookup);
  function field(obj,key,raw,render){
    const source=clean(raw);
    if(!lao.test(source))return;
    const apply=()=>{
      const result={};
      for(const [lang,t] of [['ko',ko],['en',en]]){
        const value=render(t);
        if(value&&value!==source&&(lang==='ko'?/[가-힣]/u:/[a-z]/iu).test(value))result[lang]=value;
      }
      if(Object.keys(result).length)obj[key]=result;
    };
    unresolved=false;
    apply();
    if(unresolved)tasks.push(apply);
  }
  for(const parcel of parcels){
    if(parcel.recipient_masked!==false||parcel.is_reference_photo)continue;
    const {origin,destination}=parcel;
    field(parcel,'route_i18n',[origin||'—',destination||'—'].join(' → '),
      t=>[t.place(origin)||'—',t.place(destination)||'—'].join(' → '));
    if(!Array.isArray(parcel.events))continue;
    parcel.events=parcel.events.map(event=>{
      if(event?.source!=='carrier')return event;
      const row={...event};
      field(row,'location_i18n',event.location,t=>t.place(event.location));
      field(row,'description_i18n',event.description,t=>t.message(event.description));
      return row;
    });
  }
  if(missing.size){
    await translateMissing(missing,token,fetcher);
    for(const apply of tasks)apply();
  }
  return parcels;
}
