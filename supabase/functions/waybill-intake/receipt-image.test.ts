import { decodeReceiptImage } from './receipt-image.ts';
import png from 'npm:pngjs@7.0.0';
import jpeg from 'npm:jpeg-js@0.4.4';
import { encode as encodeWebp } from 'npm:@stacksjs/ts-webp@0.1.7';

// Independently generated Code 128 symbol widths for synthetic identifiers.
const fixtures = [
  ['JTLA123456789012','2112141121332133111321311113231232212232112211322212312132122231123121313112223211221231221232212232113113212331112'],
  ['VT1234567890123','2112143111232133111232212232112211322212312132122231123121313112223211221231221232212232112211322212312331112'],
  ['VT123-45678-90123','2112143111232133111232212232112211321221322212312132122231123121313112221221323211221231221232212232112211322113132331112'],
  ['9000012345678','2112322141212122222221223121311131231411221141313112223123112331112'],
  ['VTE11122233344','2112143111232133111321131232211131412312122231123121311113231321311232212331112'],
  ['EE123456785LA','2112141321131321131131411122321311233311212411121141312132121321311113231312222331112'],
];
Deno.test('read checksum-valid digital and thermal symbols with an obscured strip',()=>{
  for (const [number, widths] of fixtures) {
    const width=number.length > 14 ? 540 : 465,height=760,image=new png.PNG({width,height});
    image.data.fill(255);
    let left=25;
    for (const [i,w] of [...widths].entries()) {
      const right=left+Number(w)*2;
      if(i%2===0)for(let y=38;y<68;y++)for(let x=left;x<right;x++){
        const j=(width*y+x)*4, ink=number.startsWith('VTE')?95:0;
        image.data[j]=image.data[j+1]=image.data[j+2]=ink;
      }
      left=right;
    }
    for(let y=48;y<55;y++)for(let x=30;x<width-30;x++){
      const j=(width*y+x)*4;image.data[j]=230;image.data[j+1]=image.data[j+2]=30;
    }
    for (const bytes of [png.PNG.sync.write(image),jpeg.encode(image,80).data,encodeWebp(image)]) {
      const found=decodeReceiptImage(bytes);
      if(found.length!==1 || found[0]!==number)throw Error('Barcode decoding failed');
    }
  }
});
Deno.test('unsupported data leaves the normal photo recognition path available',()=>{
  if(decodeReceiptImage(new Uint8Array(16)).length)throw Error('Unexpected barcode');
});
