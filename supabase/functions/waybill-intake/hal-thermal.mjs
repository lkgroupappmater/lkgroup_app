// Second pass only, for narrow, unevenly heated HAL paper labels. A faded
// stripe can split one bar into two. Sample the printed modules directly
// instead of requiring every run of black pixels to have its expected width.
// Start, VTE, first digit, switch to C, five pairs, check digit and stop.
const MODULES = 12 * 11 + 13;
const STOP = '1100011101011';

export function readThermalHal({ width, height, data }, { BitArray, Code128Reader }) {
  if (
    Math.max(width, height) > 8000 || width * height > 5_000_000 ||
    data.length !== width * height * 4 || Math.min(width, height) < 20
  ) return [];
  const reader = new Code128Reader(), hints = new Map();
  const votes = new Map(), levels = new Float32Array(MODULES);
  // Limit work on densely printed documents. An unfinished scan cannot vote.
  let budget = 400;
  function sample(row, left, unit, offset, low, high) {
    for (let i = 0; i < MODULES; i++) {
      const mid = left + (i + .5 + offset) * unit;
      const a = Math.round(mid - .30 * unit), b = Math.round(mid + .30 * unit);
      let darkest = 255;
      for (let x = a; x < b; x++) darkest = Math.min(darkest, row[x]);
      levels[i] = darkest;
    }
    for (const ratio of [.80, .85, .75, .90, .68, .6]) {
      const cut = low + (high - low) * ratio;
      let valid = true;
      for (let i = 0; i < STOP.length; i++) {
        if ((levels[MODULES - 13 + i] < cut) !== (STOP[i] === '1')) {
          valid = false;
          break;
        }
      }
      if (!valid) continue;
      const bits = new BitArray(MODULES + 20);
      for (let i = 0; i < MODULES; i++) if (levels[i] < cut) bits.set(i + 10);
      try {
        // Let the existing Code 128 decoder check the complete payload and
        // checksum. Never fill in a missing prefix, digit, or checksum.
        const code = reader.decodeRow(0, bits, hints).getText();
        if (/^VTE\d{11}$/.test(code)) return code;
      } catch { /* A faint bar may need a different contrast threshold. */ }
    }
  }
  function inspect(row, low, high, seen) {
    const cut = low + (high - low) * .62;
    const bars = [];
    for (let x = 0; x < row.length; x++) {
      if (row[x] >= cut) continue;
      const start = x;
      while (x < row.length && row[x] < cut) x++;
      bars.push([start, x]);
    }
    // There are 40 black runs on a perfect label. Allow a few split or
    // missing runs when locating the two edges, then verify the entire row.
    for (let i = 0; i + 35 < bars.length && budget > 0; i++) {
      const [left, end] = bars[i], before = left - (bars[i - 1]?.[1] ?? 0);
      if (before < 6) continue;
      for (let j = i + 35; j < Math.min(i + 46, bars.length) && budget > 0; j++) {
        const [last, right] = bars[j], unit = (right - left) / MODULES;
        if (
          unit < 1.95 || before < 3 * unit || (bars[j + 1]?.[0] ?? row.length) - right < 3 * unit ||
          end - left < unit || end - left > 3 * unit || right - last < unit || right - last > 3 * unit
        ) continue;
        budget--;
        for (const shift of [0, -.15, .15]) {
          const code = sample(row, left, unit, shift, low, high);
          if (code) {
            seen.add(code);
            break;
          }
        }
      }
    }
  }
  for (const sideways of [false, true]) {
    const length = sideways ? height : width, across = sideways ? width : height;
    if (length < MODULES * 1.95) continue;
    const step = Math.max(4, Math.floor(across / 96));
    const n = Math.min(step, 9), row = new Float32Array(length);
    for (let y = Math.floor(step / 2); y + n <= across && budget > 0; y += step) {
      let low = 255, high = 0;
      for (let x = 0; x < length; x++) {
        let sum = 0;
        for (let k = 0; k < n; k++) {
          const p = (sideways ? x * width + y + k : (y + k) * width + x) * 4;
          sum += 255 - (255 - (data[p] + 2 * data[p + 1] + data[p + 2]) / 4) * data[p + 3] / 255;
        }
        row[x] = sum / n;
        low = Math.min(low, row[x]);
        high = Math.max(high, row[x]);
      }
      if (high - low < 65) continue;
      const seen = new Set();
      inspect(row, low, high, seen);
      inspect(row.reverse(), low, high, seen);
      for (const code of seen) votes.set(code, (votes.get(code) ?? 0) + 1);
    }
  }
  // Two non-overlapping bands must agree. Ambiguous labels stay with OCR.
  if (budget === 0 || votes.size !== 1) return [];
  const [[code, count]] = votes;
  return count >= 2 ? [code] : [];
}
