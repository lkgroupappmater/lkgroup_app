import test from 'node:test';
import assert from 'node:assert/strict';
import {isLaoPostTracking, laoPostCaptionNumbers} from './lao-post.mjs';
import {normalizeDrafts, validateReviewed} from './validation.mjs';

const first = 'EE123456785LA';
const second = 'CP000000005LA';
const draft = (caption = '', number = '', brand = 'EMS Home Delivery') => ({
  carrier: '', carrier_text: brand, tracking_text: caption, tracking_number: number,
});
const scan = (rows, decoded = [], cached = false) => normalizeDrafts({waybills: rows}, decoded, cached);

test('Lao-issued S10 numbers validate the serial and check digit including the two special values', () => {
  for (const value of [first, second, 'EL000000080LA']) assert.equal(isLaoPostTracking(value), true);
  for (const value of ['EE123456784LA', 'EE123456785CN', 'EE12345678LA', 'EE12345678OLA', 'EMS', '01000']) {
    assert.equal(isLaoPostTracking(value), false);
  }
  assert.deepEqual(laoPostCaptionNumbers('01000 | ee 1234 5678 5 la | ' + first), [first]);
  for (const value of ['X' + first, first + '9', 'EE1234567855LA']) assert.deepEqual(laoPostCaptionNumbers(value), []);
});

test('printed caption, physical barcode and cached scans yield the same editable Lao Post draft', () => {
  for (const row of [
    scan([draft('ee 1234 5678 5 la')])[0],
    scan([draft(first, '', 'ໄປສະນີລາວ')])[0],
    scan([draft('EEI23456785LA', 'EEI23456785LA')], [first])[0],
    scan([], [first])[0],
    scan(scan([draft()], [first]), [], true)[0],
    scan([draft(first)], [], true)[0],
  ]) {
    assert.deepEqual([row.carrier, row.tracking_number], ['LAOPOST', first]);
    assert.throws(() => validateReviewed([{...row, file_ids:['photo']}], [{id:'photo', verified_at:'now'}]), /REVIEW_REQUIRED/);
    const reviewed = {...row, confirmed:true, file_ids:['photo']};
    assert.deepEqual(validateReviewed([reviewed], [{id:'photo', verified_at:'now'}]), [reviewed]);
  }
});

test('postal codes, costs, dates, guesses and other courier logos cannot identify a Lao Post parcel', () => {
  for (const value of ['01000', '10030', '08/12/2026', '2026-12-08', '182,500 LAK', '182500', '8.804 Kg', 'EE123456784LA']) {
    const [row] = scan([draft(value, value)]);
    assert.deepEqual([row.carrier, row.tracking_number], ['', '']);
  }
  assert.equal(scan([draft('', first)])[0].tracking_number, '');
  for (const brand of ['Anousith', 'HAL', 'J&T', 'Mixay', 'Lao Post / HAL']) {
    const [row] = scan([draft(first, first, brand)], [first]);
    assert.notEqual(row.carrier, 'LAOPOST');
    assert.equal(row.tracking_number, '');
  }
  const [legacy] = scan([draft('9876543210123', '9876543210123', 'Post-X')]);
  assert.deepEqual([legacy.carrier, legacy.tracking_number], ['LAOPOST', '9876543210123']);
});

test('different complete postal identifiers require review and group photos preserve recipient associations', () => {
  for (const [caption, bars] of [[first,[second]], [first + ' | ' + second,[first]], ['', [first,second]]]) {
    const [row] = scan([draft(caption)], bars);
    assert.equal(row.tracking_number, '');
    assert.equal(row.barcode_conflict, true);
    assert.equal(scan([row], [], true)[0].tracking_number, '');
  }
  const rows = scan([{...draft(second),receiver_name:'B'}, {...draft(first),receiver_name:'A'}, draft()], [first, second]);
  assert.deepEqual(rows.map(r => [r.receiver_name,r.tracking_number]), [['B',second],['A',first],['','']]);
  assert.equal(scan([draft(first), draft(first)], [first]).length, 1);
});
