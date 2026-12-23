import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/core/app_language.dart';
import '../lib/screens/member_customer_link_screen.dart';
import '../lib/widgets/customer_identity_card.dart';
import '../lib/services/customer_identity_service.dart';

void main() {
  test('customer ID parsing preserves identity and does not strip the statement prefix', () {
    expect(CustomerIdentityService.normalizeCode('23'), '023');
    expect(CustomerIdentityService.normalizeCode('LK 0023'), '023');
    expect(CustomerIdentityService.displayCode('123456'), 'LK 123456');
    expect(CustomerIdentityService.normalizeCode('ID 023'), '023');
    expect(CustomerIdentityService.normalizeCode('9023'), '9023');
    expect(CustomerIdentityService.normalizeCode('Hong / Lee'), isNull);
    expect(CustomerIdentityService.normalizeCode('0'), isNull);
  });
  testWidgets('compact header exposes customer ID without opening account settings', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CustomerIdentityCard(userId: 'member', language: AppLanguage.korean, compact: true, loadIdentity: () async => {'customer_code': '023', 'status': 'linked'}))));
    await tester.pumpAndSettle(); expect(find.text('고객 고유 ID: LK 0023'), findsOneWidget); expect(tester.takeException(), isNull);
  });
  testWidgets('shows the unique customer ID and no invented number for an unmatched member', (tester) async {
    var matched = true;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CustomerIdentityCard(userId: 'member', language: AppLanguage.korean, loadIdentity: () async => {'customer_code': matched ? '023' : null, 'status': matched ? 'linked' : 'unmatched'}))));
    await tester.pumpAndSettle(); expect(find.text('고객 고유 ID'), findsOneWidget); expect(find.text('LK 0023'), findsOneWidget);
    matched = false; await tester.tap(find.byIcon(Icons.refresh)); await tester.pumpAndSettle();
    expect(find.text('연결된 고객 ID 없음'), findsOneWidget); expect(find.text('LK 0023'), findsNothing);
  });
  testWidgets('late response cannot reveal a previous members ID', (tester) async {
    final old = Completer<Map<String, dynamic>>(), current = Completer<Map<String, dynamic>>();
    Widget page(String id, Future<Map<String, dynamic>> result) => MaterialApp(home: Scaffold(body: CustomerIdentityCard(userId: id, language: AppLanguage.korean, loadIdentity: () => result)));
    await tester.pumpWidget(page('old', old.future)); await tester.pumpWidget(page('new', current.future));
    old.complete({'customer_code': '001', 'status': 'linked'}); await tester.pump(); expect(find.text('LK 0001'), findsNothing);
    current.complete({'customer_code': '047', 'status': 'linked'}); await tester.pumpAndSettle(); expect(find.text('LK 0047'), findsOneWidget); expect(tester.takeException(), isNull);
  });
  for (final stale in [true, false]) {
    testWidgets('member ID suggestion, manual search, explicit approval (stale $stale)', (tester) async {
      tester.view.physicalSize = const Size(390, 940);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writes = <Map<String, dynamic>>[];
      final searches = <String>[];
      bool? result;
      const old = {'id': 'first', 'name': 'Old', 'code': 'LK 0003', 'phone': '111'};
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
        TextButton(onPressed: () async {
          result = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) =>
            MemberCustomerLinkScreen(profileId: 'sample', language: AppLanguage.korean, request: (method, params) async {
              expect(params['p_member'], 'sample');
              if (method == 'admin_member_customer_candidates') {
                searches.add(params['p_query'] as String);
                final blank = searches.last.isEmpty;
                return {
                  'member': {'id': 'sample', 'name': 'Tester', 'phone': '02000000001 / 01000000001'},
                  'current': old,
                  'candidates': [
                    if (blank) {...old, 'token': null},
                    {
                      'id': 'second', 'name': 'Test', 'code': 'LK 0004', 'phone': '02000000001',
                      'name_match': false, 'phone_match': false, 'short_phone': blank,
                      'other_members': 1, 'shipment_count': 2,
                      'token': blank ? 'suggested' : 'manual',
                    },
                  ],
                };
              }
              expect(method, 'admin_link_member_customer');
              writes.add(params);
              if (stale) throw StateError('MATCH_STALE');
              return {'status': 'linked', 'code': 'LK 0004'};
            }),
          ));
        }, child: const Text('Open')),
      ))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('현재 연결됨'), findsOneWidget);
      expect(find.textContaining('라오스 번호 8자리 일치'), findsOneWidget);
      expect(find.text('연결 검토'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' LK 0004 ');
      await tester.pumpAndSettle();
      expect(find.text('연결 검토'), findsNothing);
      await tester.tap(find.text('조회'));
      await tester.pumpAndSettle();
      expect(searches, ['', 'LK 0004']);
      for (final confirm in [false, true]) {
        await tester.ensureVisible(find.text('연결 검토'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('연결 검토'));
        await tester.pumpAndSettle();
        expect(find.text('고객 ID 연결 확인'), findsOneWidget);
        expect(find.text('변경 전'), findsOneWidget);
        expect(find.text('변경 후'), findsOneWidget);
        expect(find.textContaining('다른 회원 1명'), findsWidgets);
        expect(find.textContaining('본인 여부'), findsWidgets);
        expect(writes, isEmpty);
        await tester.tap(find.text(confirm ? '연결 승인' : '취소'));
        await tester.pumpAndSettle();
      }
      expect(writes.single, {'p_member': 'sample', 'p_customer': 'second', 'p_token': 'manual'});
      if (stale) {
        expect(find.text('정보가 변경됐습니다. 다시 조회하세요.'), findsOneWidget);
        expect(find.text('연결 검토'), findsNothing);
        expect(result, isNull);
      } else {
        expect(result, isTrue);
        expect(find.text('Open'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
