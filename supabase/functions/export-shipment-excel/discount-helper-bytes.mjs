// Render existing ordinary Excel formulas one row at a time. A row template's
// fixed UTF-8 bytes depend only on which columns it contains and its digit count.
const encoder = new TextEncoder();
function compile(template, token, width) {
  const fragments = template.split(token).map(s => encoder.encode(s));
  const offsets = [];
  const size = fragments.reduce((total, f) => total + f.length, (fragments.length-1)*width);
  const row = new Uint8Array(size);
  let at = 0;
  for (let i=0;i<fragments.length;i++) {
    if (i>0) { offsets.push(at); at+=width; }
    row.set(fragments[i],at);
    at+=fragments[i].length;
  }
  return {row,offsets};
}

export function renderDiscountHelper(end, cargoLast, sourceTemplate, cargoTemplate, token, validate) {
  const head=encoder.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="A1:S'+end+'"/><sheetData>');
  const tail=encoder.encode('</sheetData></worksheet>');
  let size=head.length+tail.length;
  const runs=[];
  for(let r=1;r<=end;r++){
    const fromSource=r>=3&&r<=256, fromCargo=r>=6&&r<=cargoLast;
    const width=String(r).length;
    let run=runs.at(-1);
    if(!run||run.width!==width||run.fromSource!==fromSource||run.fromCargo!==fromCargo){
      const row='<row r="'+token+'">'+(fromSource?sourceTemplate:'')+(fromCargo?cargoTemplate:'')+'</row>';
      run={...compile(row,token,width),width,fromSource,fromCargo,first:r,last:r};
      runs.push(run);
    }
    run.last=r;size+=run.row.length;
  }
  const data=new Uint8Array(size);
  data.set(head);
  let at=head.length,checkFrom=0,formulaCount=0,arrayCount=0;
  let storage;
  function check(to){
    // Exact output bytes; chunks always end at a row boundary.
    const result=validate(data.subarray(checkFrom,to));
    formulaCount+=result.formula_count;
    arrayCount+=result.array_formula_count;
    storage=result.formula_storage;
    checkFrom=to;
  }
  for(const run of runs){
    for(let r=run.first;r<=run.last;r++){
      const digits=encoder.encode(String(r));
      data.set(run.row,at);
      for(const offset of run.offsets)data.set(digits,at+offset);
      at+=run.row.length;
      if(at-checkFrom>=128*1024&&r<end)check(at);
    }
  }
  data.set(tail,at);at+=tail.length;
  if(at!==data.length)throw Error('Incomplete discount worksheet bytes');
  check(at);
  const cargoRows=Math.max(0,cargoLast-5);
  if(formulaCount!==254*8+cargoRows*10||arrayCount!==cargoRows*4)throw Error('Invalid generated discount formula counts');
  return {data,validation:{formula_storage:storage,formula_count:formulaCount,array_formula_count:arrayCount}};
}
