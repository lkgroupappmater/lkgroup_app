import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lkgroup_app/core/app_language.dart';
import 'package:lkgroup_app/core/operational_localizations.dart';
import 'package:lkgroup_app/core/route_catalog.dart';
import 'package:lkgroup_app/core/shipment_period_labels.dart';
import 'package:lkgroup_app/core/shared_ui_text_catalog.dart';
import 'package:lkgroup_app/widgets/cargo_flow_app_bar.dart';
import 'package:lkgroup_app/widgets/management_field_search.dart';
import 'package:lkgroup_app/widgets/delivery_match_candidate.dart';
import 'package:lkgroup_app/screens/delivery_review_history_screen.dart';
import 'package:lkgroup_app/services/shared_ui_text_service.dart';

void main() {
  testWidgets('language menu and header show the public display codes', (tester) async {
    var language = AppLanguage.korean;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          appBar: CargoFlowAppBar(
            title: 'LK Group',
            selectedLanguage: language,
            onLanguageChanged: (value) => setState(() => language = value),
          ),
        ),
      ),
    ));

    final picker = find.byType(PopupMenuButton<AppLanguage>);
    final labels = {
      AppLanguage.korean: ('🇰🇷', 'KO', '한국어'),
      AppLanguage.english: ('🇬🇧', 'EN', 'English'),
      AppLanguage.lao: ('🇱🇦', 'LA', 'ລາວ'),
    };
    for (final entry in labels.entries) {
      await tester.tap(picker);
      await tester.pumpAndSettle();
      for (final (flag, code, name) in labels.values) {
        final option = find.widgetWithText(PopupMenuItem<AppLanguage>, '$code  $name');
        expect(find.descendant(of: option, matching: find.text(flag)), findsOneWidget);
      }
      final (flag, code, name) = entry.value;
      await tester.tap(find.text('$code  $name'));
      await tester.pumpAndSettle();
      expect(language, entry.key);
      expect(find.descendant(of: picker, matching: find.text(flag)), findsOneWidget);
      expect(find.descendant(of: picker, matching: find.text(code)), findsOneWidget);
    }
    expect(language.code, 'lo');
  });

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

  const payer = {
    'id': 801, 'name': 'Sample payer', 'type': 'province', 'delivery_no': 27,
    'is_prepaid': true, 'customer_codes': ['LK 1234'],
  };
  const prior = {
    'id': 17, 'action': 'exclude', 'actor': 'Operator A',
    'reviewed_at': '2026-04-01T19:20:00Z', 'name': 'Recipient',
    'legacy': true, 'is_current': true, 'candidate': payer,
    'receipt_numbers': ['TEST 87'], 'customer_codes': ['LK 0001'],
  };
  Widget history(Future<dynamic> Function(String, Map<String, dynamic>) request) =>
      MaterialApp(home: DeliveryReviewHistoryScreen(
        language: AppLanguage.korean, scope: 'Sea · 2026 · V05', request: request,
      ));

  testWidgets('history shows local time, prior records and payer search without edit access', (tester) async {
    await tester.pumpWidget(history((method, args) async {
      expect(method, 'admin_delivery_review_history');
      return {'can_edit': false, 'items': [prior]};
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-04-02 02:20:00 · Operator A'), findsOneWidget);
    expect(find.textContaining('제외 · 현재 결정 · 기존 자료'), findsOneWidget);
    expect(find.text('수정'), findsNothing);
    await tester.enterText(find.byType(TextField), 'unknown');
    await tester.pumpAndSettle();
    expect(find.text('Sample payer'), findsNothing);
    await tester.enterText(find.byType(TextField), 'lk1234');
    await tester.pumpAndSettle();
    expect(find.text('Sample payer'), findsOneWidget);
    expect(find.textContaining('TEST 87'), findsOneWidget);
  });

  for (final undo in [true, false]) {
    testWidgets('correct a decision only after confirmation (undo $undo)', (tester) async {
      final writes = <Map<String, dynamic>>[];
      var loads = 0;
      await tester.pumpWidget(history((method, args) async {
        if (method == 'admin_delivery_review_history') {
          loads++;
          return {'can_edit': true, 'items': [prior]};
        }
        if (method == 'admin_delivery_review_options') {
          expect(args, {'p_event_id': 17});
          return {'token': 'new', 'candidates': [payer], 'excluded_ids': [801]};
        }
        expect(method, 'admin_correct_delivery_review');
        writes.add(args);
        return null;
      }));
      await tester.pumpAndSettle();
      await tester.tap(find.text('수정'));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final choice = find.text(undo ? '결정 취소 · 다시 검토' : '이 배송지 선택');
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      expect(find.text('배송 매칭 변경 확인'), findsOneWidget);
      expect(find.text('변경 전 · 제외'), findsOneWidget);
      expect(find.text(undo ? '결정 취소 · 다시 검토' : '변경 후 · 승인'), findsOneWidget);
      await tester.tap(find.text('이 항차에 적용'));
      await tester.pumpAndSettle();
      expect(writes.single, {'p_event_id': 17, 'p_token': 'new', 'p_profile_id': undo ? null : 801});
      expect(loads, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
