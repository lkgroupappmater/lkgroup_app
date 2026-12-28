import {exportMetadata} from './workbook-finalizer-handler.mjs';
import {unzipWorkbook,zipWorkbook} from './workbook-zip.mjs';

// Fixed-purpose internal transformation. It never writes a Storage object or a database row.
export function createSeaFormulaHandler({serviceKey,Unzip,Zip,ZipPassThrough,prepareSeaFormulas,
    unpack=unzipWorkbook,pack=zipWorkbook,reportError=console.error}) {
  return async req=>{
    if(req.method!=='POST')return new Response(null,{status:405});
    if(!serviceKey||req.headers.get('authorization')!=='Bearer '+serviceKey)return new Response(null,{status:403});
    const metadata=exportMetadata(req.url);
    if(metadata?.route!=='kr_la_sea'||metadata?.voyage!=='V00'||!metadata.name.endsWith('.xlsm')){
      return new Response(null,{status:400});
    }
    try {
      const files=await unpack(new Uint8Array(await req.arrayBuffer()),{Unzip});
      prepareSeaFormulas(files,metadata);
      const output=await pack(files,{Zip,ZipPassThrough},{consume:true});
      return new Response(output,{headers:{'Content-Type':'application/octet-stream','Cache-Control':'no-store'}});
    } catch(error) {
      reportError('Internal Sea BASE formula preparation failed:',error);
      return new Response(null,{status:500});
    }
  };
}
