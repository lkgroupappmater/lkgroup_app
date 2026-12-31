import 'package:lkgroup_app/core/carrier_connections_text.dart';
import 'package:lkgroup_app/screens/carrier_connections_screen.dart';
import 'package:lkgroup_app/services/carrier_connection_form.dart';
import 'package:lkgroup_app/services/carrier_connections.dart';
import 'package:lkgroup_app/services/ans_portal.dart';
import 'package:lkgroup_app/screens/waybill_intake_screen.dart';
import 'package:lkgroup_app/services/waybill_intake_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lkgroup_app/core/app_language.dart';
import 'package:lkgroup_app/core/waybill_intake_text.dart';
import 'package:lkgroup_app/core/domestic_tracking_text.dart';
import 'package:lkgroup_app/screens/domestic_tracking_screen.dart';
import 'package:lkgroup_app/services/domestic_tracking_service.dart';
import 'package:lkgroup_app/models/app_user.dart';
import 'package:lkgroup_app/services/shipment_filter_options_service.dart';

void main() {
  group('carrier connections', () {
    Map<String, dynamic> row(String code, List<String> patterns, {bool active = true}) =>
        {'code': code, 'name': 'Service $code', 'active': active, 'patterns': patterns};

    test('only changes affecting recognition trigger optional review', () {
      expect(CarrierCatalog.fallback.needsReview, isFalse);
      expect(CarrierCatalog.fromRows([row('HAL', [])]).needsReview, isFalse);
      for (final item in [
        row('NEW', []),
        row('HAL', [r'^HL[0-9]{8}$']),
        row('ANS', [], active: false),
        {...row('JT', []), 'customized': true},
      ]) {
        expect(CarrierCatalog.fromRows([item]).needsReview, isTrue);
      }
    });

    test('review uses only existing LK identifiers and keeps the initial result on failure', () async {
      final original = [{'carrier': 'HAL'}];
      final reviewed = [{'carrier': 'NEW'}];
      final changed = CarrierCatalog.fromRows([row('NEW', [])]);
      final calls = <Map<String, dynamic>>[];
      Future<List<dynamic>> review(
        CarrierCatalog catalog, {
        bool uploaded = true,
        bool failedScan = false,
        List<dynamic>? results,
      }) => CarrierConnections.review(
        catalog: catalog,
        uploaded: uploaded,
        batchId: 'batch',
        fileId: 'file',
        scanned: failedScan ? [] : original,
        request: (action, body) async {
          calls.add({'action': action, ...body});
          if (results == null) throw const DomesticTrackingException('REQUEST_FAILED');
          return {'waybills': results};
        },
      );
      expect(await review(CarrierCatalog.fallback), same(original));
      expect(await review(changed, uploaded: false), same(original));
      expect(calls, isEmpty);
      expect(await review(changed), same(original));
      expect(await review(changed, results: []), same(original));
      expect(await review(changed, results: reviewed), same(reviewed));
      expect(await review(changed, results: reviewed, failedScan: true), same(reviewed));
      expect(calls, hasLength(4));
      for (final call in calls) {
        expect(call, {'action': 'review', 'batch_id': 'batch', 'file_id': 'file'});
      }
    });

    test('custom and nonstandard ANS batches commit atomically on the carrier route', () {
      final catalog = CarrierCatalog.fromRows([
        row('NEW', []), row('HAL', []), row('ANS', [r'^AX[0-9]{8}$']),
      ]);
      final standard = <Map<String, dynamic>>[
        {'carrier': 'HAL', 'tracking_number': 'VTE12345678901'},
        {'carrier': 'ANS', 'tracking_number': '8261234567890'},
        {'is_reference_photo': true, 'carrier': 'NEW'},
      ];
      expect(catalog.needsCarrierCommit(standard), isFalse);
      expect(catalog.needsCarrierCommit([
        ...standard, {'carrier': 'NEW', 'tracking_number': 'ZX123456'},
      ]), isTrue);
      expect(catalog.needsCarrierCommit([
        ...standard, {'carrier': 'ANS', 'tracking_number': 'ax 12345678'},
      ]), isTrue);
      expect(catalog.needsCarrierCommit([
        {'carrier': 'ANS', 'tracking_number': '1234'},
      ]), isFalse);
    });

    test('every sample screen explains the supported barcode and manual fallback', () {
      for (final language in AppLanguage.values) {
        expect(connectionText(language, 'sampleHelp'), contains('Code 128'));
        expect(connectionText(language, 'scanFailure'), contains('Code 128'));
        expect(connectionText(language, 'aiNotice'), contains('OpenAI API'));
        expect(connectionText(language, 'aiScan'), contains('AI'));
      }
    });

    test('barcode and optional AI each send one sample request and parse reviewed fields', () async {
      final actions = <String>[];
      Future<Map<String, dynamic>> request(String action, Map<String, dynamic> body) async {
        actions.add(action);
        expect(body, {'carrier': 'NEW', 'mime_type': 'image/jpeg', 'image_base64': 'AQID'});
        return {
          'samples': [
            {'number': 'zx 123456', 'brand': ' New    Express '},
            {'number': 'ZX123456', 'brand': 'Duplicate'},
            {'number': 'ZX223456', 'brand': '<unsafe>'},
            {'number': 'ZX323456', 'brand': 'Label 1234567'},
            {'number': 'ZX423456', 'brand': 'ຂົນສົ່ງ'},
            {'number': '2026-01-01', 'brand': 'Date'},
          ],
        };
      }
      final image = base64Decode('AQID');
      final local = await submitCarrierSample(
        image, 'NEW', CarrierSampleMode.barcode, request: request,
      );
      expect(actions, ['sample_scan']);
      expect(local.every((row) => row['brand'] == ''), isTrue);
      final ai = await submitCarrierSample(
        image, 'NEW', CarrierSampleMode.ai, request: request,
      );
      expect(actions, ['sample_scan', 'sample_ocr']);
      expect(ai, hasLength(4));
      expect(ai.first, {'number': 'ZX123456', 'brand': 'New Express'});
      expect(ai[1]['brand'], isEmpty);
      expect(ai[2]['brand'], isEmpty);
      expect(ai[3]['brand'], 'ຂົນສົ່ງ');
    });

    test('a failed barcode scan never retries using the AI option', () async {
      final actions = <String>[];
      await expectLater(submitCarrierSample(
        base64Decode('AQID'), 'NEW', CarrierSampleMode.barcode,
        request: (action, _) async {
          actions.add(action);
          throw const DomesticTrackingException('INVALID_IMAGE');
        },
      ), throwsA(isA<DomesticTrackingException>()));
      expect(actions, ['sample_scan']);
    });

    test('new and updated formats complement built-ins without ambiguous suggestions', () {
      final catalog = CarrierCatalog.fromRows([
        row('ANS', [r'^AX[0-9]{7}-[0-9]{2}$']),
        row('HAL', []),
        row('NEW', [r'^ZX[0-9]{6}$', r'^VTE[0-9]{11}$']),
        row('SECOND', [r'^ZX[0-9]{6}$', r'^703[0-9]{7}$']),
        row('OLD', [r'^703[0-9]{7}$'], active: false),
      ]);
      expect(catalog.detect('ax 1234567-89'), 'ANS');
      expect(catalog.detect('8261234567890'), 'ANS');
      expect(catalog.accepts('ANS', 'AX1234567-89'), isTrue);
      expect(catalog.accepts('ANS', '123456'), isFalse);
      expect(catalog.detect('ZX123456'), isNull);
      expect(catalog.detect('VTE12345678901'), isNull);
      expect(catalog.detect('7031234567'), 'SECOND');
      expect(catalog.choices('').containsKey('OLD'), isFalse);
      expect(catalog.choices('OLD')['OLD'], 'Service OLD');
      expect(catalog.choices('', history: true)['OLD'], 'Service OLD');
      expect(catalog.accepts('OLD', '7031234567'), isFalse);
      expect(CarrierCatalog.fallback.choices('NEW')['NEW'], 'NEW');
      expect(CarrierCatalog.fromRows([]).detect('VTE12345678901'), 'HAL');
    });

    test('untrusted format strings, dates and phone numbers never trigger a suggestion', () {
      final catalog = CarrierCatalog.fromRows([
        row('NEW', [r'^([A-Z]+)+$', r'^.*$', r'^ZX[0-9]{41}$',
          r'^ZX[0-9]{2,8}$', r'^020[0-9]{8}$']),
      ]);
      expect(catalog.detect('ZX123456'), isNull);
      expect(catalog.detect('02000000000'), isNull);
      expect(CarrierCatalog.validSample('2026-01-01'), isFalse);
      expect(CarrierCatalog.validSample('ABCDEF'), isFalse);
    });

    test('correcting an OCR draft respects manual, printed and conflicting carriers', () {
      final catalog = CarrierCatalog.fromRows([
        row('NEW', [r'^ZX[0-9]{6}$']),
        row('HAL', []),
      ]);
      final draft = WaybillCarrierChoice.fromScan({
        'tracking_number': 'ZX123456', 'decoded_barcode': 'ZX123456', 'carrier': 'NEW',
      }, detect: catalog.detect);
      draft.changeNumber('VTE12345678901');
      expect(draft.carrier, 'HAL');
      draft.choose('NEW');
      draft.changeNumber('VTE12345678901');
      expect(draft.carrier, 'NEW');
      final printed = WaybillCarrierChoice.fromScan(
        {'carrier': 'HAL', 'carrier_text': 'HAL'}, detect: catalog.detect,
      );
      printed.changeNumber('ZX123456');
      expect(printed.carrier, 'HAL');
      final ambiguous = WaybillCarrierChoice.fromScan(
        {'barcode_conflict': true}, detect: catalog.detect,
      );
      ambiguous.changeNumber('ZX123456');
      expect(ambiguous.carrier, isEmpty);
    });

    test('save sends reviewed samples and version, key is write-only', () {
      final form = CarrierConnectionForm.fromRow({
        'code': 'NEW', 'name': 'New', 'version': 7, 'has_key': true,
        'config': {
          'enabled': true, 'endpoint': 'https://example.com/api',
          'auth': 'header', 'status_map': {'D': 'delivered'},
        },
        'samples': [{'number': 'zx 123456', 'brand': 'New'}],
      });
      final saved = form.payload();
      expect(saved['version'], 7);
      expect(saved['config']['status_map']['D'], 'delivered');
      expect(saved['config']['number_field'], 'tracking_number');
      expect(saved['samples'][0]['number'], 'ZX123456');
      expect(saved.containsKey('api_key'), isFalse);
      final updated = form.payload(key: 'example-only');
      expect(updated['api_key'], 'example-only');
      expect(updated['config'].containsKey('api_key'), isFalse);
      expect(form.payload().containsKey('api_key'), isFalse);
      form.enabled = false;
      form.clearKey = true;
      final removed = form.payload(key: 'example-only');
      expect(removed['clear_key'], isTrue);
      expect(removed.containsKey('api_key'), isFalse);
      form.samples.add({'number': 'ZX123456'});
      expect(() => form.payload(), throwsA(isA<DomesticTrackingException>()
          .having((e) => e.code, 'code', 'DUPLICATE_SAMPLE')));
    });

    test('Anousith confirmation uses only the reviewed timeline and version', () {
      const number = '8260000000001';
      const event = '31/12/2026 09:15 ຮັບພັດສະດຸ';
      final input = AnsPortalInput.fromCopy(number, [
        '#1 ເລກບິນ: $number',
        'ເລກບິນ: $number',
        'ຈາກ: ສາຂາ A', 'ໂທ: 00000000',
        'ຄ່າບໍລິການ: 10,000 ກີບ', 'Total 10,000 KIP',
        'ລາຍລະອຽດສະຖານະ', event,
      ].join('\n'));
      expect(input.body, {'tracking_number': number, 'text': '$number\n$event'});
      const reply = {
        'id': 'fixture', 'tracking_number': number,
        'updated_at': '2026-12-31T03:00:00Z',
        'origin': 'A', 'destination': 'B', 'status': 'accepted',
        'events': [{'occurred_at': '2026-12-31T02:15:00Z', 'status': 'accepted'}],
      };
      final result = AnsPortalPreview(input, reply);
      expect(result.route, 'A → B');
      expect(result.confirm(), {
        ...input.body, 'id': 'fixture', 'updated_at': reply['updated_at'],
        'confirmed': true,
      });
      for (final invalid in [
        {...reply, 'tracking_number': '8260000000002'},
        {...reply, 'id': ''},
        {...reply, 'events': []},
      ]) {
        expect(() => AnsPortalPreview(input, invalid),
            throwsA(isA<DomesticTrackingException>()));
      }
    });

    test('Anousith strips contacts and summaries from the Lao portal layout', () {
      const n = '8260000000001';
      const history = '24-12-2026, 16:54\nຈັດສົ່ງສຳເລັດແລ້ວ\n'
          '22-12-2026, 15:44\nກຳລັງຍ້າຍໄປສາຂາປາຍທາງ\n'
          '22-12-2026, 15:25\nຢູ່ສາຂາຕົ້ນທາງ';
      final copied = [
        '#1 ຜົນການຄົ້ນຫາ: $n', 'ແຂວງ ກ', 'ແຂວງ ຂ', 'ສາຂາ ເໜືອ', 'ສາຂາ ໜຶ່ງ',
        'ເລກບິນ:', n, 'ຈາກ: ທົດສອບ', 'ເຖິງ: ທົດສອບ', 'ໂທ: 00000000',
        'ສາຂາ ຄ', 'ຄ່າບໍລິການ: 10,000 ກີບ', 'Total 10,000 KIP',
        'ລາຍລະອຽດສະຖານະ', '24-12-2026, 16:54', 'ຈັດສົ່ງສຳເລັດແລ້ວ',
        'ສົ່ງສຳເລັດ: 6 ມື້ແລ້ວ', '22-12-2026, 15:44', ' ກຳລັງຍ້າຍໄປສາຂາປາຍທາງ',
        '22-12-2026, 15:25', ' ຢູ່ສາຂາຕົ້ນທາງ', '-', ' ລໍຖ້າສາຂາຮັບເຄື່ອງ', 'ເລີ່ມກວດສອບ',
      ].join('\r\n');
      final input = AnsPortalInput.fromCopy(n, copied);
      expect(input.text, '$n\nສາຂາ ເໜືອ\nສາຂາ ໜຶ່ງ\n$history');
      expect(AnsPortalInput.fromCopy(n, input.text).body, input.body);
      expect(AnsPortalInput.fromCopy(n, '$n\n$history').text, '$n\n$history');
      expect(() => AnsPortalInput.fromCopy(n, '$n\n$history\n24-12-2026, 17:00\nໂທ: 00000000'),
          throwsA(isA<DomesticTrackingException>()));
    });

    test('Anousith rejects mixed numbers, incomplete or oversized pastes', () {
      const n = '8260000000001';
      const timeline = '24-12-2026, 16:54 ຈັດສົ່ງສຳເລັດແລ້ວ';
      for (final copy in [
        n, timeline, '8260000000002\n$timeline', '1$n\n$timeline',
        '$n\n8260000000002\n$timeline', '$n\n$timeline' * 1500,
      ]) {
        expect(() => AnsPortalInput.fromCopy(n, copy),
            throwsA(isA<DomesticTrackingException>()));
      }
    });

    test('all carrier settings have Korean, English and Lao labels', () {
      for (final value in connectionWords.values) {
        expect(value.length, AppLanguage.values.length);
        expect(value.every((v) => v.trim().isNotEmpty), isTrue);
      }
      for (final key in carrierApiFields.keys) {
        expect(connectionWords.containsKey(key), isTrue);
      }
    });

    testWidgets('staff and signed-out admin cannot open settings directly', (tester) async {
      for (final role in [UserRole.staff, UserRole.admin]) {
        await tester.pumpWidget(MaterialApp(home: CarrierConnectionsScreen(
          user: AppUser(id: 'fixture', role: role), language: AppLanguage.english,
        )));
        await tester.pump();
        expect(find.text(connectionText(AppLanguage.english, 'FORBIDDEN')), findsOneWidget);
        expect(find.byKey(const Key('carrier-api-key')), findsNothing);
        expect(find.byKey(const Key('ans-portal-open')), findsNothing);
      }
    });
  });

  Future<void> choose(WidgetTester tester, String value) async {
    final dropdown = tester.widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
      .firstWhere((w) => w.items!.any((item) => item.value == value));
    dropdown.onChanged!(value); await tester.pump();
  }
  Future<void> editor(WidgetTester tester, Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) call, {Future<List<DomesticPhotoSelection>> Function()? pickPhotos}) async {
    tester.view.physicalSize = const Size(1000, 2600); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: DomesticWaybillEditor(language: AppLanguage.korean,
      loadFilterBatches: () async => const [ShipmentBatchOption(route: 'sea', year: 2026, voyage: '08'), ShipmentBatchOption(route: 'sea', year: 2026, voyage: '09')], callApi: call, pickPhotos: pickPhotos)));
    await tester.pumpAndSettle();
  }
  Future<void> enterStatement(WidgetTester tester) async {
    await choose(tester, 'sea'); await choose(tester, '2026'); await choose(tester, '08');
    await tester.enterText(find.byKey(const Key('delivery-receipt-number')), 'LKS 03');
    await tester.enterText(find.byKey(const Key('delivery-tracking-number')), 'VTE12345678901');
    await choose(tester, 'HAL');
  }
  const statement = {'route':'sea','shipment_year':2026,'voyage':'08','receipt_number':'LKS 03'};
  testWidgets('statement confirmation is required and the canonical LK receipt stays separate from the waybill', (tester) async {
    final calls = <Map<String, dynamic>>[];
    await editor(tester, (action, body) async {
      calls.add({'action':action, ...body});
      if (action == 'statement_resolve') return {'statement':statement,'cargo_count':2,'cargo':[]};
      return {'parcels':[{}]};
    });
    await enterStatement(tester);
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.text(domesticText(AppLanguage.korean, 'STATEMENT_REQUIRED')), findsOneWidget);
    await tester.tap(find.byKey(const Key('delivery-confirm-statement'))); await tester.pumpAndSettle();
    expect(calls.single['receipt_number'], 'LKS 03');
    await choose(tester, '09');
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    expect(calls.length, 1);
    await choose(tester, '08');
    await tester.tap(find.byKey(const Key('delivery-confirm-statement'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    expect(calls.last['action'], 'save_batch'); expect(calls.last['link_scope'], 'statement');
    expect(calls.last['statement'], statement); expect(calls.last['shipment_id'], isNull);
    expect(calls.last['tracking_number'], 'VTE12345678901'); expect(tester.takeException(), isNull);
  });
  testWidgets('ecommerce references save without an international cargo selection', (tester) async {
    final calls = <Map<String, dynamic>>[];
    await editor(tester, (action, body) async { calls.add({'action':action, ...body}); return {'parcels':[{}]}; });
    await choose(tester, 'reference');
    await tester.enterText(find.byKey(const Key('delivery-reference-number')), 'EC-003');
    await tester.enterText(find.byKey(const Key('delivery-tracking-number')), 'VTE12345678901'); await choose(tester, 'HAL');
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    expect(calls.single['reference'], {'reference_type':'ecommerce','reference_number':'EC-003'});
    expect(calls.single['service_kind'], 'ecommerce'); expect(calls.single['shipment_id'], isNull);
    expect(calls.single['statement'], isNull); expect(tester.takeException(), isNull);
  });
  testWidgets('late confirmation cannot link the receipt that the operator has already changed', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    await editor(tester, (action, body) => pending.future);
    await enterStatement(tester);
    await tester.tap(find.byKey(const Key('delivery-confirm-statement'))); await tester.pump();
    await tester.enterText(find.byKey(const Key('delivery-receipt-number')), 'LKS 04');
    pending.complete({'statement':statement,'cargo_count':2,'cargo':[]}); await tester.pumpAndSettle();
    expect(find.textContaining(domesticText(AppLanguage.korean, 'statementConfirmed')), findsNothing);
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    expect(find.text(domesticText(AppLanguage.korean, 'STATEMENT_REQUIRED')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('selected photos open shared review with the confirmed statement and never save automatically', (tester) async {
    final calls = <Map<String, dynamic>>[];
    final image = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1ZkAAAAASUVORK5CYII=');
    await editor(tester, (action, body) async {
      calls.add({'action': action, ...body});
      if (action == 'statement_resolve') return {'statement': statement, 'cargo_count': 1, 'cargo': []};
      return {'parcels': [{}, {}]};
    }, pickPhotos: () async => [DomesticPhotoSelection('one.png', image), DomesticPhotoSelection('two.png', image)]);
    await enterStatement(tester);
    await tester.tap(find.byKey(const Key('delivery-confirm-statement'))); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delivery-add-waybill'))); await tester.pumpAndSettle();
    final numbers = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == domesticText(AppLanguage.korean, 'tracking'));
    await tester.enterText(numbers.last, 'JTLA123456789012'); await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('delivery-pick-photos')));
    await tester.tap(find.byKey(const Key('delivery-pick-photos'))); await tester.pumpAndSettle();
    final screen=tester.widget<WaybillIntakeScreen>(find.byType(WaybillIntakeScreen));
    expect(screen.files.map((f)=>f.name), ['one.png','two.png']);
    expect(screen.fixedLink?['statement'], statement);
    expect(calls.any((c)=>c['action']=='save_batch'), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets('dedicated cargo photo button bypasses tracking details', (tester) async {
    final image=base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1ZkAAAAASUVORK5CYII=');
    await editor(tester,(action,body) async => {'statement':statement,'cargo_count':1,'cargo':[]},pickPhotos:()async=>[DomesticPhotoSelection('box.png',image)]);
    await enterStatement(tester);
    await tester.tap(find.byKey(const Key('delivery-confirm-statement')));await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('delivery-add-reference-photos')));
    await tester.tap(find.byKey(const Key('delivery-add-reference-photos')));await tester.pumpAndSettle();
    final screen=tester.widget<WaybillIntakeScreen>(find.byType(WaybillIntakeScreen));
    expect(screen.referenceOnly,isTrue);expect(screen.files.single.name,'box.png');expect(screen.fixedLink?['statement'],statement);
    expect(tester.takeException(),isNull);
  });
  testWidgets('reference photos attach to a confirmed statement without requiring a waybill number', (tester) async {
    final calls = <Map<String, dynamic>>[];
    final image = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a1ZkAAAAASUVORK5CYII=');
    await editor(tester, (action, body) async {
      calls.add({'action':action,...body});
      return {'statement':statement,'cargo_count':1,'cargo':[]};
    }, pickPhotos: () async => [DomesticPhotoSelection('box.png', image)]);
    await choose(tester,'sea'); await choose(tester,'2026'); await choose(tester,'08');
    await tester.enterText(find.byKey(const Key('delivery-receipt-number')),'LKS 03');
    await tester.tap(find.byKey(const Key('delivery-confirm-statement'))); await tester.pumpAndSettle();
    tester.widget<DropdownButton<bool>>(find.byType(DropdownButton<bool>)).onChanged!(true); await tester.pump();
    expect(find.byKey(const Key('delivery-tracking-number')),findsNothing);
    await tester.ensureVisible(find.byKey(const Key('delivery-save')));
    await tester.tap(find.byKey(const Key('delivery-save'))); await tester.pumpAndSettle();
    final screen=tester.widget<WaybillIntakeScreen>(find.byType(WaybillIntakeScreen));
    expect(screen.referenceOnly,isTrue);expect(screen.fixedLink?['statement'],statement);
    expect(screen.files.single.name,'box.png');expect(calls.any((c)=>c['action']=='save_batch'),isFalse);
    expect(tester.takeException(),isNull);
  });
  test('intake validates 50 images at 5MB each and rejects excess before reading bytes',(){
    final file=IntakeFile('photo.jpg',5242880,()async=>throw StateError('must not read'));
    expect(()=>WaybillIntakeService.validate(List.filled(50,file)),returnsNormally);
    expect(()=>WaybillIntakeService.validate(List.filled(51,file)),throwsA(isA<DomesticTrackingException>()));
    expect(()=>WaybillIntakeService.validate([IntakeFile('too-large.jpg',5242881,file.readBytes)]),throwsA(isA<DomesticTrackingException>()));
  });
  testWidgets('management keeps grouped results until an explicit refresh', (tester) async {
    tester.view.physicalSize = const Size(1000, 3200); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    final actions = <String>[];
    final parcels = List.generate(2, (i) => <String,dynamic>{'id':'id$i','group_key':'same-statement','statement':statement,'carrier_name':'HAL','carrier':'HAL','tracking_number':'VTE1234567890$i','delivery_kind':'province','service_kind':'domestic','status':'delivered','integration':'auto','events':[],'photo_urls':[],'receiver_name':'원*연','receiver_phone':'020 5555 ****','recipient_masked':true,'origin':'','destination':'','can_manage':false});
    await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(language: AppLanguage.korean,
      user: const AppUser(id:'test',role:UserRole.admin), manage:true, loadFilterBatches: () async => [],
      callApi: (action, body) async { actions.add(action); return {'parcels':parcels,'has_more':false}; })));
    await tester.pumpAndSettle();
    expect(actions, ['list_groups']); expect(find.byKey(const ValueKey('statement-group-same-statement')), findsOneWidget);
    expect(find.text('LK 명세서 번호: LKS 03'), findsOneWidget);
    expect(find.text('수취인 전화번호: 020 5555 ****'), findsWidgets);
    await tester.pump(const Duration(minutes:5)); await tester.pumpAndSettle();
    expect(actions, ['list_groups']);
    await tester.tap(find.text(domesticText(AppLanguage.korean, 'list')));
    await tester.pumpAndSettle();
    expect(actions, ['list_groups','list_groups']);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
  group('domestic contact lookup', () {
    final name = find.byKey(const Key('domestic-contact-name'));
    final phone = find.byKey(const Key('domestic-contact-phone'));
    Future<void> open(WidgetTester tester, UserRole role, AppLanguage language,
        List<Map<String, dynamic>> calls) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
        user: AppUser(id: 'demo', role: role), language: language,
        manage: role != UserRole.member,
        loadFilterBatches: () async => const [
          ShipmentBatchOption(route: 'sea', year: 2026, voyage: '08'),
        ],
        callApi: (action, body) async {
          calls.add({'action': action, ...body});
          if (action != 'contact_lookup' || body['page'] != 0) {
            return {'parcels': [], 'has_more': false};
          }
          return {
            'parcels': [{
              'id': 'demo-waybill', 'group_key': 'demo-group', 'statement': statement,
              'receiver_name': 'Demo', 'receiver_phone': '02000000000',
              'recipient_masked': false, 'carrier_name': 'HAL', 'carrier': 'HAL',
              'tracking_number': 'TEST1234', 'status': 'registered', 'events': [],
              'delivery_kind': 'province', 'service_kind': 'domestic',
            }],
            'has_more': true,
          };
        },
      )));
      await tester.pumpAndSettle();
      if (role != UserRole.member) {
        expect(calls.single['action'], 'list_groups');
        calls.clear();
      }
      expect(name, findsNothing);
      await tester.enterText(find.byType(TextField).first, 'DEMO 01');
      await choose(tester, 'contact');
      await tester.pumpAndSettle();
      expect(find.text(domesticText(language, 'contactHint')), findsOneWidget);
      expect(name, findsOneWidget);
      expect(phone, findsOneWidget);
    }

    Future<void> search(WidgetTester tester, AppLanguage language) async {
      await tester.tap(find.text(domesticText(language, 'search')));
      await tester.pumpAndSettle();
    }

    testWidgets('contact search uses both fields and trip filters across pages', (tester) async {
      final calls = <Map<String, dynamic>>[];
      const lang = AppLanguage.korean;
      await open(tester, UserRole.member, lang, calls);
      await choose(tester, 'sea');
      await choose(tester, '2026');
      await choose(tester, '08');
      await tester.enterText(name, '  가상 회사  ');
      await tester.enterText(phone, ' +856 (20) 0000-0000 ');
      expect(calls, isEmpty);
      await search(tester, lang);
      final expected = {
        'action': 'contact_lookup', 'name': '가상 회사', 'phone': '+856 (20) 0000-0000',
        'route': 'sea', 'shipment_year': '2026', 'voyage': '08', 'page': 0, 'grouped': true,
      };
      expect(calls.single, expected);
      expect(find.text('HAL · TEST1234'), findsOneWidget);
      await tester.tap(find.text(domesticText(lang, 'more')));
      await tester.pumpAndSettle();
      expect(calls.last, {...expected, 'page': 1});
      expect(find.text(domesticText(lang, 'contactEmpty')), findsOneWidget);
      await tester.enterText(name, '수정');
      await tester.pumpAndSettle();
      expect(find.text(domesticText(lang, 'prev')), findsNothing);
      expect(calls.length, 2);
      await search(tester, lang);
      expect(calls.last, {...expected, 'name': '수정'});
      await choose(tester, 'statement');
      await tester.pumpAndSettle();
      expect(find.text('HAL · TEST1234'), findsNothing);
      await search(tester, lang);
      expect(calls.last['action'], 'statement_lookup');
      expect(calls.last['statement_number'], 'DEMO 01');
      expect(calls.last.containsKey('phone'), isFalse);
      expect(calls.last.containsKey('name'), isFalse);
    });

    for (final role in [UserRole.staff, UserRole.admin, UserRole.partner]) {
      testWidgets('operator can search by company or phone alone as ${role.name}', (tester) async {
        final calls = <Map<String, dynamic>>[];
        final lang = role == UserRole.staff ? AppLanguage.lao : AppLanguage.english;
        await open(tester, role, lang, calls);
        await tester.enterText(name, 'ທົດສອບ');
        expect(calls, isEmpty);
        await search(tester, lang);
        expect(calls.single, {
          'action': 'contact_lookup', 'name': 'ທົດສອບ', 'phone': '',
          'route': '', 'shipment_year': null, 'voyage': '', 'page': 0, 'grouped': true,
        });
        await tester.enterText(name, '');
        await tester.enterText(phone, '0000');
        await search(tester, lang);
        expect(calls.last['action'], 'contact_lookup');
        expect(calls.last['phone'], '0000');
        expect(calls.last['name'], '');
        expect(calls.length, 2);
      });
    }

    testWidgets('invalid or blank contact searches do not reach the API', (tester) async {
      final calls = <Map<String, dynamic>>[];
      const lang = AppLanguage.english;
      await open(tester, UserRole.member, lang, calls);
      for (final (n, p) in [
        ('', ''), ('A  ', ''), ('--', '1234'), ('', '012'),
        ('', '0000000000000000'), ('Demo', '12+34'), ('Demo', '123A4'),
      ]) {
        await tester.enterText(name, n);
        await tester.enterText(phone, p);
        await search(tester, lang);
        expect(find.text(domesticText(lang, 'INVALID_CONTACT_SEARCH')), findsOneWidget);
      }
      expect(calls, isEmpty);
    });
  });

  testWidgets('filters contain only DB batches and cascade without submitting a search', (tester) async {
    const batches = [
      ShipmentBatchOption(route: 'sea', year: 2026, voyage: '02'),
      ShipmentBatchOption(route: 'sea', year: 2026, voyage: '10'),
      ShipmentBatchOption(route: 'sea', year: 2025, voyage: '01'),
      ShipmentBatchOption(route: 'air', year: 2024, voyage: '03'),
    ];
    await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
      language: AppLanguage.korean, user: const AppUser(id: 'test', role: UserRole.member),
      loadFilterBatches: () async => batches,
    )));
    await tester.pumpAndSettle();
    List<DropdownButton<String>> selects() => tester.widgetList<DropdownButton<String>>(
      find.byType(DropdownButton<String>)).where((w) => !w.items!.any((item) => item.value == 'statement')).toList();
    List<String?> values(int i) => selects()[i].items!.map((v) => v.value).toList();
    expect(values(0), ['', 'air', 'sea']);
    selects()[0].onChanged!('sea'); await tester.pump();
    expect(values(1), ['', '2026', '2025']);
    selects()[1].onChanged!('2026'); await tester.pump();
    expect(values(2), ['', '10', '02']);
    selects()[2].onChanged!('02'); await tester.pump();
    selects()[0].onChanged!('air'); await tester.pump();
    expect(values(1), ['', '2024']); expect(values(2), ['', '03']);
    final states = tester.stateList<FormFieldState<String>>(find.byType(DropdownButtonFormField<String>)).where((s) => s.widget.key != null).toList();
    expect(states[1].value, ''); expect(states[2].value, '');
    expect(find.text('조회 가능한 배송 내역이 없습니다. 입력한 번호와 검색 조건을 확인해 주세요.'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('failed batch load is distinct from empty data and can be retried', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
      language: AppLanguage.korean, user: const AppUser(id: 'test', role: UserRole.member),
      loadFilterBatches: () async { if (calls++ == 0) throw Exception('offline'); return []; },
    )));
    await tester.pumpAndSettle();
    expect(find.text('검색 조건을 불러오지 못했습니다. 다시 시도하거나 번호만으로 조회하세요.'), findsOneWidget);
    await tester.tap(find.text('다시 시도')); await tester.pumpAndSettle();
    expect(find.text('선택할 운송 데이터가 없습니다. 번호만으로 조회할 수 있습니다.'), findsOneWidget);
    expect(calls, 2); expect(tester.takeException(), isNull);
  });
  testWidgets('an unlinked searched statement carries its canonical details into registration', (tester) async {
    tester.view.physicalSize = const Size(1000, 2600); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    final calls=<String>[];
    await tester.pumpWidget(MaterialApp(home:DomesticTrackingScreen(language:AppLanguage.korean,
      user:const AppUser(id:'test',role:UserRole.admin),loadFilterBatches:()async=>const [ShipmentBatchOption(route:'sea',year:2026,voyage:'08')],
      callApi:(action,body)async{calls.add(action);return {'parcels':[],'cargo_count':2,'link_context':{'link_scope':'statement','statement':statement,'receiver_name':'Matched customer','receiver_phone':'02012345678','delivery_kind':'province','service_kind':'domestic'}};})));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first,'LKS03');
    await tester.tap(find.text(domesticText(AppLanguage.korean,'search')));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('domestic-new')));await tester.pumpAndSettle();
    expect(find.text('LKS 03'),findsWidgets);expect(find.text('Matched customer'),findsOneWidget);
    expect(find.text('02012345678'),findsOneWidget);expect(find.textContaining('연결할 명세서 확인 완료'),findsOneWidget);
    expect(calls,['statement_lookup']);expect(tester.takeException(),isNull);
  });
  Map<String, dynamic> photoRow(String id, List<String> urls) => {
    'id': id, 'group_key': 'same', 'statement': statement, 'carrier_name': 'HAL',
    'tracking_number': 'TRACK-$id', 'delivery_kind': id == 'a' ? 'province' : 'city',
    'service_kind': 'domestic', 'status': 'in_transit', 'events': [],
    'origin': '', 'destination': '', 'photo_urls': urls,
    'receiver_name': 'Sample', 'receiver_phone': '02012345678', 'recipient_masked': false,
  };
  Future<void> photoResults(WidgetTester tester, List<Map<String, dynamic>> rows,
      {bool manage = false, AppLanguage language = AppLanguage.korean}) async {
    tester.view.physicalSize = const Size(1000, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
      language: language, manage: manage,
      user: AppUser(id: 'test', role: manage ? UserRole.admin : UserRole.member),
      loadFilterBatches: () async => [],
      callApi: (action, body) async => {'parcels': rows},
    )));
    await tester.pumpAndSettle();
    if (!manage) {
      await tester.enterText(find.byType(TextField).first, 'LKS 03');
      await tester.tap(find.text(domesticText(language, 'search')));
      await tester.pumpAndSettle();
    }
  }
  List<String> photoUrls(WidgetTester tester) => tester.widgetList<Image>(find.byType(Image))
      .map((widget) => (widget.image as NetworkImage).url).toList();
  const front = 'https://photo.test/a.jpg', back = 'https://photo.test/b.jpg';
  const box = 'https://photo.test/box.jpg', shared = 'https://photo.test/shared.jpg';
  testWidgets('tapping the number shows only its primary photo and keeps management in one bottom gallery', (tester) async {
    await photoResults(tester, [
      {...photoRow('a', [front, shared]), 'can_manage': true,
        'managed_photos': [{'url': front, 'path': 'a.jpg'}, {'url': shared, 'path': 'shared.jpg'}]},
      {...photoRow('b', [back, shared]), 'can_manage': false},
      {...photoRow('cargo', [box]), 'is_reference_photo': true, 'can_manage': true,
        'managed_photos': [{'url': box, 'path': 'box.jpg'}]},
    ], manage: true);
    final number = find.byKey(const ValueKey('domestic-number-a'));
    final gallery = find.text(domesticText(AppLanguage.korean, 'photo'));
    expect(gallery, findsOneWidget);
    expect(tester.getTopLeft(gallery).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('domestic-number-b'))).dy));
    expect(photoUrls(tester), isEmpty);
    await tester.tap(number);
    await tester.pumpAndSettle();
    expect(photoUrls(tester), [front]);
    expect(find.byKey(const ValueKey('domestic-photo-delete-a.jpg')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('domestic-toggle-photo-a')));
    await tester.pumpAndSettle();
    await tester.tap(gallery);
    await tester.pumpAndSettle();
    expect(photoUrls(tester), unorderedEquals([front, shared, back, box]));
    expect(find.byKey(const ValueKey('domestic-photo-delete-a.jpg')), findsOneWidget);
    expect(find.byKey(const ValueKey('domestic-photo-delete-shared.jpg')), findsNothing);
    expect(find.byKey(const ValueKey('domestic-edit-cargo')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('customer opens just one waybill and expands all cargo and waybills separately', (tester) async {
    await photoResults(tester, [
      photoRow('a', [front, box]),
      {...photoRow('b', [back]), 'waybill_photo_urls': [front, back, back]},
      {...photoRow('cargo', [shared]), 'receiver_name': '', 'receiver_phone': '', 'is_reference_photo': true},
    ]);
    final gallery = find.text(domesticText(AppLanguage.korean, 'photo'));
    expect(gallery, findsOneWidget);
    for (final id in ['a', 'b']) {
      final summary = find.byKey(ValueKey('domestic-summary-$id'));
      await tester.tap(summary);
      await tester.pumpAndSettle();
      expect(photoUrls(tester), [id == 'a' ? front : back]);
      await tester.tap(summary);
      await tester.pumpAndSettle();
    }
    await tester.tap(gallery);
    await tester.pumpAndSettle();
    expect(photoUrls(tester), unorderedEquals([front, back, box, shared]));
    expect(find.text(domesticText(AppLanguage.korean, 'deletePhoto')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a standalone legacy number still opens its single signed image', (tester) async {
    final row = photoRow('legacy', [])
      ..remove('statement')
      ..remove('group_key')
      ..remove('photo_urls')
      ..['photo_url'] = front;
    await photoResults(tester, [row]);
    await tester.tap(find.byKey(const ValueKey('domestic-summary-legacy')));
    await tester.pumpAndSettle();
    expect(photoUrls(tester), [front]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('shared, explicitly unassigned and partially restricted images never become a fallback waybill', (tester) async {
    await photoResults(tester, [
      photoRow('a', [shared]), photoRow('b', [shared]),
      {...photoRow('c', [front]), 'waybill_photo_urls': []},
      {...photoRow('d', [box]), 'photo_restricted': true},
    ]);
    for (final id in ['a', 'b', 'c', 'd']) {
      await tester.tap(find.byKey(ValueKey('domestic-summary-$id')));
      await tester.pumpAndSettle();
    }
    expect(photoUrls(tester), isEmpty);
    expect(find.text(domesticText(AppLanguage.korean, 'galleryOnly')), findsNWidgets(3));
    expect(find.text(domesticText(AppLanguage.korean, 'restricted')), findsOneWidget);
    await tester.tap(find.text(domesticText(AppLanguage.korean, 'photo')));
    await tester.pumpAndSettle();
    expect(photoUrls(tester), unorderedEquals([front, shared, box]));
    expect(tester.takeException(), isNull);
  });
  testWidgets('registered reference-only rows expose editing and confirmed deletion', (tester) async {
    tester.view.physicalSize = const Size(1000, 2600); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize); addTearDown(tester.view.resetDevicePixelRatio);
    var deleted=false; final writes=<Map<String,dynamic>>[];
    final row=<String,dynamic>{'id':'ref-photo','is_reference_photo':true,'can_manage':true,'updated_at':'version','group_key':'group','photo_urls':['https://photo.test/ref.jpg'],'managed_photos':[{'path':'ref.jpg','url':'https://photo.test/ref.jpg'}],'statement':statement};
    await tester.pumpWidget(MaterialApp(home:DomesticTrackingScreen(language:AppLanguage.korean,
      user:const AppUser(id:'test',role:UserRole.admin),manage:true,loadFilterBatches:()async=>[],callApi:(action,body)async{
        if(action=='delete'){writes.add(body);deleted=true;return {'deleted_ids':['ref-photo'],'parcels':[]};}
        return {'parcels':deleted?[]:[row]};
      })));
    await tester.pumpAndSettle();expect(find.byKey(const ValueKey('domestic-edit-ref-photo')),findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('domestic-delete-ref-photo')));await tester.pumpAndSettle();expect(writes,isEmpty);
    await tester.tap(find.text(domesticText(AppLanguage.korean,'cancel')));await tester.pumpAndSettle();expect(writes,isEmpty);
    await tester.tap(find.byKey(const ValueKey('domestic-delete-ref-photo')));await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('domestic-delete-confirm')));await tester.pumpAndSettle();
    expect(writes.single,{'confirmed':true,'id':'ref-photo','updated_at':'version'});
    expect(find.byKey(const ValueKey('domestic-delete-ref-photo')),findsNothing);expect(tester.takeException(),isNull);
  });
  testWidgets('reference-only editor saves metadata with no tracking field', (tester) async {
    tester.view.physicalSize=const Size(1000,2600);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final calls=<Map<String,dynamic>>[];
    await tester.pumpWidget(MaterialApp(home:DomesticWaybillEditor(language:AppLanguage.korean,
      row:{'id':'photo','is_reference_photo':true,'link_scope':'statement','statement':statement,'delivery_kind':'province','service_kind':'domestic','updated_at':'v'},
      loadFilterBatches:()async=>const [ShipmentBatchOption(route:'sea',year:2026,voyage:'08')],
      callApi:(action,body)async{calls.add({'action':action,...body});return {'parcel':{}};})));
    await tester.pumpAndSettle();expect(find.byKey(const Key('delivery-tracking-number')),findsNothing);
    await tester.tap(find.byKey(const Key('delivery-save')));await tester.pumpAndSettle();
    expect(calls.single['action'],'save');expect(calls.single['statement'],statement);expect(tester.takeException(),isNull);
  });
  testWidgets('Anousith imports are displayed as manual with a local time', (tester) async {
    await photoResults(tester, [
      {...photoRow('imported', []), 'carrier': 'ANS', 'carrier_name': 'Anousith',
       'tracking_number': '8260000000001', 'integration': 'portal',
       'synced_at': '2026-12-31T02:15:00Z'},
    ], manage: true, language: AppLanguage.english);
    final label = domesticText(AppLanguage.english, 'portalConfirmed');
    expect(find.text('$label: 2026-12-31 09:15'), findsOneWidget);
    expect(find.text(domesticText(AppLanguage.english, 'connection')), findsNothing);
  });

  testWidgets('delivery history starts compact and expands chronologically', (tester) async {
    tester.view.physicalSize=const Size(1000,2600);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    final row={'id':'timeline','carrier_name':'ANS','tracking_number':'8262698692960','delivery_kind':'province','service_kind':'domestic','status':'in_transit','photo_urls':[],'origin':'','destination':'','events':[
      {'occurred_at':'2026-09-28T03:08:00Z','source':'carrier','status':'in_transit','description':'LATEST SCAN','location':''},
      {'occurred_at':'2026-09-26T04:32:00Z','source':'carrier','status':'accepted','description':'EARLIEST SCAN','location':''}]};
    await tester.pumpWidget(MaterialApp(home:DomesticTrackingScreen(language:AppLanguage.korean,user:const AppUser(id:'test',role:UserRole.admin),manage:true,loadFilterBatches:()async=>[],callApi:(action,body)async=>{'parcels':[row]})));
    await tester.pumpAndSettle();expect(find.text('LATEST SCAN'),findsOneWidget);expect(find.text('EARLIEST SCAN'),findsNothing);
    await tester.tap(find.byKey(const ValueKey('domestic-history-timeline')));await tester.pumpAndSettle();
    expect(find.text('EARLIEST SCAN'),findsOneWidget);expect(tester.getTopLeft(find.text('EARLIEST SCAN')).dy,lessThan(tester.getTopLeft(find.text('LATEST SCAN')).dy));
    await tester.tap(find.byKey(const ValueKey('domestic-history-timeline')));await tester.pumpAndSettle();expect(find.text('EARLIEST SCAN'),findsNothing);expect(tester.takeException(),isNull);
  });
  Map<String, dynamic> localizedRow(String id) => {
    ...photoRow(id, []),
    'origin': 'ວຽງຈັນ', 'destination': 'ປາກເຊ',
    'route_i18n': {'ko': '비엔티안 → 팍세', 'en': 'Vientiane → Pakse'},
    'events': [
      {
        'occurred_at': '2026-09-28T03:08:00Z', 'source': 'carrier', 'status': 'in_transit',
        'location': 'ສາຂາປາກເຊ', 'location_i18n': {'ko': '팍세 지점', 'en': 'Pakse branch'},
        'description': 'ຮອດສາຂາແລ້ວ', 'description_i18n': {'ko': '지점 도착', 'en': 'Arrived at branch'},
      },
      {
        'occurred_at': '2026-09-26T04:32:00Z', 'source': 'carrier', 'status': 'accepted',
        'location': 'ສາຂາວຽງຈັນ', 'location_i18n': {'ko': '비엔티안 지점', 'en': 'Vientiane branch'},
        'description': 'ຮັບພັດສະດຸ', 'description_i18n': {'ko': '택배 접수', 'en': 'Parcel received'},
      },
    ],
  };
  testWidgets('route and history translations follow each original and switch in place', (tester) async {
    tester.view.physicalSize = const Size(1000, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls = <String>[];
    Future<void> show(AppLanguage language) async {
      await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
        language: language, user: const AppUser(id: 'test', role: UserRole.admin),
        manage: true, loadFilterBatches: () async => [],
        callApi: (action, body) async {
          calls.add(action);
          return {'parcels': [localizedRow('localized')]};
        },
      )));
      await tester.pumpAndSettle();
    }
    void expectInOrder(List<String> lines) {
      var previous = -1.0;
      for (final line in lines) {
        final text = find.text(line);
        expect(text, findsOneWidget);
        final top = tester.getTopLeft(text).dy;
        expect(top, greaterThan(previous));
        previous = top;
      }
    }
    await show(AppLanguage.korean);
    expectInOrder(['ວຽງຈັນ → ປາກເຊ', '비엔티안 → 팍세', 'ສາຂາປາກເຊ', '팍세 지점', 'ຮອດສາຂາແລ້ວ', '지점 도착']);
    expect(find.text('택배 접수'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('domestic-history-localized')));
    await tester.pumpAndSettle();
    expectInOrder(['ສາຂາວຽງຈັນ', '비엔티안 지점', 'ຮັບພັດສະດຸ', '택배 접수', '팍세 지점']);
    await show(AppLanguage.english);
    expect(find.text('팍세 지점'), findsNothing);
    expectInOrder(['ວຽງຈັນ → ປາກເຊ', 'Vientiane → Pakse', 'ສາຂາວຽງຈັນ', 'Vientiane branch',
      'ຮັບພັດສະດຸ', 'Parcel received', 'ສາຂາປາກເຊ', 'Pakse branch', 'ຮອດສາຂາແລ້ວ', 'Arrived at branch']);
    await show(AppLanguage.lao);
    expectInOrder(['ວຽງຈັນ → ປາກເຊ', 'ສາຂາວຽງຈັນ', 'ຮັບພັດສະດຸ', 'ສາຂາປາກເຊ', 'ຮອດສາຂາແລ້ວ']);
    for (final line in ['Vientiane → Pakse', 'Vientiane branch', 'Arrived at branch', '비엔티안 → 팍세', '팍세 지점', '지점 도착']) {
      expect(find.text(line), findsNothing);
    }
    expect(calls, ['list_groups']);
    expect(tester.takeException(), isNull);
  });
  for (final language in AppLanguage.values) {
    testWidgets('member opens details and reads the entire history in ${language.code}', (tester) async {
      final row = localizedRow('long');
      row['events'] = [
        for (var i = 10; i >= 1; i--)
          {
            'occurred_at': DateTime.utc(2026, 9, i).toIso8601String(),
            'source': 'carrier', 'status': 'in_transit',
            'location': 'ສາຂາປາກເຊ $i',
            'location_i18n': {'ko': '팍세 $i 지점', 'en': 'Pakse $i branch'},
            'description': 'ຮອດສາຂາແລ້ວ $i',
            'description_i18n': {'ko': '지점 도착 $i', 'en': 'Arrived at branch $i'},
          },
      ];
      await photoResults(tester, [row], language: language);
      await tester.tap(find.byKey(const ValueKey('domestic-summary-long')));
      await tester.pumpAndSettle();
      expect(find.text('ສາຂາປາກເຊ 10'), findsOneWidget);
      expect(find.text('ສາຂາປາກເຊ 1'), findsNothing);
      await tester.tap(find.text(domesticText(language, 'expandHistory')));
      await tester.pumpAndSettle();
      for (var i = 1; i <= 10; i++) {
        expect(find.text('ສາຂາປາກເຊ $i'), findsOneWidget);
        expect(find.text('ຮອດສາຂາແລ້ວ $i'), findsOneWidget);
        final ko = language == AppLanguage.korean ? findsOneWidget : findsNothing;
        final en = language == AppLanguage.english ? findsOneWidget : findsNothing;
        expect(find.text('팍세 $i 지점'), ko);
        expect(find.text('지점 도착 $i'), ko);
        expect(find.text('Pakse $i branch'), en);
        expect(find.text('Arrived at branch $i'), en);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('member details skip masked, absent, duplicate or source-less translations', (tester) async {
    await photoResults(tester, [
      localizedRow('a'),
      {...localizedRow('masked'), 'recipient_masked': true},
      {...photoRow('partial', []), 'route_i18n': {'ko': 'hidden route'}, 'events': [
        {
          'occurred_at': '2026-09-26T04:32:00Z', 'source': 'carrier', 'status': 'accepted',
          'location': '   ', 'location_i18n': {'ko': 'hidden location'},
          'description': 'ສຳເລັດ HAL', 'description_i18n': {'ko': ' ສຳເລັດ  hal '},
        },
      ]},
      {...photoRow('origin', []), 'origin': 'ວຽງຈັນ', 'destination': null,
        'route_i18n': {'en': 'Vientiane → —', 'ko': '  '}},
    ]);
    for (final id in ['a', 'masked', 'partial', 'origin']) {
      await tester.tap(find.byKey(ValueKey('domestic-summary-$id')));
      await tester.pumpAndSettle();
    }
    for (final line in ['비엔티안 → 팍세', '팍세 지점', '지점 도착']) {
      expect(find.text(line), findsOneWidget);
    }
    expect(find.textContaining('ສຳເລັດ'), findsOneWidget);
    expect(find.text('ວຽງຈັນ → —'), findsOneWidget);
    expect(find.text('Vientiane → —'), findsNothing);
    expect(find.textContaining('hidden'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('typing a number selects a carrier until the operator chooses one', (tester) async {
    await editor(tester, (_, body) async => <String, dynamic>{});
    final field = find.byKey(const Key('delivery-tracking-number'));
    await tester.enterText(field, '8260000012345');
    await tester.pump();
    expect(find.byKey(const ValueKey('carrier-ANS')), findsOneWidget);
    await choose(tester, 'HAL');
    await tester.enterText(field, '8260000012346');
    await tester.pump();
    expect(find.byKey(const ValueKey('carrier-HAL')), findsOneWidget);
  });
  test('manual correction after a failed scan respects choice, conflict and printed brand', () {
    final blank = WaybillCarrierChoice.fromScan({});
    blank.changeNumber('8260000012345');
    expect(blank.carrier, 'ANS');
    blank.changeNumber('826000001234');
    expect(blank.carrier, isEmpty);
    blank.choose('JT');
    blank.changeNumber('VTE12345678901');
    expect(blank.carrier, 'JT');
    blank.choose('');
    blank.changeNumber('VTE12345678901');
    expect(blank.carrier, 'HAL');
    final fromBarcode = WaybillCarrierChoice.fromScan({
      'carrier':'HAL', 'decoded_barcode':'VTE12345678901', 'tracking_number':'VTE12345678901',
    });
    fromBarcode.changeNumber('8260000012345');
    expect(fromBarcode.carrier, 'ANS');
    final printed = WaybillCarrierChoice.fromScan({'carrier':'JT', 'carrier_text':'J&T'});
    printed.changeNumber('8260000012345');
    expect(printed.carrier, 'JT');
    final conflicting = WaybillCarrierChoice.fromScan({'barcode_conflict':true});
    conflicting.changeNumber('8260000012345');
    expect(conflicting.carrier, isEmpty);
    conflicting.choose('ANS');
    expect(conflicting.carrier, 'ANS');
  });
  test('OCR reasons are readable from JSON or map responses in all app languages', () {
    const keys = ['OCR_AUTH','OCR_QUOTA','OCR_RATE_LIMIT','OCR_MODEL','OCR_UNAVAILABLE',
      'OCR_RESPONSE','OCR_REQUEST','OCR_RETRY_LIMIT','OCR_NOT_CONFIGURED'];
    for (final key in keys) {
      final details = {'error':key};
      expect(WaybillIntakeService.errorCode(details),key);
      expect(WaybillIntakeService.errorCode(jsonEncode(details)),key);
      for (final language in AppLanguage.values) {
        expect(intakeWords[key]![language.index],isNotEmpty);
        expect(intakeText(language,key),intakeWords[key]![language.index]);
      }
    }
    expect(WaybillIntakeService.errorCode('unavailable'),'REQUEST_FAILED');
    expect(intakeText(AppLanguage.korean,'OCR_RETRY_LIMIT'),contains('3회'));
  });
  test('carrier suggestions distinguish ANS from other numeric waybills', () {
    expect(DomesticTrackingService.detectCarrier('vte12345678901'), 'HAL');
    expect(DomesticTrackingService.detectCarrier('826 00000 12345'), 'ANS');
    expect(DomesticTrackingService.detectCarrier('826000001234'), isNull);
    expect(DomesticTrackingService.detectCarrier('82600000123456'), isNull);
    expect(DomesticTrackingService.detectCarrier('9000012345678'), isNull);
    expect(DomesticTrackingService.detectCarrier('JTLA123456789012'), 'JT');
    expect(DomesticTrackingService.detectCarrier('VT123-12345-12345'), 'MIXAY');
    expect(DomesticTrackingService.detectCarrier('VT1231234512345'), 'MIXAY');
    expect(DomesticTrackingService.detectCarrier('ee 12345678 5 la'), 'LAOPOST');
    expect(DomesticTrackingService.detectCarrier('CP000000005LA'), 'LAOPOST');
    expect(DomesticTrackingService.detectCarrier('EL000000080LA'), 'LAOPOST');
    for (final bad in ['EE123456784LA', 'EE123456785CN', '01000', 'EMS', '182500', 'EL00000080LA']) {
      expect(DomesticTrackingService.detectCarrier(bad), isNull);
    }
    expect(DomesticTrackingService.detectCarrier('1234567890123'), isNull);
    expect(DomesticTrackingService.isAnsCandidate('1234567890123'), isTrue);
    expect(DomesticTrackingService.detectCarrier('VTE123'), isNull);
  });
  testWidgets('customer sees compact waybills by recipient and trip and opens only selected details', (tester) async {
    tester.view.physicalSize = const Size(1000, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic> parcel(String id, {String voyage = '012', String route = 'sea',
        int year = 2026, String phone = '02012345678', bool masked = false}) {
      final statement = {'route': route, 'shipment_year': year, 'voyage': voyage, 'receipt_number': 'R-$id'};
      return {
        'id': id, 'group_key': 'statement:$id', 'statement': statement,
        'cargo': {...statement, 'box_number': 'BOX-$id'},
        'carrier_name': 'HAL', 'tracking_number': 'TRACK-$id',
        'receiver_name': masked ? 'Sa**' : 'Sample', 'receiver_phone': phone,
        'recipient_masked': masked, 'status': 'in_transit',
        'delivery_kind': 'province', 'service_kind': 'domestic',
        'origin': '', 'destination': '', 'events': [
          {'occurred_at': '2026-09-01T04:32:00Z', 'status': 'in_transit',
            'description': 'Scan $id', 'source': 'carrier', 'location': ''},
        ],
      };
    }

    final rows = [
      parcel('a'), {...parcel('b', voyage: '12', phone: '+856 20 1234 5678'), 'receiver_name': 'Sam ple'},
      parcel('voyage', voyage: '09'), parcel('route', route: 'air'),
      parcel('year', year: 2025), parcel('other', phone: '02087654321'),
      parcel('masked1', masked: true, phone: '020 **** 1234'),
      parcel('masked2', masked: true, phone: '020 **** 1234'),
      {...parcel('masked3', masked: true, phone: '020 **** 1234'),
        'group_key': 'statement:masked1', 'receiver_name': 'Lo**'},
      {...parcel('masked4', masked: true, phone: '020 **** 9876'),
        'group_key': 'statement:masked1'},
      {...parcel('photo'), 'is_reference_photo': true, 'photo_restricted': true},
    ];
    final requests = <String>[];
    await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
      language: AppLanguage.english,
      user: const AppUser(id: 'customer', role: UserRole.member),
      loadFilterBatches: () async => [],
      callApi: (action, body) async {
        requests.add(action);
        return {'parcels': rows, 'has_more': false};
      },
    )));
    await tester.pumpAndSettle();
    final search = find.text(domesticText(AppLanguage.english, 'search'));
    await tester.enterText(find.byType(TextField).first, 'R-a');
    await tester.tap(search);
    await tester.pumpAndSettle();

    Finder group(String id) => find.byKey(ValueKey('domestic-customer-group-$id'));
    Finder summary(String id) => find.byKey(ValueKey('domestic-summary-$id'));
    for (final id in ['a', 'voyage', 'route', 'year', 'other', 'masked1', 'masked2', 'masked3', 'masked4']) {
      expect(group(id), findsOneWidget);
    }
    expect(find.descendant(of: group('masked3'), matching: find.textContaining('Lo** · 020 **** 1234')), findsOneWidget);
    expect(find.descendant(of: group('masked4'), matching: find.textContaining('Sa** · 020 **** 9876')), findsOneWidget);
    for (final id in ['a', 'b', 'photo']) {
      expect(find.descendant(of: group('a'), matching: summary(id)), findsOneWidget);
    }
    expect(find.descendant(of: group('a'), matching: find.textContaining('Voyage 012')), findsOneWidget);
    expect(find.textContaining('BOX-a'), findsOneWidget);
    expect(find.textContaining('TRACK-b'), findsOneWidget);
    expect(find.text('Scan a'), findsNothing);
    expect(find.text('Scan b'), findsNothing);
    await tester.tap(summary('a'));
    await tester.pumpAndSettle();
    expect(find.text('Scan a'), findsOneWidget);
    expect(find.text('Scan b'), findsNothing);
    await tester.tap(summary('photo'));
    await tester.pumpAndSettle();
    expect(find.text(domesticText(AppLanguage.english, 'restricted')), findsOneWidget);
    await tester.tap(summary('a'));
    await tester.pumpAndSettle();
    expect(find.text('Scan a'), findsNothing);
    expect(requests, ['statement_lookup']);
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(find.text(domesticText(AppLanguage.english, 'restricted')), findsNothing);
    expect(requests, ['statement_lookup', 'statement_lookup']);
    expect(tester.takeException(), isNull);
  });
  testWidgets('same-account role or view changes discard previous rows and late responses', (tester) async {
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<Map<String, dynamic>>();
    Map<String, dynamic> row(String n) => {
      'carrier_name': 'HAL', 'tracking_number': n, 'delivery_kind': 'province',
      'service_kind': 'domestic', 'status': 'in_transit', 'origin': '', 'destination': '',
      'recipient_masked': true, 'events': [
        {'occurred_at': '2026-09-01T04:32:00Z', 'status': 'in_transit',
          'description': 'Scan $n', 'source': 'carrier', 'location': ''},
      ],
    };
    Future<void> view(UserRole role, {bool manage = false}) async {
      await tester.pumpWidget(MaterialApp(home: DomesticTrackingScreen(
        language: AppLanguage.english, user: AppUser(id: 'same-user', role: role), manage: manage,
        loadFilterBatches: () async => [],
        callApi: (action, body) async => role == UserRole.admin
            ? await pending.future : {'parcels': [row('Public-one'), row('Public-two')]},
      )));
      await tester.pump();
    }
    await view(UserRole.admin);
    await tester.enterText(find.byType(TextField).first, 'Private receipt');
    await tester.tap(find.text(domesticText(AppLanguage.english, 'search')));
    await tester.pump();
    await view(UserRole.member);
    pending.complete({'parcels': [row('Prior-role')]});
    await tester.pumpAndSettle();
    expect(find.textContaining('Prior-role'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Receipt');
    await tester.tap(find.text(domesticText(AppLanguage.english, 'search')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HAL · Public-one'));
    await tester.pumpAndSettle();
    expect(find.text('Scan Public-one'), findsOneWidget);
    expect(find.text('Scan Public-two'), findsNothing);
    await view(UserRole.member, manage: true);
    expect(find.textContaining('Public-one'), findsNothing);
    expect(find.textContaining('Public-two'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('customer search begins with a statement and transport filters, without carrier names', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DomesticTrackingScreen(
      language: AppLanguage.korean, user: AppUser(id: 'test', role: UserRole.member))));
    await tester.pump();
    expect(find.text('명세서 번호 / 화물번호'), findsOneWidget);
    expect(find.text('운송경로'), findsOneWidget);
    expect(find.textContaining('HAL'), findsNothing);
    expect(find.textContaining('ANS'), findsNothing);
    expect(find.textContaining('Mixay'), findsNothing);
    expect(find.textContaining('J&T'), findsNothing);
    expect(find.text('송장 등록'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  test('Laos display crosses midnight independent of device timezone', () {
    expect(
      DomesticTrackingService.laoDate('2026-09-08T20:18:39Z'),
      '2026-09-09 03:18',
    );
    expect(DomesticTrackingService.laoDate(null), '—');
    expect(domesticText(AppLanguage.korean, 'ready_for_pickup'), '도착 · 수령 대기');
    expect(domesticText(AppLanguage.korean, 'delivered'), '배송 완료');
  });
  testWidgets('logged out users see the sign-in explanation without querying', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DomesticTrackingScreen(language: AppLanguage.korean),
      ),
    );
    expect(find.text('로그인 후 조회할 수 있습니다.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

