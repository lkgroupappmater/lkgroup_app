// Keep decoded pixels within the Edge memory budget. Unsupported images still
// go through the existing high-detail OCR path.
import { BitArray, Code128Reader } from 'npm:@zxing/library@0.21.3';
import jpeg from 'npm:jpeg-js@0.4.4';
import png from 'npm:pngjs@7.0.0';
import { decode as decodeWebp, getWebpInfo, parseRiff } from 'npm:@stacksjs/ts-webp@0.1.7';
import { Buffer } from 'node:buffer';
import { readReceiptNumbers } from './receipt-barcode.mjs';
import { readThermalHal } from './hal-thermal.mjs';

export function decodeReceiptImage(bytes:Uint8Array) {
  try {
    let image;
    if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes.length >= 33) {
      const header = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      const width = header.getUint32(16), height = header.getUint32(20);
      if (!width || !height || width * height > 5_000_000) return [];
      image = png.PNG.sync.read(Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength));
    } else if (bytes[0] === 0xff && bytes[1] === 0xd8) {
      image = jpeg.decode(bytes, {useTArray:true, maxResolutionInMP:5, maxMemoryUsageInMB:80});
    } else if (bytes.length >= 20 && String.fromCharCode(...bytes.subarray(0,4)) === 'RIFF' &&
               String.fromCharCode(...bytes.subarray(8,12)) === 'WEBP') {
      const chunks = parseRiff(bytes);
      // Check the compressed frame itself, not just the optional VP8X canvas.
      const frames = chunks.filter(c => c.fourCC === 'VP8 ' || c.fourCC === 'VP8L');
      if (frames.length !== 1 || chunks.some(c => c.fourCC === 'ANIM' || c.fourCC === 'ANMF')) return [];
      const {width, height} = getWebpInfo(frames);
      if (!width || !height || width * height > 5_000_000 || Math.max(width,height) > 8000) return [];
      image = decodeWebp(bytes);
    } else return [];
    const numbers = readReceiptNumbers(image, {BitArray, Code128Reader});
    return numbers.length ? numbers : readThermalHal(image, {BitArray, Code128Reader});
  } catch { return []; }
}
