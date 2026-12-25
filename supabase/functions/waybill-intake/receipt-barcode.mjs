import { isLaoPostTracking } from './lao-post.mjs';

// Keep the same complete formats accepted by web and app manual entry.
// A bare numeric ID is not evidence for either of these two carriers.
export function jtOrMixayCarrier(value) {
  if (/^JTLA\d{12}$/.test(value)) return 'JT';
  if (/^VT(?:\d{13}|\d{3}-\d{5}-\d{5})$/.test(value)) return 'MIXAY';
  return '';
}

// Code 128 includes its own checksum. Combine scanlines before decoding to tolerate
// marker ink on screenshots and pale or broken bars on thermal paper.
export function readReceiptNumbers(image, {BitArray, Code128Reader}) {
  const {width, height, data} = image;
  if (width < 30 || height < 20 || Math.max(width, height) > 8000 || width * height > 5_000_000 || data.length !== width * height * 4) return [];
  const reader = new Code128Reader();
  const found = new Set();
  const hints = new Map();
  function decode(profile, thresholds) {
    let low = 255, high = 0;
    for (const value of profile) { low = Math.min(low, value); high = Math.max(high, value); }
    if (high - low < 36) return;
    const scale = profile.length <= 1400 ? 3 : 1;
    for (const ratio of thresholds) {
      const threshold = low + (high - low) * ratio;
      const bits = new BitArray(profile.length * scale);
      for (let x = 0; x < profile.length; x++) {
        const a = profile[x], b = profile[x + 1] ?? a;
        for (let sub = 0; sub < scale; sub++) {
          if (a + (b - a) * sub / scale < threshold) bits.set(x * scale + sub);
        }
      }
      for (let direction = 0; direction < 2; direction++) {
        try {
          const number = reader.decodeRow(0, bits, hints).getText();
          if (/^(?:\d{13}|VTE\d{11})$/.test(number) || isLaoPostTracking(number) || jtOrMixayCarrier(number)) { found.add(number); return; }
        } catch { /* This threshold may not separate every bar. */ }
        if (!direction) bits.reverse();
      }
    }
  }
  // For each overlapping band, aggregate the whole width. A red mark can obscure
  // some rows of a black bar while leaving other rows in the band legible.
  function band(center, fraction, tilt, vertical = false) {
    const length = vertical ? height : width, across = vertical ? width : height;
    const n = Math.min(90, Math.max(6, Math.round(across * fraction)));
    const span = across * fraction, first = center * across - span / 2;
    const mean = new Float32Array(length), ink = new Float32Array(length);
    for (let j = 0; j < n; j++) {
      const y = Math.max(0, Math.min(across - 1, Math.round(first + j * span / (n - 1))));
      const shift = Math.round((y - center * across) * tilt);
      for (let x = 0; x < length; x++) {
        const col = x - shift;
        if (col < 0 || col >= length) { mean[x] += 255; continue; }
        const i = (vertical ? col * width + y : y * width + col) * 4;
        const r = data[i], g = data[i + 1], b = data[i + 2];
        const alpha = data[i + 3] / 255;
        mean[x] += ((r + 2 * g + b) / 4) * alpha + 255 * (1 - alpha);
        if (alpha > .65 && Math.max(r, g, b) < 145 && Math.max(r, g, b) - Math.min(r, g, b) < 55) ink[x]++;
      }
    }
    for (let x = 0; x < length; x++) {
      mean[x] /= n;
      ink[x] = ink[x] >= Math.max(2, n * .12) ? 0 : 255;
    }
    const before = found.size;
    decode(ink, [.5]);
    const levels = [.80, .785, .815, .77, .83, .75, .86, .70, .60, .50, .40];
    decode(mean, levels);
    if (before === found.size) decode(mean.subarray(Math.round(length * .11), Math.round(length * .9)), levels);
  }
  // Start with the electronic receipt header, followed by the common upper and
  // lower thermal labels. Wider sweeps handle shifted, sideways and inverted photos.
  for (const vertical of [false, true]) {
    for (const [center, span] of [[.07,.03],[.177,.049],[.64,.04],[.83,.049],[.36,.04],[.93,.03]]) {
      const before = found.size;
      for (const tilt of [0, .025, -.025]) {
        band(center, span, tilt, vertical);
        if (found.size > before) break;
      }
    }
    if (found.size) return [...found];
    for (let i = 1; i < 20; i++) {
      band(i / 20, .019, 0, vertical);
      if (found.size) return [...found];
    }
  }
  return [...found];
}
