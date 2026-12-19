import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:lkgroup_app/services/shipment_service.dart';
import 'package:lkgroup_app/services/automation_workbook_rules.dart';
import 'package:lkgroup_app/services/excel_base_preview.dart';
import 'package:lkgroup_app/services/excel_import_service.dart';

Uint8List workbook(List<List<String>> rows) {
  final archive = Archive();
  void add(String path,String text) { final bytes=utf8.encode(text); archive.addFile(ArchiveFile(path,bytes.length,bytes)); }
  add('xl/workbook.xml','<workbook><sheets><sheet name="물품 입고 내역" r:id="rId1"/></sheets></workbook>');
  add('xl/_rels/workbook.xml.rels','<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>');
  final all=[['No.','송장번호','수령인','전화번호','수량','중량'],...rows];
  add('xl/worksheets/sheet1.xml','<worksheet><sheetData>${all.asMap().entries.map((r)=>'<row r="${r.key+1}">${r.value.asMap().entries.map((c)=>'<c r="${String.fromCharCode(65+c.key)}${r.key+1}" t="inlineStr"><is><t>${c.value}</t></is></c>').join()}</row>').join()}</sheetData></worksheet>');
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls=<http.Request>[];
  var failApply=false;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url:'https://company-search.invalid',publishableKey:'test-key',
      authOptions:const FlutterAuthClientOptions(autoRefreshToken:false),httpClient:MockClient((request) async {
        calls.add(request);
        if (request.url.path.endsWith('admin_preview_excel_base_rules')) {
          return http.Response(jsonEncode({
            'preview_token': failApply ? 'current' : 'reviewed',
            'errors': [], 'warnings': [], 'changes': [],
          }), 200, request: request, headers: {'content-type': 'application/json'});
        }
        if (request.url.path.endsWith('admin_apply_excel_base_rules')) {
          return http.Response(jsonEncode(failApply
              ? {'message': 'BASE_PREVIEW_STALE', 'code': 'P0001'} : {'saved': true}),
              failApply ? 400 : 200, request: request, headers: {'content-type': 'application/json'});
        }
        final preview=request.url.path.endsWith('admin_preview_shipment_excel_sync');
        return http.Response(jsonEncode(preview?{'preview_token':'reviewed','removed_rows':3}:failApply?{'message':'statement timeout','code':'57014'}:{'updated_rows':50,'removed_rows':3,'restored_rows':1}),
          !preview&&failApply?400:200,request:request,headers:{'content-type':'application/json'});
      }));
  });
  tearDownAll(() async => Supabase.instance.dispose());
  setUp(() { calls.clear();failApply=false; });
  final rows=List.generate(50,(i)=><String,dynamic>{'route':'Test','shipment_year':2026,'voyage':'09','box_number':'S$i','invoice_number':'I$i','consignee_name':'Name','consignee_phone':'123','quantity':1});
  test('complete snapshot preview and apply share every row and token',() async {
    final summary=await ShipmentService.instance.synchronizeExcelRows(rows);
    expect(calls.length,2);
    final preview=jsonDecode(calls[0].body) as Map, apply=jsonDecode(calls[1].body) as Map;
    expect(calls[1].url.path,endsWith('admin_apply_shipment_excel_sync'));
    expect(apply['p_preview_token'],'reviewed');expect(apply['p_rows'],preview['p_rows']);expect((apply['p_rows'] as List).length,50);
    expect(summary.updatedRows,50);expect(summary.removedRows,3);expect(summary.restoredRows,1);
  });
  test('timeout does not fall back to partial chunks',() async {
    failApply=true;
    await expectLater(ShipmentService.instance.synchronizeExcelRows(rows),throwsA(isA<PostgrestException>()));
    expect(calls.length,2);
  });
  test('empty snapshots cannot call server',() async {
    await expectLater(ShipmentService.instance.synchronizeExcelRows([]),throwsStateError);expect(calls,isEmpty);
  });
  test('one Excel record matching two stored records identifies both without exposing phone', () {
    final preview = ExcelBasePreview.parse({
      'preview_token': 'reviewed',
      'errors': [
        {
          'section': 'deliveries', 'code': 'db_duplicate',
          'input': {'source_sheet': '지방배송', 'source_row': 54,
            'original_source_no': 9, 'customer_name': 'QA', 'phone_display': '000-000-1234'},
          'matches': [{'source_no': 20}, {'source_no': 44}],
        },
      ],
      'warnings': [], 'changes': [],
    });
    final text = preview.errors.single;
    expect(text, contains('엑셀 · 지방배송 · 54행 · No. 9 · QA · ****1234'));
    expect(text, isNot(contains('000-000')));
    expect(text, contains('서버 · No. 20'));
    expect(text, contains('서버 · No. 44'));
    expect(preview.approvedBy(preview), isFalse);
  });
  test('BASE changes require a matching approval and complete response', () {
    ExcelBasePreview preview(String next) => ExcelBasePreview.parse({
      'preview_token': 'reviewed',
      'errors': [], 'warnings': [],
      'changes': [{
        'section': 'shares', 'code': 'modified',
        'fields': {'content': {'before': 'A', 'after': next}},
      }],
    });
    expect(preview('B').changes.single, contains('내용 · A → B'));
    expect(preview('B').approvedBy(null), isFalse);
    expect(preview('B').approvedBy(preview('B')), isTrue);
    expect(preview('C').approvedBy(preview('B')), isFalse);
    expect(() => ExcelBasePreview.parse({'errors': []}), throwsFormatException);
    expect(() => ExcelBasePreview.parse({'errors': [], 'warnings': [],
      'changes': [], 'preview_token': '  '}), throwsFormatException);
  });
  test('BASE keeps prepaid and ordinary rows plus named empty addresses, ignores reserved rows', () {
    final sheet = {
      '지방배송': [
        ['No', 'Name', 'Pay in advance', 'Receiver', 'Tel', 'Local company', 'Destination Address'],
        ['1', 'QA', '', '', '1234', 'X', 'A'],
        ['2', 'QA', '선결제', '', '1234', 'X', 'B'],
        ['3', 'QA clear', '', '', '0000', '', ''],
        ['4', '', '', '', '', '', ''],
        ['', '', '', '', '', '', '', '', 'helper'],
      ],
    };
    final rows = AutomationWorkbookRules.deliveries(sheet, 'kr_la_sea', forBase: true)!;
    expect(rows.map((r) => r['paid_by']), ['', '선결제', '']);
    expect(rows.last['source_sheet'], '지방배송');
    expect(rows.last['source_no'], 3);
    expect(rows.last['source_row'], 4);
    expect(rows.last['destination_address'], '');
    expect(AutomationWorkbookRules.deliveries(sheet, 'kr_la_sea')!.length, 2);
    sheet['지방배송']!.add(['', 'Missing number']);
    expect(() => AutomationWorkbookRules.deliveries(sheet, 'kr_la_sea', forBase: true),
        throwsA(isA<StateError>().having((e) => e.message, 'number', contains('A7'))));
    expect(() => AutomationWorkbookRules.deliveries({
      '시내배송': [['No', 'Name', '', '', 'Tel', 'Local company']],
    }, 'kr_la_sea', forBase: true), throwsStateError);
  });
  test('clears and missing BASE rows distinguish Excel from stored sources', () {
    final preview = ExcelBasePreview.parse({
      'preview_token': 'reviewed', 'errors': [], 'warnings': [],
      'changes': [
        {'section': 'deliveries', 'code': 'cleared',
          'input': {'source_row': 9, 'source_no': 2},
          'matches': [{'source_no': 2, 'destination_address': 'A'}]},
        {'section': 'deliveries', 'code': 'removed',
          'input': {'from_db': true, 'source_no': 3}},
      ],
    });
    expect(preview.deletions, 2);
    expect(preview.changes.first, contains('엑셀 · 9행 · No. 2'));
    expect(preview.changes.first, contains('서버 · No. 2 · A'));
    expect(preview.changes.last, contains('서버 · No. 3'));
  });
  test('BASE applies only the reviewed token with identical rules and refreshes stale reviews', () async {
    final rules = {'deliveries': [{'source_no': 4, 'source_row': 13, 'customer_name': 'QA'}]};
    Future<ExcelBasePreview?> run([ExcelBasePreview? approved]) =>
        ExcelImportService.previewOrApplyBase(
          routeKey: 'kr_la_sea', year: 2026, fileName: 'KR_LA_SEA_2026_V00.xlsx',
          rules: rules, approvedPreview: approved);
    final first = await run();
    expect(calls.single.url.path, endsWith('admin_preview_excel_base_rules'));
    expect(await run(first), isNull);
    expect(calls[1].url.path, endsWith('admin_apply_excel_base_rules'));
    final params = jsonDecode(calls[1].body) as Map;
    expect(params['p_rules'], jsonDecode(calls.first.body)['p_rules']);
    expect(params['p_preview_token'], 'reviewed');
    failApply = true;
    final current = await run(first);
    expect(current?.previewToken, 'current');
    expect(current!.approvedBy(first), isFalse);
    expect(calls.length, 4);
    expect(calls.last.url.path, endsWith('admin_preview_excel_base_rules'));
  });
  test('Remark positions include blanks and multiple selected addresses identify both cells', () {
    final rules = AutomationWorkbookRules.shares({
      '명세서 선공유': [['No', 'Name', 'Tel'], [], ['1', 'QA', '1234']],
    }, includeLocations: true)!;
    expect(rules.single['source_row'], 3);
    expect(rules.single['source_sheet'], '명세서 선공유');
    expect(() => AutomationWorkbookRules.deliveries({
      '시내배송': [
        ['No', 'Name'],
        ['1', 'QA', '', '', '', '', 'A', '사용'],
        ['', '', '', '', '', '', 'B', '사용'],
      ],
    }, 'kr_la_sea'), throwsA(isA<StateError>().having(
      (error) => error.message, 'marked cells', contains('H2, H3'))));
  });
  test('duplicate cargo errors show both physical row numbers before writes', () async {
    final bytes = workbook([
      ['S1','I1','QA','123','1','5'], ['s1','I2','QA','123','1','5'],
    ]);
    await expectLater(ExcelImportService.instance.importBytes(bytes, fileName:'KR_LA_SEA_2026_V09.xlsx'),
        throwsA(isA<FormatException>().having((error) => error.message, 'rows', contains('2, 3행'))));
    expect(calls, isEmpty);
  });
  test('bad and duplicate workbook rows fail before database or rule writes',() async {
    for(final data in <List<List<String>>>[
      [['S1','I1','Name','123','1','5'],['s1','I2','Name','123','1','5']],
      [['','I1','Name','123','1','5']],
      [['S1','I1','Name','123','oops','5']],
      [],
    ]) {
      await expectLater(ExcelImportService.instance.importBytes(workbook(data),fileName:'KR_LA_SEA_2026_V09.xlsx'),throwsFormatException);
    }
    expect(calls,isEmpty);
  });
}
