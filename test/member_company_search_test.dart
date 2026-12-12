import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:lkgroup_app/core/app_language.dart';
import 'package:lkgroup_app/core/cargo_result_recipient.dart';
import 'package:lkgroup_app/services/company_verification_service.dart';
import 'package:lkgroup_app/widgets/company_verification.dart';
import 'package:lkgroup_app/widgets/member_cargo_contacts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:lkgroup_app/config/supabase_config.dart';
import 'package:lkgroup_app/models/app_user.dart';
import 'package:lkgroup_app/services/shipment_service.dart';
import 'package:lkgroup_app/screens/shipment_search_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <http.Request>[];
  final responses = <String, dynamic>{};
  setUpAll(() async {
    expect(SupabaseConfig.isConfigured, isTrue,
        reason: 'Run this test with the CI test-only SUPABASE dart-defines.');
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://company-search.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        calls.add(request);
        return http.Response(jsonEncode(responses[request.url.pathSegments.last] ?? []),
            200, request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());
  setUp(() { calls.clear(); responses.clear(); });
  const member = AppUser(id: 'member', role: UserRole.member,
      name: '회원', phone: '02012345678', company: 'Test Company/테스트회사');

  test('default profile fields query registered company without an invoice', () async {
    responses['search_shipments_by_registered_company'] = [
      {'id': 2, 'consignee_name': '테스트회사', 'consignee_phone': '02012345678', 'receipt_number': 'LKS 0002', 'weight': 23}
    ];
    final rows = await ShipmentService.instance.searchRows(currentUser: member,
        recipient: member.name, phone: member.phone, year: '2026년', voyage: '09항차');
    expect(rows.single['company_match'], isNull);
    expect(rows.single['receipt_number'], 'LKS 0002');
    expect(rows.single['consignee_phone'], '02012345678');
    expect(rows.single['weight'], 23);
    final request = calls.singleWhere((r) => r.url.path.endsWith('search_shipments_by_registered_company'));
    final params = jsonDecode(request.body) as Map;
    expect(params['p_recipient'], member.name);
    expect(params['p_phone'], member.phone);
    expect(params['p_year'], 2026);
    expect(params['p_voyage'], '09');
    expect(params.containsKey('p_company'), isFalse);
  });
  test('waybill results preserve the server decision when legacy ownership overlaps', () async {
    responses['search_member_waybill_cargo'] = [
      {'id': 1, 'consignee_name': 'Owner', 'receipt_number': 'LKS 0001'},
      {'id': 2, 'invoice_suffix_match': true, 'direct_hit': true},
      {'id': 3, 'invoice_suffix_match': true, 'direct_hit': false},
    ];
    final rows = await ShipmentService.instance.searchRows(currentUser: member, invoice: '1234');
    expect(rows.length, 3);
    expect(rows.first['receipt_number'], 'LKS 0001');
    expect(rows[1]['invoice_suffix_match'], isTrue);
    expect(rows.last['direct_hit'], isFalse);
    expect(calls.map((r) => r.url.pathSegments.last), ['search_member_waybill_cargo']);
  });
  test('registered-contact lookup uses the selected trip and merges a related item once', () async {
    responses['search_member_waybill_cargo'] = [
      {'id': 4, 'contact_lookup': true, 'invoice_suffix_match': true, 'direct_hit': true, 'consignee_name': 'R***'},
      {'id': 5, 'contact_lookup': true, 'invoice_suffix_match': true, 'direct_hit': false, 'invoice_number': '••••'},
    ];
    final rows = await ShipmentService.instance.searchRows(currentUser: member, invoice: 'WB-1234',
        route: 'SEA', year: '2026년', voyage: '03항차', recipient: member.name, phone: member.phone);
    expect(rows.map((r) => r['id']), [4, 5]);
    expect(rows.last['direct_hit'], isFalse);
    expect(rows.last['invoice_number'], '••••');
    final request = calls.singleWhere((r) => r.url.path.endsWith('/search_member_waybill_cargo'));
    expect(jsonDecode(request.body), {
      'p_route': 'SEA', 'p_year': 2026, 'p_voyage': '03', 'p_box_number': '',
      'p_invoice': 'WB-1234', 'p_recipient': member.name, 'p_phone': member.phone,
    });
    expect(calls.any((r) => r.url.path.endsWith('search_shipments_by_invoice_suffix')), isFalse);
  });

  test('only complete recipient identity groups cargo', () {
    const local = '02055550101';
    expect(cargoResultRecipientKey('TestRecipient', local),
      cargoResultRecipientKey('Test   RECIPIENT', '00856 20 55550101'));
    expect(cargoResultVoyageKey('012'), cargoResultVoyageKey('12'));
    expect(cargoResultVoyageKey('012A'), '012A');
    expect(cargoResultVoyageKey('000'), '0');
    for (final name in ['Q***', 'R•••', '수취인 불명', 'unknown', '-']) {
      expect(cargoResultRecipientKey(name, local), isNull);
    }
    for (final phone in ['1234567', '020****0101', '0205555010112345']) {
      expect(cargoResultRecipientKey('Test Recipient', phone), isNull);
    }
  });

  testWidgets('cargo summaries group by trip and full recipient, and expand per box', (tester) async {
    const trip = {'route': '한국->라오스 해상', 'shipment_year': 2026, 'voyage': '012'};
    responses['search_shipments_for_current_user'] = [
      {...trip, 'id': 1, 'box_number': 'QA-01', 'invoice_number': 'TEST-WB-01',
        'consignee_name': 'Test Receiver', 'consignee_phone': '020-5555-0101',
        'quantity': 2, 'received_at': '2026-01-31'},
      {...trip, 'id': 3, 'voyage': '12', 'box_number': 'QA-03', 'invoice_number': 'TEST-WB-03',
        'consignee_name': 'TestReceiver', 'consignee_phone': '+856 20 55550101',
        'receipt_number': 'LKS 02'},
      {...trip, 'id': 5, 'box_number': 'QA-05', 'invoice_number': 'TEST-WB-05',
        'consignee_name': 'Other Test Receiver', 'consignee_phone': '020-5555-0102',
        'quantity': 4},
      {...trip, 'id': 6, 'voyage': '02', 'box_number': 'QA-06',
        'consignee_name': 'Test Receiver', 'consignee_phone': '02055550101'},
    ];
    responses['lookup_member_contact_cargo'] = [
      {...trip, 'id': 2, 'box_number': 'QA-02', 'contact_lookup': true,
        'invoice_suffix_match': true, 'direct_hit': false, 'received_at': null,
        'invoice_number': '••••', 'consignee_name': 'Q***', 'consignee_phone': '••••0101',
        'created_at': '2026-02-01T00:00:00Z'},
      {...trip, 'id': 4, 'box_number': 'QA-04', 'contact_lookup': true,
        'invoice_suffix_match': true, 'direct_hit': false, 'invoice_number': '••••',
        'consignee_name': 'Q***', 'consignee_phone': '••••0101'},
    ];
    responses['member_cargo_voyage_dates'] = [
      {'route':trip['route'],'year':'2026','voyage':'012','listed':true,
       'estimated_arrival':'2026-02-14','estimated_dispatch':'2026-02-17',
       'arrived_on':null,'dispatched_on':null},
    ];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ShipmentSearchBody(
      language: AppLanguage.english, isLoggedIn: true, currentUser: member,
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Search Cargo'));
    await tester.pumpAndSettle();
    Finder summary(int id) => find.byKey(ValueKey('cargo-summary-$id'));
    for (final id in [1, 2, 3, 4, 5, 6]) {
      expect(summary(id), findsOneWidget);
    }
    expect(find.textContaining('TEST-WB-03'), findsOneWidget);
    final visibleRecipients = find.text('Test Receiver').evaluate().length +
        find.text('TestReceiver').evaluate().length;
    expect(visibleRecipients, 2); // One header in each of two distinct voyages.
    expect(find.textContaining('Voyage 012'), findsOneWidget);
    expect(find.textContaining('Voyage 12'), findsNothing);
    expect(find.text('Q***'), findsNWidgets(2));
    expect(find.text('Warehouse receipt date'), findsNothing);
    final beforeExpand = calls.length;
    await tester.tap(summary(1));
    await tester.pumpAndSettle();
    expect(find.text('Warehouse receipt date'), findsOneWidget);
    expect(find.text('Not recorded'), findsNothing);
    expect(find.text('Total Quantity: 6 item(s)', findRichText: true), findsNothing);
    expect(find.text('Total Quantity: 2 item(s)', findRichText: true), findsOneWidget);
    await tester.ensureVisible(summary(2));
    await tester.tap(summary(2));
    await tester.pumpAndSettle();
    expect(calls.length, beforeExpand);
    expect(find.text('Warehouse receipt date'), findsNWidgets(2));
    expect(find.text('2026-01-31'), findsOneWidget);
    expect(find.text('Not recorded'), findsOneWidget);
    expect(find.text('Estimated arrival in Laos'), findsNWidgets(2));
    expect(find.text('2026-02-14'), findsNWidgets(2));
    expect(find.text('Estimated dispatch in Laos'), findsNWidgets(2));
    expect(find.text('2026-02-17'), findsNWidgets(2));
    final dates = calls.singleWhere((request)=>request.url.path.endsWith('member_cargo_voyage_dates'));
    expect((jsonDecode(dates.body)['p_trips'] as List).map((trip) => trip['voyage']),
        unorderedEquals(['012', '12', '02']));
    expect(find.textContaining('2026-02-01'), findsNothing);
    await tester.ensureVisible(summary(1));
    await tester.tap(summary(1));
    await tester.pumpAndSettle();
    expect(find.text('2026-01-31'), findsNothing);
    expect(find.text('Not recorded'), findsOneWidget);
    final search = find.widgetWithText(ElevatedButton, 'Search Cargo');
    await tester.ensureVisible(search);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(find.text('Warehouse receipt date'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sender and receiver fields validate each person separately', (tester) async {
    final key = GlobalKey<FormState>();
    final values = <String,String>{};
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Form(key: key,
        child: CargoContactFields(values: values, language: AppLanguage.english)))));
    expect(key.currentState!.validate(), isTrue);
    await tester.enterText(find.byKey(const ValueKey('sender_name')), 'Sender');
    await tester.enterText(find.byKey(const ValueKey('receiver_phone')), '02055550101');
    expect(key.currentState!.validate(), isFalse);
    await tester.enterText(find.byKey(const ValueKey('sender_phone')), '+82 10 0000 1234');
    await tester.enterText(find.byKey(const ValueKey('receiver_name')), 'Receiver');
    expect(key.currentState!.validate(), isTrue);
    expect(values['receiver_phone'], '02055550101');
  });
  test('company status and review use DB RPCs without client-supplied identity', () async {
    responses['my_company_verification'] = {'id': 7, 'status': 'pending', 'company': 'Company'};
    expect((await CompanyVerificationService.mine())['status'], 'pending');
    await CompanyVerificationService.review(7, 'approve');
    final request = calls.last;
    expect(request.url.path, endsWith('admin_review_company_verification'));
    expect(jsonDecode(request.body), {'p_request_id': 7, 'p_action': 'approve'});
  });
  testWidgets('administrator reviews matching company cargo before approving', (tester) async {
    responses['admin_list_company_verifications'] = [
      {'id': 7, 'member_name': '회원', 'member_phone': '02012345678', 'company': '테스트회사', 'email': 'member@example.test', 'status': 'pending', 'match_count': 12,
       'matches': [{'consignee_name': '테스트회사', 'consignee_phone': '02055555555', 'customer_codes': ['123'], 'cargo_count': 12}]}
    ];
    await tester.pumpWidget(const MaterialApp(home: CompanyVerificationScreen(language: AppLanguage.korean)));
    await tester.pumpAndSettle();
    expect(find.text('회사명 일치 화물: 12'), findsOneWidget);
    expect(find.textContaining('LK 0123'), findsOneWidget);
    await tester.tap(find.text('일치 확인·승인'));
    await tester.pumpAndSettle();
    expect(find.textContaining('이 회원과 회사의 관계를 확인했습니까?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '일치 확인·승인').last);
    await tester.pumpAndSettle();
    expect(calls.where((r) => r.url.path.endsWith('admin_review_company_verification')).length, 1);
    await tester.pumpWidget(const SizedBox());
  });

}
