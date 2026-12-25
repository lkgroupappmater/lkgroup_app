import { BitArray, Code128Reader } from 'npm:@zxing/library@0.21.3';
import jpeg from 'npm:jpeg-js@0.4.4';
import png from 'npm:pngjs@7.0.0';
import { encode as encodeWebp } from 'npm:@stacksjs/ts-webp@0.1.7';
import { readReceiptNumbers } from './receipt-barcode.mjs';
import { readThermalHal } from './hal-thermal.mjs';
import { decodeReceiptImage } from './receipt-image.ts';
import { normalizeDrafts } from './validation.mjs';

const decoder = { BitArray, Code128Reader };
// Synthetic labels, with independent symbol widths including the checksum.
const first = '2112143111232133111321131232211131412312122231123121311113231321311232212331112';
const second = '2112143111232133111321131232211131413121311131231411222121412221223123112331112';
function label(pattern: string, rows = 55) {
  const image = new png.PNG({ width: 680, height: 576 });
  image.data.fill(255);
  function print(widths: string, top: number) {
    let left = 0;
    for (const [i, w] of [...widths].entries()) {
      const end = left + Number(w) * 4;
      if (i % 2 === 0) {
        for (let y = top; y < top + rows; y++) {
          for (let x = left; x < end; x++) {
            // A thermal head streak splits a thick bar. Another bar is almost white.
            const ink = x === 105 || x === 106 ? 250 : (x >= 132 && x < 136 ? 198 : 28);
            const p = (image.width * y + 50 + x) * 4;
            image.data[p] = image.data[p + 1] = image.data[p + 2] = ink;
          }
        }
      }
      left = end;
    }
  }
  print(pattern, 63);
  return { image, print };
}

Deno.test('faded HAL thermal print recovers without OCR and retains the reviewed-draft flow', () => {
  const { image } = label(first);
  if (readReceiptNumbers(image, decoder).length) throw Error('Fixture must exercise the second pass');
  for (const bytes of [png.PNG.sync.write(image), jpeg.encode(image, 77).data, encodeWebp(image)]) {
    const codes = decodeReceiptImage(bytes);
    const draft = normalizeDrafts({ waybills: [] }, codes);
    if (
      draft.length !== 1 || draft[0].carrier !== 'HAL' ||
      draft[0].tracking_number !== 'VTE11122233344' ||
      draft[0].confirmed
    ) throw Error('Expected a single unconfirmed HAL result');
  }
});
Deno.test('thermal pass leaves conflicting, insufficient and invalid symbols to the existing OCR path', () => {
  const { image, print } = label(first);
  print(second, 302);
  const badCheck = first.slice(0, -13) + second.slice(-13);
  for (const invalid of [image, label(badCheck).image, label(first, 4).image]) {
    if (readThermalHal(invalid, decoder).length) throw Error('Ambiguous or invalid barcode');
  }
  if (readThermalHal(label(second).image, decoder)[0] !== 'VTE12345678901') {
    throw Error('Second label was unreadable');
  }
});
