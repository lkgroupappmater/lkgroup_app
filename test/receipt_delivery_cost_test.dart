import 'package:flutter_test/flutter_test.dart';
import 'package:lkgroup_app/core/receipt_delivery_cost.dart';
import 'package:lkgroup_app/services/receipt_extra_cost_service.dart';
import 'package:lkgroup_app/services/excel_import_service.dart';

void main() {
  test('use every box and add each prepaid fee at most once', () {
    final rows = <Map<String, dynamic>>[
      {'special_note_auto': '지방배송'}, {'special_note_auto': '지방배송(선결재)'},
      {'special_note_auto': '지방배송(선불) / 시내배송(선결제)'},
    ];
    final fees = ReceiptDeliveryCost.forRows([], rows, {});
    expect(fees.map((f) => f.deliveryType), ['province','city']);
    expect(fees.every((f) => f.pending), isTrue);
    expect(ReceiptDeliveryCost.forRows(fees, rows, {}).length, 2);
  });

  test('import typed or legacy fees, preserve explicit zero and ignore empty prices', () {
    final rows = [
      ['X 0021', '시내배송(선결재)', '시내배송', '', '미적용'],
      ['X 9001', '지방배송(선불)', '지방배송', '0', '적용'],
      ['X 0002', '', '도심 운임', '14.25', '미적용', ...List.filled(8, ''), 'city', '2026-12-01T00:00:00Z'],
      ['X 0002', '', '포장', '2', '미적용'],
    ];
    final fees = ExcelImportService.prepaidDeliveryCosts({'기타 비용 추가 입력': rows});
    expect(fees.map((f) => f['amount_usd']), [0,14.25]);
    expect(fees.first['receipt_number'], 'X 9001');
    expect(fees.first['discount_applies'], isTrue);
    expect(fees.last['delivery_type'], 'city');
  });

  test('prepaid notes recognize both spellings and ordinary delivery has no fee row', () {
    for (final marker in ['선결제', '선결재', '선불']) {
      expect(
        ReceiptDeliveryCost.prepaidType([
          {'special_note_auto': '지방 배송 ($marker)'},
        ]),
        'province',
      );
      expect(
        ReceiptDeliveryCost.prepaidType([
          {'special_note_auto': '시내배송($marker)'},
        ]),
        'city',
      );
    }
    expect(
      ReceiptDeliveryCost.prepaidType([
        {'special_note_auto': '지방배송'},
      ]),
      isNull,
    );
    expect(
      ReceiptDeliveryCost.prepaidType(
        [
          {'special_note_auto': '시내배송 (선결제)'},
        ],
        profileType: 'province',
        profilePrepaid: false,
      ),
      isNull,
    );
  });
  test('suggested delivery is blank priced, undiscounted, and absent for non-prepaid receipts', () {
    final pending = ReceiptDeliveryCost.forStatement([], 'province').single;
    expect(pending.name, '지방배송');
    expect(pending.pending, isTrue);
    expect(pending.discountApplies, isFalse);
    expect(pending.amountUsd, 0);
    expect(ReceiptDeliveryCost.forStatement([], null), isEmpty);
  });
  test('renamed, legacy and explicit zero costs are not duplicated', () {
    for (final cost in [
      const ExtraCostItem(
        id: 1,
        name: '업체 운임',
        amountUsd: 0,
        deliveryType: 'city',
      ),
      const ExtraCostItem(id: 2, name: '시내배송', amountUsd: 25),
    ]) {
      final costs = ReceiptDeliveryCost.forStatement([cost], 'city');
      expect(costs.length, 1);
      expect(costs.single.pending, isFalse);
    }
    final saved = ExtraCostItem.fromMap({
      'id': 1,
      'cost_name': '업체 운임',
      'amount_usd': 30,
      'delivery_type': 'city',
      'discount_applies': true,
    });
    expect(saved.deliveryType, 'city');
    expect(saved.discountApplies, isTrue);
  });
}
