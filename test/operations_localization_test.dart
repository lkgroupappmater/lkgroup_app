import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lkgroup_app/core/app_language.dart';
import 'package:lkgroup_app/core/operational_localizations.dart';
import 'package:lkgroup_app/core/route_catalog.dart';
import 'package:lkgroup_app/core/shipment_period_labels.dart';
import 'package:lkgroup_app/core/shared_ui_text_catalog.dart';
import 'package:lkgroup_app/widgets/management_field_search.dart';
import 'package:lkgroup_app/widgets/delivery_match_candidate.dart';
import 'package:lkgroup_app/services/shared_ui_text_service.dart';

void main() {
  test('status and period dropdown labels follow the selected language', () {
    for (final language in AppLanguage.values) {
      for (final status in ['pending', 'reviewing', 'approved', 'rejected', 'completed']) {
        expect(OperationalLocalizations.status(language, status), isNot(status));
      }
    }
    expect(OperationalLocalizations.status(AppLanguage.english, 'custom'), 'custom');
    expect(ShipmentPeriodLabels.voyage('전체', AppLanguage.english), 'All');
    expect(ShipmentPeriodLabels.voyage('09항차', AppLanguage.english), 'Voyage 09');
    expect(ShipmentPeriodLabels.year('2026년', AppLanguage.lao), 'ປີ 2026');
  });
  tearDown(() => SharedUiTextService.instance.applyRows([]));
  test('route names and stable keys display in all three languages', () {
    for (final route in RouteCatalog.definitions) {
      for (final language in [AppLanguage.english, AppLanguage.lao]) {
        final name = RouteCatalog.localizedLabel(route.displayName, language);
        expect(name, isNot(matches(RegExp(r'[가-힣]'))));
        expect(RouteCatalog.localizedLabel(route.routeKey, language), name);
      }
      expect(RouteCatalog.localizedLabel(route.routeKey, AppLanguage.korean), route.displayName);
    }
    expect(RouteCatalog.localizedLabel('한국->라오스 해상', AppLanguage.english), 'Korea → Laos Sea Freight');
    expect(RouteCatalog.localizedLabel('한국 ➜ 태국 항공', AppLanguage.lao), 'ເກົາຫຼີ → ໄທ ທາງອາກາດ');
    expect(RouteCatalog.localizedLabel('all', AppLanguage.english), 'All');
    expect(RouteCatalog.localizedLabel('custom-route', AppLanguage.english), 'custom-route');
  });
  test('fixed UI templates preserve customer content and literal placeholders', () {
    for (final language in [AppLanguage.english, AppLanguage.lao]) {
      const name = '김요셉 {p1} / 뷰티판다';
      final translated = OperationalLocalizations.text(language, '$name 수정');
      expect(translated, contains(name));
      expect(translated, isNot(contains('수정')));
      expect(OperationalLocalizations.text(language, '뷰티판다 고객 메모'), '뷰티판다 고객 메모');
      expect(OperationalLocalizations.text(language, '배송 매칭 확인 필요 12건'), isNot(contains('확인 필요')));
    }
  });
  test('new operational defaults have translated EN and Lao with intact parameters', () {
    final variables = RegExp(r'\{\w+\}');
    for (final entry in sharedTextDefaults.entries.where((e) => e.key.startsWith('operations.'))) {
      final ko = entry.value['ko']!;
      for (final code in ['en', 'lo']) {
        final translated = entry.value[code]!;
        expect(translated, isNotEmpty, reason: entry.key);
        expect(RegExp(r'[가-힣]').hasMatch(translated), isFalse, reason: entry.key);
        expect(variables.allMatches(translated).map((m) => m[0]).toSet(),
          variables.allMatches(ko).map((m) => m[0]).toSet(), reason: entry.key);
      }
    }
  });
  testWidgets('field search changes language without discarding the pending query', (tester) async {
    final filter = ManagementFieldFilter();
    Widget screen(AppLanguage language) => MaterialApp(home: Scaffold(body: ManagementFieldSearch(
      language: language, filter: filter, fields: const {'name':'고객명','phone':'연락처'}, onChanged: () {},
    )));
    await tester.pumpWidget(screen(AppLanguage.english));
    expect(find.text('All fields'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '김요셉 LK 0023');
    await tester.pumpWidget(screen(AppLanguage.lao));
    expect(find.text('ທຸກລາຍການ'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '김요셉 LK 0023');
    expect(filter.field, '');
    expect(filter.query, '');
  });

  testWidgets('same-address candidates retain separate numbers, IDs and terms', (tester) async {
    Widget candidate(int number, String code, bool prepaid, String name) =>
        DeliveryMatchCandidate(language: AppLanguage.korean, candidate: {
          'id': 50000 + number,
          'type': 'province', 'delivery_no': number, 'customer_codes': [code],
          'is_prepaid': prepaid, 'name': name, 'receiver': 'Receiver',
          'address': 'Same destination',
        });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 220, child: SingleChildScrollView(child: Column(children: [
        candidate(3, 'LK 0001', false, 'Customer A'),
        candidate(4, 'LK 0002', true, 'Company B / Customer A'),
      ]))),
    ))));
    for (final label in ['지방배송 3번', '지방배송 4번', '고객 ID LK 0001',
        '고객 ID LK 0002', '일반배송', '선결제', 'Customer A', 'Company B / Customer A']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('수령인 · Receiver'), findsNWidgets(2));
    expect(find.text('Same destination'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('candidate labels handle city numbers, ambiguous links and older responses', (tester) async {
    Widget screen(AppLanguage language, Map<String, dynamic> fields) =>
        MaterialApp(home: Scaffold(body: DeliveryMatchCandidate(
          language: language, candidate: {'type': 'city', 'id': 10006, ...fields},
        )));
    await tester.pumpWidget(screen(AppLanguage.korean, {}));
    expect(find.text('시내배송 번호 미확인'), findsOneWidget);
    expect(find.text('고객 ID 미확인'), findsOneWidget);
    expect(find.text('결제 구분 미확인'), findsOneWidget);
    expect(find.text('일반배송'), findsNothing);
    await tester.pumpWidget(screen(AppLanguage.korean, {'customer_codes': []}));
    expect(find.text('고객 ID 미연결'), findsOneWidget);
    await tester.pumpWidget(screen(AppLanguage.korean, {
      'delivery_no': 6, 'customer_codes': ['LK 0003', 'LK 0004'],
    }));
    expect(find.text('시내배송 6번'), findsOneWidget);
    expect(find.text('고객 ID 확인 필요 · LK 0003, LK 0004'), findsOneWidget);
    for (final language in [AppLanguage.english, AppLanguage.lao]) {
      await tester.pumpWidget(screen(language, {
        'delivery_no': 6, 'is_prepaid': true, 'customer_codes': ['LK 0003'],
        'name': '고객 A',
      }));
      expect(find.text('고객 A'), findsOneWidget);
      expect(find.textContaining('LK 0003'), findsOneWidget);
      expect(find.text(language == AppLanguage.english ? 'Prepaid' : 'ຈ່າຍລ່ວງໜ້າ'), findsOneWidget);
      expect(find.text('선결제'), findsNothing);
    }
  });
}
