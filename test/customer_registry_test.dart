import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
import '../lib/core/app_language.dart';
import '../lib/screens/customer_registry_screen.dart';
import '../lib/screens/customer_registry_excel.dart';
import '../lib/screens/customer_registry_auto_merge.dart';
import '../lib/widgets/management_field_search.dart';
import '../lib/screens/customer_registry_bulk_editor.dart';
import '../lib/services/domestic_tracking_service.dart';

final rows = List.generate(4, (i) => <String, dynamic>{'id': 'customer$i', 'customer_no': i + 3, 'customer_code': '00${i + 3}', 'name': 'Customer $i', 'phone': i == 0 ? '' : '0201111000$i', 'source_count': 1, 'updated_at': '2026-09-26T00:00:00Z', 'duplicates': <dynamic>[]});
void largeView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 6000); tester.view.devicePixelRatio = 1;
  addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });
}
class _ExcelFiles implements RegistryExcelFiles {
  final bytes = Uint8List.fromList([80, 75, 3, 4]);
  String name = 'customers.xlsx';
  int size = 4, reads = 0;
  String? savedName;
  Uint8List? savedBytes;

  @override
  Future<RegistryWorkbook?> pick() async => (
    name: name, size: size, readBytes: () async { reads++; return bytes; },
  );

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    savedName = name;
    savedBytes = bytes;
    return true;
  }
}

void main() {
  const changes = [
    {'row': 3, 'code': 'LK 0005', 'action': 'edit', 'name': 'Sample', 'phone': '00001',
      'new_name': 'Sample Co', 'new_phone': '00001 / 00002', 'target': '',
      'target_name': '', 'target_phone': '', 'shipments': 1, 'members': 0},
    {'row': 4, 'code': 'LK 0004', 'action': 'merge', 'name': 'Example', 'phone': '00004',
      'new_name': 'Example', 'new_phone': '00003 / 00004', 'target': 'LK 0003',
      'target_name': 'Example', 'target_phone': '00003', 'shipments': 2, 'members': 1},
  ];
  final excel = find.byKey(const Key('registry-excel'));
  final upload = find.byKey(const Key('registry-upload'));
  final apply = find.byKey(const Key('registry-apply'));
  final confirm = find.byKey(const Key('registry-confirm'));
  final reason = find.byKey(const Key('registry-reason'));

  testWidgets('Excel remains disabled when the admin registry request is denied', (tester) async {
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(callApi: (_, __) async {
      throw const DomesticTrackingException('FORBIDDEN');
    })));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(excel).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Excel exports all IDs and applies only the approved preview before refreshing', (tester) async {
    largeView(tester);
    final files = _ExcelFiles();
    final calls = <Map<String, dynamic>>[];
    var loads = 0;
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(
      language: AppLanguage.english, excelFiles: files,
      callApi: (method, args) async {
        if (method == 'customers_list') {
          loads++;
          return {'customers': rows, 'total': rows.length};
        }
        expect(method, 'customer-registry-excel');
        calls.add(args);
        switch (args['action']) {
          case 'export':
            return {'file': base64Encode(files.bytes), 'filename': 'all.xlsx', 'count': 400, 'candidates': 20};
          case 'preview':
            return {'token': 'reviewed-file', 'changes': changes, 'errors': []};
          case 'apply':
            return {'updated_count': 1, 'merged_count': 1, 'moved_sources': 3};
          default:
            fail('Unexpected action');
        }
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-customer0')));
    await tester.pump();
    await tester.tap(excel);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('registry-download')));
    await tester.pumpAndSettle();
    expect(calls.single, {'action': 'export', 'lang': 'en'});
    expect(files.savedName, 'all.xlsx');
    expect(files.savedBytes, orderedEquals(files.bytes));
    expect(find.textContaining('Saved 400'), findsOneWidget);
    await tester.tap(upload);
    await tester.pumpAndSettle();
    final encoded = base64Encode(files.bytes);
    expect(calls.last, {'action': 'preview', 'lang': 'en', 'file': encoded});
    expect(find.textContaining('Row 3 · Edit · LK 0005'), findsOneWidget);
    expect(find.textContaining('Row 4 · Merge · LK 0004'), findsOneWidget);
    expect(find.textContaining('00001 / 00002'), findsOneWidget);
    expect(find.textContaining('LK 0003 · Example'), findsOneWidget);
    expect(find.textContaining('00003 / 00004'), findsOneWidget);
    expect(find.textContaining('Shipments 2 · Members 1'), findsOneWidget);
    expect(find.textContaining('account and shipment links'), findsOneWidget);
    await tester.tap(confirm);
    await tester.pump();
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.enterText(reason, '  Verified by admin  ');
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(confirm).value, isFalse);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.tap(confirm);
    await tester.pump();
    expect(calls, hasLength(2));
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(calls, hasLength(3));
    expect(calls.last, {'action': 'apply', 'lang': 'en', 'file': encoded, 'token': 'reviewed-file',
      'confirmed': true, 'reason': 'Verified by admin'});
    expect(files.reads, 1);
    expect(loads, 2);
    expect(find.textContaining('Updated 1 · Merged 1 · Moved 3 links'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('select-customer0'))).value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Excel rejects invalid files and blocks every write on any row error', (tester) async {
    largeView(tester);
    final files = _ExcelFiles()..size = 5 * 1024 * 1024 + 1;
    final calls = <String>[];
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryExcel(
      language: AppLanguage.lao, files: files, request: (body) async {
        expect(body['lang'], 'lo');
        calls.add(body['action'] as String);
        return {'changes': changes, 'errors': [
          {'row': 9, 'code': 'LK 0009', 'message': 'Invalid target'},
        ], 'token': 'blocked'};
      },
    )));
    await tester.tap(upload);
    await tester.pumpAndSettle();
    expect(find.textContaining('5 MB'), findsOneWidget);
    files.size = 4;
    files.name = 'invalid.xlsm';
    await tester.tap(upload);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(files.reads, 0);
    files.name = 'valid.xlsx';
    await tester.tap(upload);
    await tester.pumpAndSettle();
    expect(find.textContaining('9 · LK 0009 · Invalid target'), findsOneWidget);
    expect(apply, findsNothing);
    expect(calls, ['preview']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a denied or stale Excel response never reports success or reuses approval', (tester) async {
    largeView(tester);
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryExcel(
      language: AppLanguage.korean, files: _ExcelFiles(), request: (body) async {
        if (body['action'] == 'preview') return {'changes': changes, 'errors': [], 'token': 'review'};
        attempts++;
        if (attempts == 1) {
          throw FunctionException(status: 409, details: jsonEncode({'error': '자료가 변경됐습니다.'}));
        }
        return {'success': false, 'updated_count': 1, 'merged_count': 1, 'moved_sources': 3};
      },
    )));
    for (final message in ['자료가 변경됐습니다.', '처리 결과를 확인할 수 없습니다.']) {
      await tester.tap(upload);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(confirm).value, isFalse);
      await tester.enterText(reason, '변경 사유');
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
      expect(apply, findsNothing);
      expect(find.textContaining('00003 / 00004'), findsNothing);
    }
    expect(attempts, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search remains visible while customer rows scroll, and name/phone taps run searches', (tester) async {
    tester.view.physicalSize = const Size(400, 750); tester.view.devicePixelRatio = 1;
    addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });
    final queries = <Map<String, dynamic>>[];
    final many = List.generate(30, (i) => {...rows[1], 'id': 'row$i', 'name': 'Name $i', 'phone': '0201111${i.toString().padLeft(4, '0')}'});
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(callApi: (action, body) async { queries.add(body); return {'customers': many, 'total': 30, 'summary': {'customers': 30}, 'has_more': false}; })));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.byKey(const ValueKey('registry-search')));
    await tester.drag(find.byKey(const ValueKey('registry-list')), const Offset(0, -700)); await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(const ValueKey('registry-search'))), before);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('quick-name-row10')), 250, scrollable: find.descendant(of: find.byKey(const ValueKey('registry-list')), matching: find.byType(Scrollable)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('quick-name-row10')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-name-row10')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-name-row10'))); await tester.pumpAndSettle();
    expect(queries.last['query'], 'Name 10'); expect(queries.last['conflicts_only'], false);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('quick-phone-row1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('quick-phone-row1')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('quick-phone-row1'))); await tester.pumpAndSettle();
    expect(queries.last['query'], '0001'); expect(tester.takeException(), isNull);
  });
  testWidgets('selected editor opens below controls without resetting the customer list', (tester) async {
    tester.view.physicalSize = const Size(1000, 1000); tester.view.devicePixelRatio = 1;
    addTearDown(() { tester.view.resetPhysicalSize(); tester.view.resetDevicePixelRatio(); });
    final many = List.generate(30, (i) => {...rows[1], 'id': 'row$i', 'name': 'Name $i'});
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(callApi: (a,b) async => {'customers': many, 'total': 30, 'summary': {'customers': 30}, 'has_more': false})));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-row0'))); await tester.pump();
    await tester.drag(find.byKey(const ValueKey('registry-list')), const Offset(0, -500)); await tester.pumpAndSettle();
    final controller = tester.widget<ListView>(find.byKey(const ValueKey('registry-list'))).controller!;
    final offset = controller.offset;
    await tester.tap(find.text('선택 항목 일괄 수정')); await tester.pumpAndSettle();
    expect(controller.offset, offset);
    expect(find.byKey(const ValueKey('registry-workspace')), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('registry-workspace'))).dy, greaterThan(tester.getBottomLeft(find.text('선택 항목 일괄 수정').first).dy));
    await tester.tap(find.byKey(const ValueKey('bulk-close'))); await tester.pumpAndSettle();
    expect(controller.offset, offset); expect(find.byKey(const ValueKey('registry-workspace')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('selected contacts save together with no required reason', (tester) async {
    largeView(tester); final writes = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(callApi: (action, body) async {
      if (action == 'customers_list') return {'customers': rows, 'total': rows.length, 'summary': {'customers': rows.length}, 'has_more': false};
      expect(action, 'customers_bulk'); writes.add(body); return {'updated_count': 2};
    })));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-customer0'))); await tester.pump();
    await tester.tap(find.byKey(const ValueKey('select-customer1'))); await tester.pump();
    await tester.tap(find.text('선택 항목 일괄 수정')); await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('phone-customer0')), '02099990000');
    await tester.enterText(find.byKey(const ValueKey('phone-customer1')), '02099990001 / 02099990002');
    await tester.tap(find.byKey(const ValueKey('bulk-save'))); await tester.pumpAndSettle();
    expect(writes, hasLength(1)); expect(writes.single['reason'], ''); expect(writes.single['confirmed'], true);
    final saved = writes.single['rows'] as List;
    expect(saved, hasLength(2)); expect(saved[0]['phone'], '02099990000'); expect(saved[1]['phone'], '02099990001 / 02099990002');
    expect(find.text('선택 항목 저장 완료'), findsOneWidget); expect(tester.takeException(), isNull);
  });
  testWidgets('common merge needs review and failure retains edited phone', (tester) async {
    largeView(tester); final writes = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(home: CustomerRegistryBulkEditor(rows: rows.take(2).toList(), language: AppLanguage.korean, merge: true, callApi: (action, body) async {
      writes.add(body); throw const DomesticTrackingException('RECORD_CHANGED');
    })));
    await tester.tap(find.byKey(const ValueKey('common-target'))); await tester.pumpAndSettle();
    await tester.tap(find.text('004 · Customer 1 · 02011110001').last); await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('bulk-save'))).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('bulk-reviewed'))); await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('phone-customer1')), '02077770000'); await tester.pump();
    expect(tester.widget<CheckboxListTile>(find.byKey(const ValueKey('bulk-reviewed'))).value, false);
    await tester.tap(find.byKey(const ValueKey('bulk-reviewed'))); await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bulk-save'))); await tester.pumpAndSettle();
    expect(writes, hasLength(1)); expect((writes.single['rows'] as List).map((r) => r['target_id']), ['customer1', 'customer1']);
    expect(find.text('02077770000'), findsOneWidget); expect(find.textContaining('다른 곳에서 자료가 변경'), findsOneWidget); expect(tester.takeException(), isNull);
  });

testWidgets('reviewed auto merge excludes unchecked IDs and requires delivery confirmation', (tester) async {
  final calls = <Map<String, dynamic>>[];
  final members = [for (var i = 0; i < 3; i++) <String, dynamic>{'id': 'a$i', 'customer_code': '00${i + 3}', 'name': 'Name $i', 'phone': '02012345678', 'updated_at': 'stamp', 'delivery_contexts': <String>[]}];
  Future<Map<String, dynamic>> api(String action, Map<String, dynamic> body) async {
    calls.add({'action': action, ...body});
    if (action == 'customers_auto_candidates') return {'groups': [{'members': members, 'default_selected': true}]};
    if (action == 'customers_auto_preview') return {'merged_count': 1, 'excluded_count': 0, 'groups': [{'members': members.skip(1).toList(), 'customer_code': '004', 'name': 'Name 1 / Name 2', 'phone': '02012345678'}]};
    return {'merged_count': 1};
  }
  await tester.pumpWidget(MaterialApp(home: CustomerRegistryAutoMerge(language: AppLanguage.korean, callApi: api)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('auto-select-a0')));await tester.pump();
  await tester.tap(find.byKey(const ValueKey('auto-submit')));await tester.pumpAndSettle();
  final preview = calls.last['selection'] as List;
  expect(preview.map((e) => e['id']), ['a1','a2']);
  expect(tester.widget<FilledButton>(find.byKey(const ValueKey('auto-submit'))).onPressed, isNull);
  await tester.ensureVisible(find.byKey(const ValueKey('auto-reviewed')));
  await tester.tap(find.byKey(const ValueKey('auto-reviewed')));await tester.pump();
  await tester.tap(find.byKey(const ValueKey('auto-submit')));await tester.pumpAndSettle();
  expect(calls.last['action'], 'customers_auto_commit');
  expect((calls.last['selection'] as List).map((e) => e['id']), ['a1','a2']);
});


  test('management filters isolate fields and match nested contacts and normalized IDs', () {
    final filter = ManagementFieldFilter();
    final row = <String, dynamic>{'customer_code': '003', 'name': 'Alpha', 'company': 'Beta', 'shipment': {'consignee_phone': '020-1234-5678'}};
    filter.field = 'name'; filter.query = 'Beta'; expect(filter.matches(row), false);
    filter.field = 'company'; expect(filter.matches(row), true);
    filter.field = 'customer_code'; filter.query = 'ID 3'; expect(filter.matches(row), true);
    filter.field = 'consignee_phone'; filter.query = '5678'; expect(filter.matches(row), true);
  });

  for (final stale in [false, true]) {
    testWidgets('unlinked single customer, voyage review and refresh (stale $stale)', (tester) async {
      largeView(tester);
      const candidate = {
        'route': 'Sea', 'year': 2026, 'voyage': '11',
        'name': 'Applicant', 'phone': '000', 'boxes': ['T001', 'T003'],
        'ids': [21, 24], 'count': 2, 'from_codes': <String>[],
        'before_numbers': ['ID 확인 필요'], 'after_number': 'SEA 0003',
        'exact': false, 'token': 'selected',
      };
      final writes = <Map<String, dynamic>>[];
      final searches = <String>[];
      var loads = 0;
      await tester.pumpWidget(MaterialApp(home: CustomerRegistryScreen(callApi: (method, args) async {
        if (method == 'customers_list') {
          loads++;
          return {'customers': [{...rows.first, 'source_count': 0}], 'total': 1, 'summary': {}};
        }
        if (method == 'admin_customer_shipment_matches') {
          expect(args['p_target'], 'customer0');
          searches.add(args['p_query'] as String);
          return {
            'target': {'id': 'customer0', 'code': 'LK 0003', 'name': 'Customer 0', 'phone': '000'},
            'items': [
              {...candidate, 'token': null, 'reason': 'locked', 'voyage': '10'},
              if (searches.length > 1) candidate,
            ],
            'more': false,
          };
        }
        expect(method, 'admin_link_customer_shipments');
        writes.add(args);
        if (stale) throw StateError('MATCH_STALE');
        return {'count': 2};
      })));
      await tester.pumpAndSettle();
      await tester.tap(find.text('항차 화물 연결'));
      await tester.pumpAndSettle();
      expect(find.text('화물 또는 번호가 잠겨 있습니다.'), findsOneWidget);
      expect(find.text('연결 검토'), findsNothing);
      await tester.enterText(find.byType(TextField), ' T001 ');
      await tester.tap(find.text('조회'));
      await tester.pumpAndSettle();
      expect(searches, ['', 'T001']);
      await tester.tap(find.text('연결 검토'));
      await tester.pumpAndSettle();
      expect(find.text('화물 연결 확인'), findsOneWidget);
      expect(find.textContaining('T001, T003'), findsWidgets);
      expect(find.textContaining('LK 0003 · SEA 0003'), findsWidgets);
      expect(find.textContaining('같은 고객인지'), findsWidgets);
      expect(writes, isEmpty);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      await tester.tap(find.text('연결 검토'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이 항차에 연결'));
      await tester.pumpAndSettle();
      expect(writes.single, {'p_target': 'customer0', 'p_ids': [21, 24], 'p_token': 'selected'});
      if (stale) {
        expect(find.text('자료가 변경됐습니다. 다시 조회하세요.'), findsOneWidget);
        expect(find.text('연결 검토'), findsNothing);
        expect(loads, 1);
      } else {
        expect(find.byKey(const ValueKey('registry-search')), findsOneWidget);
        expect(loads, 2);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
