import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lkgroup_app/core/app_language.dart';
import 'package:lkgroup_app/core/measurement_input.dart';
import 'package:lkgroup_app/widgets/cargo_measurement_progress.dart';
import 'package:lkgroup_app/widgets/measurement_warning.dart';
void main(){
 final measured = <String, dynamic>{
   'id': 42, 'quantity': '3', 'weight_kg': 0.5,
   'length_cm': 12, 'width_cm': '14', 'height_cm': 20,
 };
 test('box tally counts quantities and selections in the current results only', () {
   final rows = <Map<String, dynamic>>[
     measured, {'id': 43, 'quantity': 2}, {'id': 44},
     {'id': 45, 'quantity': 0}, {'id': 46, 'quantity': -2},
   ];
   expect(CargoMeasurementProgress.count(rows, {'42', '44', '45', '46', '999'}),
       (selected: 4, complete: 3, total: 6));
   expect(CargoMeasurementProgress.count(rows.take(1), {'43'}),
       (selected: 0, complete: 3, total: 3));
   expect(CargoMeasurementProgress.count([], {'42'}),
       (selected: 0, complete: 0, total: 0));
 });
 test('every saved dimension and weight must be finite and positive for completion', () {
   for (final key in MeasurementInput.fields) {
     for (final bad in [null, '', ' ', 'bad', 0, -1, 'Infinity', double.nan]) {
       final row = {...measured, key: bad};
       expect(CargoMeasurementProgress.count([row], {'42'}).complete, 0);
       final marker = CargoMeasurementProgress.marker(row, AppLanguage.english);
       expect(marker, isA<Tooltip>());
     }
   }
   expect(CargoMeasurementProgress.marker(measured, AppLanguage.korean), isNull);
   final marker = CargoMeasurementProgress.marker(
       {...measured, 'width_cm': 0, 'height_cm': null}, AppLanguage.korean);
   expect((marker as Tooltip).message, '너비 · 높이');
 });
 testWidgets('box progress wraps, updates and never marks an empty search complete', (tester) async {
   Future<void> show(List<Map<String, dynamic>> rows, AppLanguage language) =>
       tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
         width: 188,
         child: CargoMeasurementProgress(rows: rows, selectedIds: const {'42'}, language: language),
       ))));
   await show([measured, {'id': 43, 'quantity': 2}], AppLanguage.korean);
   for (final label in ['선택 3', '입력 완료 3', '검색 5박스', '미완료 2']) {
     expect(find.text(label), findsOneWidget);
   }
   await show([measured], AppLanguage.korean);
   expect(find.text('모두 완료'), findsOneWidget);
   await show([], AppLanguage.korean);
   expect(find.text('모두 완료'), findsNothing);
   expect(find.text('검색 0박스'), findsOneWidget);
   await show([measured], AppLanguage.english);
   expect(find.text('All complete'), findsOneWidget);
   await show([measured], AppLanguage.lao);
   expect(find.text('ຄົບແລ້ວ'), findsOneWidget);
   expect(tester.takeException(), isNull);
 });
 testWidgets('pending toggle keeps the original search and returns after the last completion', (tester) async {
   final rows = <Map<String, dynamic>>[
     measured, {...measured, 'id': 43, 'quantity': 2, 'height_cm': 0},
     {'id': 44, 'quantity': 0},
   ];
   var pendingOnly = false;
   final selected = {'42', '43'};
   final pending = CargoMeasurementProgress.isPending;
   expect(rows.where(pending).single['id'], 43);
   await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
     builder: (context, refresh) {
       final visible = pendingOnly ? rows.where(pending) : rows;
       return Column(children: [
         CargoMeasurementProgress(
           rows: rows, selectedIds: selected, language: AppLanguage.korean,
           pendingOnly: pendingOnly,
           onToggle: () => refresh(() {
             pendingOnly = !pendingOnly;
             if (pendingOnly) selected.retainAll(rows.where(pending).map((r) => '${r['id']}'));
           }),
         ),
         for (final row in visible)
           TextButton(
             child: Text('box ${row['id']}'),
             onPressed: () => refresh(() {
               row['height_cm'] = 10;
               selected.remove('${row['id']}');
             }),
           ),
       ]);
     },
   ))));
   await tester.tap(find.text('미완료 2'));
   await tester.pumpAndSettle();
   expect(find.text('선택 2'), findsOneWidget);
   expect(find.text('검색 5박스'), findsOneWidget);
   expect(find.text('입력 완료 3'), findsOneWidget);
   expect(find.text('box 42'), findsNothing);
   expect(find.text('box 44'), findsNothing);
   await tester.tap(find.text('미완료 2 · 전체 보기'));
   await tester.pumpAndSettle();
   expect(find.text('box 42'), findsOneWidget);
   await tester.tap(find.text('미완료 2'));
   await tester.pumpAndSettle();
   await tester.tap(find.text('box 43'));
   await tester.pumpAndSettle();
   expect(find.text('box 43'), findsNothing);
   expect(find.text('모두 완료'), findsOneWidget);
   expect(find.text('입력 완료 5'), findsOneWidget);
   await tester.tap(find.text('미완료 0 · 전체 보기'));
   await tester.pumpAndSettle();
   expect(find.text('box 42'), findsOneWidget);
   expect(find.text('box 43'), findsOneWidget);
   expect(find.text('box 44'), findsOneWidget);
   expect(tester.takeException(), isNull);
 });
 testWidgets('editor retains input on a conflict and returns only confirmed changes', (tester) async {
   final source = {...measured, 'height_cm':null, 'box_number':'S001'};
   var calls = 0;
   Map<String, dynamic>? result;
   await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
     TextButton(
       child: const Text('edit'),
       onPressed: () async {
         result = await showDialog<Map<String, dynamic>>(
           context: context,
           builder: (_) => CargoMeasurementEditor(
             item: source, language: AppLanguage.korean, label: (s) => s,
             save: (row, changes) async {
               calls++;
               if (calls == 1) throw StateError('MEASUREMENT_CONFLICT');
               return {'id': row['id'], ...changes};
             },
           ),
         );
       },
     ),
   ))));
   await tester.tap(find.text('edit'));
   await tester.pumpAndSettle();
   final height = find.byType(TextField).last;
   await tester.enterText(height, '18.5');
   await tester.pumpAndSettle();
   await tester.tap(find.text('저장'));
   await tester.pumpAndSettle();
   expect(result, isNull);
   expect(source['height_cm'], isNull);
   expect(find.textContaining('화물 정보가 변경되어'), findsOneWidget);
   expect(tester.widget<TextField>(height).controller!.text, '18.5');
   await tester.tap(find.text('저장'));
   await tester.pumpAndSettle();
   expect(calls, 2);
   expect(result?['id'], 42);
   expect(result?['height_cm'], 18.5);
   expect(result?['weight_kg'], 0.5);
   expect(CargoMeasurementProgress.isPending(result!), isFalse);
   expect(tester.takeException(), isNull);
 });
 test('unrelated edits preserve legacy incomplete measurements',(){
   final original={'weight_kg':5,'length_cm':null,'width_cm':null,'height_cm':null};
   expect(MeasurementInput.validEdit({'weight_kg':'5.0','length_cm':'','width_cm':'','height_cm':''},original),true);
   expect(MeasurementInput.validEdit({'weight_kg':'6','length_cm':'','width_cm':'','height_cm':''},original),false);
   expect(MeasurementInput.validEdit({'weight_kg':'bad','length_cm':'','width_cm':'','height_cm':''},original),false);
   expect(MeasurementInput.validEdit({for(final k in MeasurementInput.fields) k:''},original),true);
   expect(MeasurementInput.validEdit({for(final k in MeasurementInput.fields) k:'2'},original),true);
 });
 test('blank is optional; every partial combination is rejected',(){
  expect(MeasurementInput.valid({}),true);
  for(var mask=1;mask<15;mask++){
   final values={for(var i=0;i<4;i++) MeasurementInput.fields[i]: mask&(1<<i)!=0?'12':''};
   expect(MeasurementInput.valid(values),false,reason:'mask $mask');
  }
  expect(MeasurementInput.valid({for(final k in MeasurementInput.fields) k:0}),true);
  for(final bad in ['-1','abc','NaN','Infinity']){
   expect(MeasurementInput.valid({for(final k in MeasurementInput.fields) k:1,'weight_kg':bad}),false);
  }
 });
 testWidgets('warning follows typing and clearing all four values',(tester)async{
  final c=List.generate(4,(_)=>TextEditingController());
  await tester.pumpWidget(MaterialApp(home:Scaffold(body:MeasurementWarning(weight:c[0],length:c[1],width:c[2],height:c[3],language:AppLanguage.korean))));
  expect(find.text(MeasurementInput.message()),findsNothing);
  c[0].text='1';await tester.pump();expect(find.text(MeasurementInput.message()),findsOneWidget);
  for(final x in c)x.text='2';await tester.pump();expect(find.text(MeasurementInput.message()),findsNothing);
  for(final x in c)x.clear();await tester.pump();expect(find.text(MeasurementInput.message()),findsNothing);
  await tester.pumpWidget(const SizedBox());for(final x in c)x.dispose();
 });
}
