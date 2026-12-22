import '../core/route_catalog.dart';
import '../core/operational_localizations.dart';
import '../core/app_language.dart';
import 'package:flutter/material.dart';
import '../widgets/delivery_match_candidate.dart';
import '../services/excel_export_service.dart';
import '../services/supabase_service.dart';
import 'delivery_review_history_screen.dart';

class ExcelStatementControlsScreen extends StatefulWidget {
  const ExcelStatementControlsScreen({super.key, this.language = AppLanguage.korean, required this.batch});
  final ExcelExportBatch batch;
  final AppLanguage language;
  @override
  State<ExcelStatementControlsScreen> createState() => _ExcelStatementControlsState();
}

class _ExcelStatementControlsState extends State<ExcelStatementControlsScreen> {
  String _l(String value) => OperationalLocalizations.text(widget.language, value);
  String _routeText(String value) => RouteCatalog.localizedLabel(value, widget.language);

  Map<String, dynamic>? _data;
  String _query = '', _error = '';
  bool _busy = false;
  int _loadId = 0;
  final Set<String> _selected = {};
  Map<String, dynamic> get _params => {'p_route': widget.batch.routeLabel, 'p_year': widget.batch.year, 'p_voyage': widget.batch.voyage};
  List<Map<String, dynamic>> rows(dynamic value) => (value as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  bool matches(Map<String, dynamic> row) {
    String key(String value) => value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final query = key(_query);
    if (query.isEmpty) return true;
    // Filter the review as a whole so alternative payers remain visible.
    return [
      row['name'], row['phone'], row['receipt_number'],
      ...(row['receipt_numbers'] as List? ?? []),
      ...(row['customer_codes'] as List? ?? []),
      for (final candidate in rows(row['candidates'])) ...[
        candidate['name'], candidate['receiver'],
        ...(candidate['customer_codes'] as List? ?? []),
      ],
    ].whereType<String>().any((value) => key(value).contains(query));
  }
  String get _incomingLabel => switch (widget.language) {
    AppLanguage.korean => '입고 고객 ID',
    AppLanguage.english => 'Incoming customer ID',
    AppLanguage.lao => 'ລະຫັດລູກຄ້າຂາເຂົ້າ',
  };
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final loadId = ++_loadId;
    try {
      final result = await SupabaseService.client.rpc('admin_excel_statement_controls', params: _params);
      if (mounted && loadId == _loadId) setState(() { _data = Map<String, dynamic>.from(result as Map); _error = ''; _selected.removeWhere((n) => !rows(_data!['receipts']).any((r) => r['receipt_number'] == n)); });
    } catch (e) { if (mounted && loadId == _loadId) setState(() => _error = '$e'); }
  }
  Future<void> _history() async {
    final client = SupabaseService.client;
    final owner = client.auth.currentUser?.id;
    if (_busy || owner == null) return;
    final params = _params;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      DeliveryReviewHistoryScreen(
        language: widget.language,
        scope: '${_routeText(widget.batch.routeLabel)} · ${widget.batch.year} · V${widget.batch.voyage}',
        request: (method, fields) async {
          if (client.auth.currentUser?.id != owner) throw StateError('Session changed');
          final result = await client.rpc(method, params: {...params, ...fields});
          if (client.auth.currentUser?.id != owner) throw StateError('Session changed');
          return result;
        },
      ),
    ));
    if (mounted && client.auth.currentUser?.id == owner) await _load();
  }
  Future<void> _act(String name, Map<String, dynamic> params) async {
    if (_busy) return;
    setState(() => _busy = true);
    try { await SupabaseService.client.rpc(name, params: params); await _load(); }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'))); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _manual(Map<String, dynamic> r) async {
    final controller = TextEditingController(text: '${r['receipt_number']}');
    final number = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(_l('명세서 번호 수동 지정')),
      content: TextField(controller: controller, autofocus: true, decoration: InputDecoration(labelText: _l('명세서 번호'))),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(_l('취소'))), FilledButton(onPressed: () => Navigator.pop(context, controller.text.trim()), child: Text(_l('저장')))],
    ));
    // A dialog may retain its text field during its closing animation.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    controller.dispose();
    if (number != null && mounted) await _act('admin_set_statement_control', {..._params, 'p_receipt': r['receipt_number'], 'p_number': number, 'p_manual': true});
  }
  @override
  Widget build(BuildContext context) {
    final receipts = rows(_data?['receipts']).where(matches).toList();
    final reviews = rows(_data?['delivery_reviews']).where(matches).toList();
    final legacy = _data?['numbering_mode'] == 'legacy';
    final canEdit = _data?['can_edit'] == true && !_busy;
    return Scaffold(
      appBar: AppBar(title: Text(_l('배송 확인 · 명세서 번호')), actions: [TextButton(onPressed: _busy ? null : _load, child: Text(_l('새로고침')))]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          Text('${_routeText(widget.batch.routeLabel)} · ${widget.batch.year} · V${widget.batch.voyage}'),
          if (legacy) Text(_l('기존 발행 번호 유지 · 고객 ID는 별도 표시'), style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
            Text(_l('배송 매칭 확인 필요 ${_data?['review_count'] ?? 0}건'), style: TextStyle(color: (_data?['review_count'] ?? 0) > 0 ? Colors.deepOrange : null, fontWeight: FontWeight.bold)),
            if (_data != null && (int.tryParse(widget.batch.voyage) ?? 0) > 0)
              TextButton.icon(
                onPressed: _busy ? null : _history,
                icon: const Icon(Icons.history),
                label: Text(DeliveryReviewHistoryScreen.title(widget.language)),
              ),
          ]),
          Text(_l('이름·전화번호 중 하나만 비슷하면 직접 확인합니다. 인쇄 전 번호를 잠그면 재연산에도 해당 번호가 유지됩니다.')),
          TextField(decoration: InputDecoration(labelText: _l('고객명 · 고객 ID · 명세서 번호')), onChanged: (q) => setState(() => _query = q)),
          if (_data?['can_edit'] == true) Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Checkbox(value: receipts.isNotEmpty && receipts.every((r) => _selected.contains('${r['receipt_number']}')), onChanged: !canEdit ? null : (v) => setState(() { for (final r in receipts) { v == true ? _selected.add('${r['receipt_number']}') : _selected.remove('${r['receipt_number']}'); } })),
            Text(_l('표시된 명세서 전체 선택')),
            TextButton(onPressed: !canEdit || _selected.isEmpty ? null : () => _act('admin_set_statement_controls', {..._params, 'p_receipts': _selected.toList(), 'p_locked': true}), child: Text(_l('선택 번호 잠금'))),
            TextButton(onPressed: !canEdit || _selected.isEmpty ? null : () => _act('admin_set_statement_controls', {..._params, 'p_receipts': _selected.toList(), 'p_locked': false}), child: Text(_l('선택 잠금 해제'))),
          ]),
          if (_busy) const LinearProgressIndicator(),
          if (_error.isNotEmpty) Text(_l(_error)),
        ])),
        Expanded(child: _data == null && _error.isEmpty ? const Center(child: CircularProgressIndicator()) : ListView(padding: const EdgeInsets.all(12), children: [
          for (final r in reviews) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_l('배송 확인 필요 · ${r['name']}'), style: const TextStyle(fontWeight: FontWeight.bold)),
            Text([
              if ((r['customer_codes'] as List? ?? []).isNotEmpty)
                '$_incomingLabel ${(r['customer_codes'] as List).join(', ')}',
              ...(r['receipt_numbers'] as List? ?? []),
              r['phone'],
            ].whereType<String>().where((s) => s.isNotEmpty).join(' · ')),
            for (final c in rows(r['candidates'])) ...[
              const Divider(),
              DeliveryMatchCandidate(language: widget.language, candidate: c),
              if (_data?['can_edit'] == true) Wrap(children: [
                for (final approved in [true, false]) TextButton(onPressed: !canEdit ? null : () => _act('admin_review_excel_delivery_match_scoped', {'p_year': widget.batch.year, 'p_voyage': widget.batch.voyage, 'p_route_key': _data!['route_key'], 'p_name': r['name'], 'p_phone': r['phone'], 'p_profile_id': c['id'], 'p_fingerprint': c['fingerprint'], 'p_approved': approved}), child: Text(_l(approved ? '이 배송지로 확인' : '다른 고객 / 제외'))),
              ]),
            ],
          ]))),
          for (final r in receipts) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CheckboxListTile(contentPadding: EdgeInsets.zero, title: Text('${r['receipt_number']} · ${_l(r['locked'] == true ? '번호 잠금' : r['manual'] == true ? '수동 지정' : legacy ? '기존 발행 번호' : '자동 번호')}'), value: _selected.contains('${r['receipt_number']}'), onChanged: !canEdit ? null : (v) => setState(() { v == true ? _selected.add('${r['receipt_number']}') : _selected.remove('${r['receipt_number']}'); })),
            Text('${r['name']} · ${(r['customer_codes'] as List? ?? []).join(', ')}'), Text(_l('${r['phone']} · 화물 ${r['rows']}건')),
            if (_data?['can_edit'] == true) Wrap(children: [
              TextButton(onPressed: !canEdit || r['locked'] == true || r['data_locked'] == true ? null : () => _manual(r), child: Text(_l('수동 번호 지정'))),
              TextButton(onPressed: !canEdit ? null : () => _act('admin_set_statement_control', {..._params, 'p_receipt': r['receipt_number'], 'p_locked': r['locked'] != true}), child: Text(_l(r['locked'] == true ? '번호 잠금 해제' : '번호 잠금'))),
              TextButton(onPressed: !canEdit || r['locked'] == true || r['data_locked'] == true || r['suggested_number'] == null ? null : () => _act('admin_set_statement_control', {..._params, 'p_receipt': r['receipt_number'], 'p_manual': false}), child: Text(_l(legacy ? '기존 발행 번호 유지' : '고객 ID 자동 번호 (${r['suggested_number'] ?? '연결 확인 필요'})'))),
            ]),
          ]))),
        ])),
      ]),
    );
  }
}
