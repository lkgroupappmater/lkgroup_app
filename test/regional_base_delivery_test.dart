import 'package:flutter_test/flutter_test.dart';
import '../lib/services/automation_workbook_rules.dart';

void main() {
  test('any route with a delivery worksheet can upload its BASE', () {
    final book = {
      '지방배송': [
        ['No', 'Name', '', '', 'Tel', '배송업체', '주소', '사용'],
        ['3', 'Example', '', '', '02011111111', 'Test carrier', 'Test address', '사용'],
      ],
    };
    final rows = AutomationWorkbookRules.deliveries(book, 'new_regional_route');
    expect(rows!.single['local_company'], 'Test carrier');
    expect(rows.single['delivery_type'], 'province');
    expect(AutomationWorkbookRules.deliveries({}, 'kr_la_air'), isNull);
  });
}
