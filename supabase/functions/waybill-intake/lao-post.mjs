// UPU S10: two service letters, eight serial digits, one check digit, issuing country.
const weights = [8, 6, 4, 2, 3, 5, 9, 7];

export function isLaoPostTracking(number) {
  if (typeof number !== 'string' || number.length !== 13 || !/^[A-Z]{2}\d{9}LA$/.test(number)) return false;
  const sum = weights.reduce((total, weight, i) => total + weight * Number(number[i + 2]), 0);
  const digit = 11 - sum % 11;
  return Number(number[10]) === (digit === 10 ? 0 : digit === 11 ? 5 : digit);
}

export function laoPostCaptionNumbers(text) {
  const tokens = text.toUpperCase().matchAll(/(?:^|[^A-Z0-9])([A-Z][ \t\u00a0]*[A-Z](?:[ \t\u00a0]*\d){9}[ \t\u00a0]*L[ \t\u00a0]*A)(?![A-Z0-9])/g);
  const numbers = Array.from(tokens, match => match[1].replace(/\s/g, ''));
  return [...new Set(numbers.filter(isLaoPostTracking))];
}
