import 'package:flutter/material.dart';
import 'customer_registry_bulk_editor.dart';
import 'customer_registry_auto_merge.dart';
import 'customer_registry_excel.dart';
import 'customer_shipment_link_screen.dart';
import '../services/supabase_service.dart';
import '../core/app_language.dart';
import '../core/waybill_intake_text.dart';
import '../services/domestic_tracking_service.dart';
import '../services/waybill_intake_service.dart';

typedef CustomerRow = Map<String, dynamic>;
List<CustomerRow> _maps(dynamic value) => (value as List? ?? []).map((v) => CustomerRow.from(v as Map)).toList();

class CustomerRegistryScreen extends StatefulWidget {
  const CustomerRegistryScreen({super.key, this.language = AppLanguage.korean, this.mismatchesOnly = false, this.callApi, this.excelFiles = const RegistryExcelFiles()});
  final AppLanguage language;
  final bool mismatchesOnly;
  final Future<CustomerRow> Function(String, CustomerRow)? callApi;
  final RegistryExcelFiles excelFiles;
  @override
  State<CustomerRegistryScreen> createState() => _CustomerRegistryScreenState();
}
class _CustomerRegistryScreenState extends State<CustomerRegistryScreen> {
  final _search = TextEditingController();
  final _listScroll = ScrollController();
  List<CustomerRow> _rows = [];
  List<CustomerRow>? _bulkRows;
  bool _bulkMerge = false;
  int _bulkVersion = 0;
  CustomerRow _summary = {};
  final Map<String, CustomerRow> _selected = {};
  Future<CustomerRow> _call(String action, CustomerRow body) => widget.callApi?.call(action, body) ?? WaybillIntakeService.call(action, body);
  bool _busy = false, _conflicts = false, _mismatches = false, _more = false, _linkOpen = false;
  bool _registryLoaded = false;
  int _page = 0, _total = 0;
  String? _message, _owner;
  String t(String k) => intakeText(widget.language, k);
  bool get valid => mounted && DomesticTrackingService.currentUserId == _owner;
  @override
  void initState() { super.initState(); _owner = DomesticTrackingService.currentUserId; _mismatches = widget.mismatchesOnly; _load(); }
  @override
  void dispose() { _search.dispose(); _listScroll.dispose(); super.dispose(); }
  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _registryLoaded = false; });
    try {
      final r = await _call('customers_list', {'page': _page, 'query': _search.text, 'conflicts_only': _conflicts, 'mismatches_only': _mismatches});
      if (valid) setState(() { _rows = _maps(r['customers']); _more = r['has_more'] == true; _total = (r['total'] as num).toInt(); _summary = CustomerRow.from(r['summary'] as Map? ?? {}); _message = null; _registryLoaded = true; });
    } catch (e) { if (valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'error')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  void _quickSearch(String value) {
    if (_busy || value.trim().isEmpty) return;
    _search.text = value.trim(); _page = 0; _conflicts = false; _mismatches = false;
    if (_listScroll.hasClients) _listScroll.jumpTo(0);
    _load();
  }
  Future<void> _edit(CustomerRow c) async {
    final number = TextEditingController(text: '${c['customer_no']}'), name = TextEditingController(text: '${c['name']}'), phone = TextEditingController(text: '${c['phone']}'), reason = TextEditingController();
    bool saving = false; String? message;
    await showDialog<void>(context: context, barrierDismissible: false, builder: (dialogContext) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: Text(t('customers')), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: number, enabled: !saving, readOnly: [1,2].contains(c['customer_no']), keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'ID')),
        TextField(controller: name, enabled: !saving, maxLength: 160, decoration: InputDecoration(labelText: t('receiver'))),
        TextField(controller: phone, enabled: !saving, maxLength: 160, decoration: InputDecoration(labelText: t('phone'))),
        TextField(controller: reason, enabled: !saving, maxLength: 500, decoration: InputDecoration(labelText: t('reason'))),
        if (message != null) Text(message!),
      ])), actions: [TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: Text(t('close'))), FilledButton(onPressed: saving ? null : () async {
        final n = int.tryParse(number.text);
        if (n == null || n <= 0 || n >= 1000000000 || name.text.trim().isEmpty) { update(() => message = t('error')); return; }
        update(() => saving = true);
        try {
          await _call('customers_update', {'id': c['id'], 'updated_at': c['updated_at'], 'customer_no': n, 'name': name.text, 'phone': phone.text, 'reason': reason.text});
          if (dialogContext.mounted) Navigator.pop(dialogContext);
          if (valid) await _load();
        } catch (e) { if (dialogContext.mounted) update(() => message = t(e is DomesticTrackingException ? e.code : 'error')); }
        finally { if (dialogContext.mounted) update(() => saving = false); }
      }, child: Text(t('save')))],
    )));
    number.dispose(); name.dispose(); phone.dispose(); reason.dispose();
  }
  void _select(CustomerRow c, bool value) {
    setState(() {
      if (!value) { _selected.remove(c['id']); }
      else if (_selected.length < 100) { _selected['${c['id']}'] = Map.of(c); }
      else { _message = t('bulkHelp'); }
    });
  }
  void _bulk(bool merge) {
    if (_busy || _selected.isEmpty) return;
    setState(() { _bulkRows = _selected.values.map((r) => Map<String, dynamic>.of(r)).toList(); _bulkMerge = merge; _bulkVersion++; });
  }
  Future<void> _finishBulk(bool saved) async {
    if (!valid) return;
    setState(() { _bulkRows = null; _busy = false; if (saved) _selected.clear(); });
    if (saved) {
      await _load();
      if (valid) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('bulkSaved'))));
    }
  }
  void _filter(bool duplicates, bool mismatches) { if (_busy) return; setState(() { _conflicts = duplicates; _mismatches = mismatches; _page = 0; }); _load(); }
  Future<void> _detail(CustomerRow c) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _RegistryDetail(id: '${c['id']}', language: widget.language)));
    if (valid) await _load();
  }
  // Both customers_list and the Excel function independently require an active admin.
  bool get _canOpenExcel => valid && (_owner != null || widget.callApi != null) &&
      _registryLoaded && !_busy && !_linkOpen && _bulkRows == null;

  Future<void> _openExcel() async {
    if (!_canOpenExcel) return;
    _linkOpen = true;
    try {
      final call = widget.callApi;
      final saved = await Navigator.push<String>(context, MaterialPageRoute(
        builder: (_) => CustomerRegistryExcel(
          language: widget.language,
          files: widget.excelFiles,
          request: call == null ? null : (body) => call('customer-registry-excel', body),
        ),
      ));
      if (!valid || saved == null) return;
      _selected.clear();
      _page = 0;
      if (_listScroll.hasClients) _listScroll.jumpTo(0);
      await _load();
      if (valid) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(saved)));
    } finally {
      if (mounted) setState(() => _linkOpen = false);
    }
  }
  // customers_list and both shipment RPCs independently require an active admin.
  Future<void> _link(CustomerRow c) async {
    if (_busy || _linkOpen || _bulkRows != null || !valid) return;
    _linkOpen = true;
    try {
      final count = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) =>
        CustomerShipmentLinkScreen(
          language: widget.language, targetId: c['id'] as String,
          request: (method, params) async {
            if (!valid) throw StateError('Session changed');
            if (widget.callApi != null) return widget.callApi!(method, params);
            if (_owner == null) throw StateError('Signed out');
            final result = await SupabaseService.client.rpc(method, params: params);
            if (!valid) throw StateError('Session changed');
            return CustomerRow.from(result as Map);
          },
        )));
      if (!valid || count == null) return;
      _selected.remove(c['id']);
      await _load();
      if (valid) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(CustomerShipmentLinkScreen.saved(widget.language, count))));
    } finally {
      _linkOpen = false;
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t('customers')), actions: [
      Tooltip(message: '${t('fixed')}\n${t('bulkHelp')}', child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.help_outline))),
      IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh), tooltip: t('refresh')),
    ]),
    body: LayoutBuilder(builder: (context, constraints) => Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(10, 8, 6, 4), child: Row(children: [
        Expanded(child: TextField(key: const ValueKey('registry-search'), controller: _search, enabled: !_busy, style: const TextStyle(fontSize: 14), decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), labelText: 'ID / ${t('receiver')} / ${t('phone')}', suffixIcon: IconButton(onPressed: _busy ? null : () { _search.clear(); _filter(false, false); }, tooltip: t('reset'), icon: const Icon(Icons.close, size: 18))), onSubmitted: (_) { _page = 0; _load(); })),
        IconButton(onPressed: _busy ? null : () { _page = 0; _load(); }, icon: const Icon(Icons.search), tooltip: t('search')),
        OutlinedButton(key: const ValueKey('registry-excel'), onPressed: _canOpenExcel ? _openExcel : null,
          child: const Text('Excel')),
      ])),
      if (constraints.maxHeight > 260) SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        ActionChip(visualDensity: VisualDensity.compact, label: Text('${t('total')} ${_summary['customers'] ?? 0}', style: const TextStyle(fontSize: 12)), onPressed: () => _filter(false, false)),
        const SizedBox(width: 6),
        FilterChip(visualDensity: VisualDensity.compact, selected: _conflicts, label: Text('${t('duplicates')} ${_summary['duplicate_customers'] ?? 0}', style: const TextStyle(fontSize: 12)), onSelected: (v) => _filter(v, _mismatches)),
        const SizedBox(width: 6),
        FilterChip(visualDensity: VisualDensity.compact, selected: _mismatches, label: Text('${t('mismatches')} ${_summary['mismatch_customers'] ?? 0}', style: const TextStyle(fontSize: 12)), onSelected: (v) => _filter(_conflicts, v)),
      ])),
      if (constraints.maxHeight > 220) Row(children: [
        Checkbox(tristate: true, value: _rows.isEmpty || _rows.every((c) => !_selected.containsKey(c['id'])) ? false : _rows.every((c) => _selected.containsKey(c['id'])) ? true : null, onChanged: _busy || _rows.isEmpty ? null : (v) { final select = !_rows.every((c) => _selected.containsKey(c['id'])); for (final c in _rows) { _select(c, select); } }),
        Expanded(child: Text('${t('pageSelect')} · ${t('selectedCustomers')} ${_selected.length}/100', style: const TextStyle(fontSize: 12))),
        Text('${t('total')} $_total', style: const TextStyle(fontSize: 12)), const SizedBox(width: 10),
      ]),
      if (constraints.maxHeight > 220) SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        FilledButton(onPressed: _busy || _selected.isEmpty ? null : () => _bulk(false), child: Text(t('bulkEdit'), style: const TextStyle(fontSize: 12))),
        const SizedBox(width: 6), OutlinedButton(onPressed: _busy || _selected.length < 2 ? null : () => _bulk(true), child: Text(t('bulkMerge'), style: const TextStyle(fontSize: 12))),
        OutlinedButton(key: const ValueKey('auto-merge-open'), onPressed: _busy ? null : () async { final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CustomerRegistryAutoMerge(language: widget.language, callApi: _call))); if (valid && saved == true) { _selected.clear(); await _load(); } }, child: Text(t('autoMerge'), style: const TextStyle(fontSize: 12))),
        TextButton(onPressed: _busy || _selected.isEmpty ? null : () => setState(() => _selected.clear()), child: Text(t('clearSelection'), style: const TextStyle(fontSize: 12))),
      ])),
      if (_busy) const LinearProgressIndicator(), if (_message != null) Text(_message!),
      if (_bulkRows != null) Expanded(child: Card(
        key: const ValueKey('registry-workspace'),
        child: CustomerRegistryBulkEditor(key: ValueKey('bulk-$_bulkVersion'), rows: _bulkRows!, language: widget.language, merge: _bulkMerge, callApi: _call,
          embedded: true, onFinished: _finishBulk, onBusyChanged: (value) { if (mounted && _bulkRows != null) setState(() => _busy = value); }),
      )),
      Expanded(key: const ValueKey('registry-list-pane'), child: ListView(key: const ValueKey('registry-list'), controller: _listScroll, padding: const EdgeInsets.all(8), children: [
        for (final c in _rows) Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Checkbox(key: ValueKey('select-${c['id']}'), value: _selected.containsKey(c['id']), onChanged: _busy ? null : (v) => _select(c, v ?? false)),
            Text('${c['customer_code']}', style: const TextStyle(fontWeight: FontWeight.bold)),
            Expanded(child: Align(alignment: Alignment.centerLeft, child: TextButton(key: ValueKey('quick-name-${c['id']}'), onPressed: _busy ? null : () => _quickSearch('${c['name']}'), child: Text('${c['name']}', style: const TextStyle(fontSize: 14))))),
            IconButton(onPressed: _busy ? null : () => _edit(c), icon: const Icon(Icons.edit_outlined, size: 20), tooltip: t('edit')),
          ]),
          Row(children: [
            Expanded(child: TextButton(key: ValueKey('quick-phone-${c['id']}'), onPressed: _busy || '${c['phone'] ?? ''}'.replaceAll(RegExp(r'\D'), '').length < 4 ? null : () { final phone = '${c['phone']}'.replaceAll(RegExp(r'\D'), ''); _quickSearch(phone.substring(phone.length - 4)); }, child: Align(alignment: Alignment.centerLeft, child: Text('${c['phone'] ?? ''}', style: const TextStyle(fontSize: 13))))),
            TextButton(onPressed: _busy ? null : () => _detail(c), child: Text(t('reviewStatus'), style: const TextStyle(fontSize: 12))),
          ]),
          Row(children: [
            Expanded(child: Text('${t('sourceRows')} ${c['source_count']} · ${t('duplicates')} ${(c['duplicates'] as List? ?? []).length} · ${t('mismatches')} ${c['mismatch_count'] ?? 0}', style: const TextStyle(fontSize: 11))),
            TextButton(onPressed: _busy || _bulkRows != null ? null : () => _link(c),
              child: Text(CustomerShipmentLinkScreen.title(widget.language), style: const TextStyle(fontSize: 12))),
          ]),
        ]))),
      ])),
      if (constraints.maxHeight > 160) Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [TextButton(onPressed: _busy || _page == 0 ? null : () { _page--; if (_listScroll.hasClients) _listScroll.jumpTo(0); _load(); }, child: Text(t('prev'))), TextButton(onPressed: _busy || !_more ? null : () { _page++; if (_listScroll.hasClients) _listScroll.jumpTo(0); _load(); }, child: Text(t('more')))]),
    ])),
  );
}

class _RegistryDetail extends StatefulWidget {
  const _RegistryDetail({required this.id, required this.language});
  final String id;
  final AppLanguage language;
  @override
  State<_RegistryDetail> createState() => _RegistryDetailState();
}
class _RegistryDetailState extends State<_RegistryDetail> {
  CustomerRow? _data;
  String? _owner, _message;
  bool _busy = false;
  int _shown = 100;
  String t(String k) => intakeText(widget.language, k);
  bool get valid => mounted && DomesticTrackingService.currentUserId == _owner;
  @override
  void initState() { super.initState(); _owner = DomesticTrackingService.currentUserId; _load(); }
  Future<void> _load() async {
    if (_busy) return;
    setState(() => _busy = true);
    try { final r = await WaybillIntakeService.call('customers_detail', {'id': widget.id}); if (valid) setState(() { _data = r; _message = null; }); }
    catch (e) { if (valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'error')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<CustomerRow?> _choose({bool includeSelf = false}) async {
    final search = TextEditingController(); String query = '';
    final choices = _maps(_data?['choices']).where((c) => includeSelf || c['id'] != widget.id).toList();
    final result = await showDialog<CustomerRow>(context: context, builder: (context) => StatefulBuilder(builder: (context, update) {
      final filtered = choices.where((c) => [c['customer_code'], c['name'], c['phone']].any((v) => '$v'.toLowerCase().contains(query))).toList();
      return AlertDialog(title: Text(t('findTarget')), content: SizedBox(width: 500, height: 400, child: Column(children: [
        TextField(controller: search, decoration: InputDecoration(labelText: t('search')), onSubmitted: (_) => update(() => query = search.text.trim().toLowerCase())),
        TextButton(onPressed: () => update(() => query = search.text.trim().toLowerCase()), child: Text(t('search'))),
        Expanded(child: ListView.builder(itemCount: filtered.length, itemBuilder: (_, i) { final c = filtered[i]; return ListTile(title: Text('${c['customer_code']} · ${c['name']}'), subtitle: Text('${c['phone']}'), onTap: () => Navigator.pop(context, c)); })),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t('close')))]);
    }));
    search.dispose(); return result;
  }
  Future<void> _merge(CustomerRow choice) async {
    if (_busy) return;
    setState(() => _busy = true);
    CustomerRow target;
    try { final r = await WaybillIntakeService.call('customers_detail', {'id': choice['id']}); target = CustomerRow.from(r['customer'] as Map); }
    catch (e) { if (valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'error')); if (mounted) setState(() => _busy = false); return; }
    if (!valid) return;
    final source = CustomerRow.from(_data!['customer']); bool checked = false, saving = false; String? message;
    final merged = await showDialog<bool>(context: context, barrierDismissible: false, builder: (dialogContext) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: Text(t('mergePreview')), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t('fromId')}: ${source['customer_code']} · ${source['name']} · ${source['phone']} (${source['source_count']})'),
        Text('${t('keepId')}: ${target['customer_code']} · ${target['name']} · ${target['phone']} (${target['source_count']})'),
        Text('${t('mergedTotal')}: ${(source['source_count'] as num) + (target['source_count'] as num)}'), Text(t('mergeHelp')),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: checked, title: Text(t('sameCustomer')), onChanged: saving ? null : (v) => update(() => checked = v ?? false)),
        if (message != null) Text(message!),
      ])), actions: [TextButton(onPressed: saving ? null : () => Navigator.pop(context, false), child: Text(t('close'))), FilledButton(onPressed: !checked || saving ? null : () async {
        update(() => saving = true);
        try { await WaybillIntakeService.call('customers_merge', {'source_id': source['id'], 'target_id': target['id'], 'source_updated_at': source['updated_at'], 'target_updated_at': target['updated_at'], 'confirmed': true}); if (dialogContext.mounted) Navigator.pop(dialogContext, true); }
        catch (e) { if (dialogContext.mounted) update(() => message = t(e is DomesticTrackingException ? e.code : 'error')); }
        finally { if (dialogContext.mounted) update(() => saving = false); }
      }, child: Text(t('merge')))],
    )));
    if (valid) { setState(() => _busy = false); if (merged == true) Navigator.pop(context); }
  }
  Future<void> _resolve(CustomerRow source) async {
    final target = await _choose(includeSelf: true); if (target == null || !valid) return;
    final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(title: Text(t('resolveSource')), content: Text('${source['name']} · ${source['phone']}\n${t('keepId')}: ${target['customer_code']} · ${target['name']} · ${target['phone']}\n\n${t('sourceHelp')}'), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('close'))), FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('save')))]));
    if (confirm != true || !valid) return;
    setState(() => _busy = true);
    try { await WaybillIntakeService.call('customers_resolve_source', {'source_kind': source['source_kind'], 'source_id': source['source_id'], 'from_id': widget.id, 'target_id': target['id'], 'name': source['name'], 'phone': source['phone'], 'confirmed': true}); if (valid) { setState(() => _busy = false); await _load(); } }
    catch (e) { if (valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'error')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final c = _data?['customer'] as Map?;
    final sources = _maps(_data?['sources'])..sort((a,b) => (b['mismatch'] == true ? 1 : 0).compareTo(a['mismatch'] == true ? 1 : 0));
    final candidates = _maps(_data?['candidates']);
    return Scaffold(appBar: AppBar(title: Text(t('reviewStatus')), actions: [IconButton(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh), tooltip: t('refresh'))]), body: ListView(padding: const EdgeInsets.all(16), children: [
      if (_busy) const LinearProgressIndicator(), if (_message != null) Text(_message!),
      if (c != null) ...[
        Text('${c['customer_code']} · ${c['name']} · ${c['phone']}', style: Theme.of(context).textTheme.titleLarge), Text(t('mergeHelp')),
        if (candidates.isEmpty) Text(t('noCandidates')),
        for (final d in candidates) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${d['customer_code']} · ${d['name']} · ${d['phone']}'), Text((d['reasons'] as List).map((k) => t('$k')).join(' / ')), TextButton(onPressed: _busy ? null : () => _merge(d), child: Text(t('keepId')))]))),
        OutlinedButton(onPressed: _busy ? null : () async { final target = await _choose(); if (target != null && valid) await _merge(target); }, child: Text(t('findTarget'))),
        const SizedBox(height: 16), Text('${t('sourceRows')} (${sources.length})', style: Theme.of(context).textTheme.titleLarge), Text(t('sourceHelp')),
        for (final s in sources.take(_shown)) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (s['mismatch'] == true) Text(t('mismatches'), style: TextStyle(color: Colors.deepOrange.shade800, fontWeight: FontWeight.bold)),
          Text('${s['label']}'), Text('${s['name']} · ${s['phone']}'),
          if (s['is_unknown_name'] == true && s['statement_customer_code'] != null) Text('${t('futureStatementId')}: ${s['statement_customer_code']}'),
          if (s['mismatch'] == true) TextButton(onPressed: _busy ? null : () => _resolve(s), child: Text(t('resolveSource'))),
        ]))),
        if (sources.length > _shown) TextButton(onPressed: () => setState(() => _shown += 100), child: Text(t('more'))),
      ],
    ]));
  }
}
