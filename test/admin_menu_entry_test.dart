// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:convert';
import 'package:lkgroup_app/services/content_service.dart';
import 'package:lkgroup_app/services/content_translation_service.dart';
import 'package:lkgroup_app/models/app_user.dart';
import 'package:lkgroup_app/screens/notice_management_screen.dart';
import 'package:lkgroup_app/screens/schedule_management_screen.dart';
import 'package:lkgroup_app/services/live_data_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:lkgroup_app/screens/member_management_screen.dart';
import 'package:lkgroup_app/screens/support_screen.dart';
import 'package:lkgroup_app/screens/voyage_total_management_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <http.Request>[];
  final responses = <String, dynamic>{};
  Future<http.Response> Function(http.Request)? responder;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://company-search.invalid', publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        calls.add(request);
        if (responder != null) return responder!(request);
        return http.Response(jsonEncode(responses[request.url.pathSegments.last] ?? []),
          200, request: request, headers: {'content-type': 'application/json'});
      }),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());
  setUp(() { calls.clear(); responses.clear(); responder = null; });

  testWidgets('members load on entry and ID management is a prominent body card', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    responses['profiles'] = [{'id': 'm1', 'name': 'Visible member', 'role': 'member'}];
    await tester.pumpWidget(const MaterialApp(home: MemberManagementScreen()));
    await tester.pumpAndSettle();
    expect(calls.any((r) => r.url.path.endsWith('/profiles')), isTrue);
    expect(find.textContaining('Visible member'), findsOneWidget);
    expect(find.byKey(const Key('member-customer-id-management')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('고객 ID 관리')), findsNothing);
    final before = calls.length;
    LiveDataService.instance.topics = {'profiles','shipments'};
    LiveDataService.instance.notifyListeners();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(calls.length, before);
    await tester.pumpWidget(const SizedBox());
  });

  for (final menu in ['notices', 'schedules']) {
    testWidgets('$menu loads once and refreshes only when Search is pressed', (tester) async {
      const admin = AppUser(id: 'manager', role: UserRole.admin);
      final screen = menu == 'notices' ? const NoticeManagementScreen(user: admin) : const ScheduleManagementScreen(user: admin);
      await tester.pumpWidget(MaterialApp(home: screen)); await tester.pumpAndSettle();
      final before = calls.length;
      expect(before, greaterThan(0));
      LiveDataService.instance.topics = {'*'}; LiveDataService.instance.notifyListeners();
      await tester.pump(const Duration(seconds: 31)); await tester.pumpAndSettle();
      expect(calls.length, before);
      await tester.tap(find.text('검색').first); await tester.pumpAndSettle();
      expect(calls.length, greaterThan(before)); expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('schedule saves the source and manual translation before the provider replies', () async {
    final started = Completer<void>();
    final allowTranslation = Completer<void>();
    final filled = Completer<http.Request>();
    const revision = '2026-12-12T10:01:00Z';
    responder = (request) async {
      final body = jsonDecode(request.body) as Map;
      Object result = {};
      if (request.url.path.endsWith('/ai-assistant')) {
        expect(body['allow_deferred'], false);
        expect(body['target_language'], 'lo');
        expect(body['text_fields'], ['detail']);
        started.complete();
        await allowTranslation.future;
        result = {'translations':['ຂໍ້ມູນ']};
      } else if (body.containsKey('auto_content_translations')) {
        filled.complete(request);
      } else {
        result = {...body, 'id':'s12', 'updated_at':revision};
      }
      return http.Response(jsonEncode(result), 200, request: request,
        headers: {'content-type':'application/json'});
    };
    final stored = await ContentService.updateSchedule('s12', {
      'detail':'항차 안내', 'detail_en':'Manual text', 'detail_lo':'',
      'laos_arrived_on':null, 'laos_dispatched_on':null,
    }, expectedUpdatedAt:'2026-12-11T10:01:00Z').timeout(const Duration(seconds: 3));
    expect(stored['detail'], '항차 안내');
    expect(calls.first.method, 'PATCH');
    expect(calls.first.url.queryParameters['updated_at'], 'eq.2026-12-11T10:01:00Z');
    await started.future.timeout(const Duration(seconds: 3));
    allowTranslation.complete();
    final repair = await filled.future.timeout(const Duration(seconds: 3));
    expect(jsonDecode(repair.body), {'detail_lo':'ຂໍ້ມູນ',
      'auto_content_translations':{'detail_lo':'ຂໍ້ມູນ'}});
    expect(repair.url.queryParameters['updated_at'], 'eq.$revision');
  });

  test('a failed or deferred translation leaves the notice eligible for retry', () async {
    final client = Supabase.instance.client;
    final row = {'id':'n1','updated_at':'2026-12-12T10:01:00Z','title':'선적 공지'};
    responder = (request) async {
      final target = jsonDecode(request.body)['target_language'];
      return http.Response(target == 'en' ? '{"error":"unavailable"}' :
        jsonEncode({'deferred':true,'translations':['선적 공지']}), target == 'en' ? 503 : 200,
        request:request,headers:{'content-type':'application/json'});
    };
    await ContentTranslationService.fillMissing(client, 'notices', row);
    expect(calls.where((r)=>r.method=='PATCH'), isEmpty);
    expect(calls.where((r)=>r.url.path.endsWith('/ai-assistant')), hasLength(2));
    responder = (request) async {
      final body = jsonDecode(request.body);
      return http.Response(jsonEncode(request.method=='PATCH'?{}:{'translations':[
        body['target_language']=='en'?'Announcement':'ແຈ້ງການ']}),200,
        request:request,headers:{'content-type':'application/json'});
    };
    await ContentTranslationService.fillMissing(client, 'notices', row);
    expect(jsonDecode(calls.last.body)['title_en'], 'Announcement');
    expect(jsonDecode(calls.last.body)['title_lo'], 'ແຈ້ງການ');
  });

  testWidgets('an existing web schedule opens with a numeric year and all dates optional', (tester) async {
    tester.view.physicalSize = const Size(1100, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    responses['shipping_schedules'] = [{
      'id':'s12','route':'한국->라오스 해상','origin':'인천','destination':'비엔티안',
      'year':'2026','voyage':'12항차','updated_at':'2026-12-12T10:01:00Z'
    }];
    const admin = AppUser(id:'manager',role:UserRole.admin);
    await tester.pumpWidget(const MaterialApp(home:ScheduleManagementScreen(user:admin)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.state<FormState>(find.byType(Form)).validate(), isTrue);
    await tester.tap(find.text('취소').last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manager inbox loads on entry without acknowledging requests', (tester) async {
    responses['list_support_requests'] = {'rows': [], 'has_more': false};
    await tester.pumpWidget(const MaterialApp(home: SupportInboxScreen(manager: true)));
    await tester.pumpAndSettle();
    final request = calls.firstWhere((r) => r.url.path.endsWith('/list_support_requests'));
    expect(jsonDecode(request.body)['p_manager'], isTrue);
    expect(jsonDecode(request.body)['p_search'], '');
    expect(calls.any((r) => r.url.path.endsWith('/open_support_request')), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('voyage totals show saved results without fetching or recalculating cargo', (tester) async {
    responses['admin_excel_bulk_batches'] = [
      {'route': 'Sea', 'shipment_year': 2026, 'voyage': '09'},
    ];
    responses['voyage_settlement_snapshots'] = [
      {'id': 1, 'route_key': 'sea', 'route_label': 'Sea', 'shipment_year': 2026,
        'voyage': '09', 'gross_usd': 20, 'discount_usd': 2, 'net_usd': 18,
        'calculated_at': '2026-10-17'},
    ];
    await tester.pumpWidget(const MaterialApp(home: VoyageTotalManagementScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Sea · 2026 · 09'), findsOneWidget);
    expect(find.textContaining('18'), findsWidgets);
    expect(calls.any((r) => r.url.path.endsWith('/admin_excel_bulk_rows')), isFalse);
    expect(calls.any((r) => r.url.path.endsWith('/admin_save_voyage_settlement_snapshot')), isFalse);
    final request = calls.singleWhere((r) => r.url.path.endsWith('/voyage_settlement_snapshots'));
    expect(request.url.queryParameters['select'], isNot(contains('receipts')));
    final before = calls.length;
    LiveDataService.instance.topics = {'profiles','shipments'};
    LiveDataService.instance.notifyListeners();
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(calls.length, before);
    await tester.pumpWidget(const SizedBox());
  });
}
