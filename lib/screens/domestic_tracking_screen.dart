import '../services/carrier_connections.dart';
import '../core/cargo_result_recipient.dart';
import '../core/shipment_period_labels.dart';
import 'waybill_intake_screen.dart';
import '../services/waybill_intake_service.dart';
import '../core/waybill_intake_text.dart';
import '../services/shared_ui_text_service.dart';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_language.dart';
import '../core/domestic_tracking_text.dart';
import '../core/route_catalog.dart';
import '../models/app_user.dart';
import '../services/domestic_tracking_service.dart';
import '../services/shipment_filter_options_service.dart';

// Batch registrations can put the same signed photo on several waybills.
// Keep those images in the group gallery without guessing from row order.
class _DeliveryPhotos {
  _DeliveryPhotos(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final urls = (row['photo_urls'] as List? ?? [row['photo_url']])
          .whereType<String>().where((url) => url.trim().isNotEmpty).toSet();
      for (final url in urls) {
        if (!all.add(url)) _shared.add(url);
      }
      _byRow[row] = urls;
    }
  }

  final all = <String>{};
  final _shared = <String>{};
  final _byRow = <Map<String, dynamic>, Set<String>>{};

  bool contains(Map<String, dynamic> row, String url) => _byRow[row]!.contains(url);

  Set<String> waybill(Map<String, dynamic> row) {
    final visible = _byRow[row]!;
    if (row['is_reference_photo'] == true || visible.isEmpty) return {};
    final linked = row['waybill_photo_urls'];
    if (linked is List) {
      return linked.whereType<String>().where(visible.contains).toSet();
    }
    // Older responses can include appended cargo images. Only trust the
    // primary if the complete list is visible and the image isn't shared.
    final primary = row['photo_url'] ?? visible.first;
    if (row['photo_restricted'] == true || primary is! String ||
        !visible.contains(primary) || _shared.contains(primary)) return {};
    return {primary};
  }
}

class DomesticTrackingScreen extends StatelessWidget {
  const DomesticTrackingScreen({
    super.key,
    required this.language,
    this.user,
    this.manage = false,
    this.loadFilterBatches,
    this.callApi,
  });
  final AppLanguage language;
  final AppUser? user;
  final bool manage;
  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? callApi;
  final Future<List<ShipmentBatchOption>> Function()? loadFilterBatches;
  @override
  Widget build(BuildContext context) => _DomesticTrackingSession(
    key: ValueKey((user?.id, user?.role, manage)), screen: this,
  );
}

// Dispose cached rows, controls and outstanding responses when the view's
// authorization changes, including a role change on the same account.
class _DomesticTrackingSession extends StatefulWidget {
  const _DomesticTrackingSession({required super.key, required this.screen});
  final DomesticTrackingScreen screen;
  AppLanguage get language => screen.language;
  AppUser? get user => screen.user;
  bool get manage => screen.manage;
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? get callApi => screen.callApi;
  Future<List<ShipmentBatchOption>> Function()? get loadFilterBatches => screen.loadFilterBatches;
  @override
  State<_DomesticTrackingSession> createState() => _DomesticTrackingScreenState();
}

class _DomesticTrackingScreenState extends State<_DomesticTrackingSession> with SharedUiTextState, CarrierCatalogState {
  final _number = TextEditingController();
  final _contactName = TextEditingController();
  final _contactPhone = TextEditingController();
  bool get _byContact => _queryType == 'contact';
  String _carrier = '', _queryType = 'statement';
  String _route = '', _year = '', _voyage = '';
  String _mode = 'statement_lookup';
  Map<String, dynamic> _submitted = {};
  Map<String, dynamic>? _resolvedLink;
  List<ShipmentBatchOption> _batches = [];
  bool _filtersLoading = false, _filtersFailed = false;
  bool _busy = false, _more = false;
  int _page = 0;
  String? _message;
  List<Map<String, dynamic>> _rows = [];
  final Set<Object> _expandedHistory = {};
  final Set<Object> _expandedParcels = {};
  String? _owner;
  bool get _valid => mounted && widget.user?.id == _owner && (widget.callApi != null || DomesticTrackingService.currentUserId == _owner);
  String t(String k) => domesticText(widget.language, k);
  bool get manager =>
      [UserRole.admin, UserRole.staff].contains(widget.user?.role);
  bool get isOperator => manager || widget.user?.role == UserRole.partner;
  String error(Object e) =>
      t(e is DomesticTrackingException ? e.code : 'REQUEST_FAILED');
  @override
  void initState() {
    super.initState();
    _owner = widget.user?.id;
    if (widget.manage && isOperator) _list();
    if (widget.user != null) _loadFilters();
  }

  Future<void> _loadFilters() async {
    if (_filtersLoading) return;
    final owner = widget.user?.id;
    setState(() { _filtersLoading = true; _filtersFailed = false; });
    try {
      final rows = await (widget.loadFilterBatches?.call() ??
          ShipmentFilterOptionsService.instance.listBatches());
      if (mounted && widget.user?.id == owner) setState(() {
        _batches = rows.where((r) => r.route.trim().isNotEmpty &&
            r.year >= 1900 && r.year <= 2200 && r.voyage.trim().isNotEmpty).toList();
      });
    } catch (_) {
      if (mounted && widget.user?.id == owner) setState(() => _filtersFailed = true);
    } finally {
      if (mounted) setState(() => _filtersLoading = false);
    }
  }

  @override
  void dispose() {
    _number.dispose();
    _contactName.dispose();
    _contactPhone.dispose();
    super.dispose();
  }

  Future<void> _run(String action, Map<String, dynamic> args, {bool quiet = false}) async {
    if (_busy || !_valid) return;
    final requestOwner = _owner;
    setState(() {
      _busy = true; _resolvedLink = null;
      if (!quiet) { _message = t('loading'); _rows = []; _more = false; }
      if (action == 'lookup') _page = 0;
    });
    try {
      final data = await (widget.callApi?.call(action, {...args, 'grouped': true}) ?? DomesticTrackingService.call(action, {...args, 'grouped': true}));
      if (!_valid || requestOwner != _owner) return;
      setState(() {
        _expandedParcels.removeWhere((id) => id is! String);
        _expandedHistory.removeWhere((id) => id is! String);
        _rows = (data['parcels'] as List)
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
        _more = data['has_more'] == true;
        _resolvedLink = data['link_context'] is Map ? Map<String,dynamic>.from(data['link_context']) : null;
        _message = _rows.isEmpty
            ? t(action == 'contact_lookup' ? 'contactEmpty'
                : (data['cargo_count'] as num? ?? 0) > 0 ? 'noLinked' : 'empty')
            : null;
      });
    } catch (e) {
      if (_valid && requestOwner == _owner) setState(() => _message = error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _list() {
    _mode = 'list_groups';
    return _run('list_groups', {'page': _page});
  }
  Future<void> _loadPage({bool quiet = false}) => _run(_mode, {...(_mode == 'list_groups' ? <String, dynamic>{} : _submitted), 'page': _page}, quiet: quiet);

  // A contact search must never reuse a statement link or another contact's page.
  void _resetContactResults() {
    _resolvedLink = null;
    _mode = 'statement_lookup';
    _submitted = {};
    _rows = [];
    _message = null;
    _page = 0;
    _more = false;
    _expandedParcels.clear();
    _expandedHistory.clear();
  }

  void _contactEdited(String _) {
    if (_rows.isNotEmpty || _message != null || _more || _page != 0) {
      setState(_resetContactResults);
    }
  }

  Future<void> _lookupContact() {
    final name = _contactName.text.trim();
    final phone = _contactPhone.text.trim();
    final validName = name.isEmpty || (name.length <= 160 &&
        name.replaceAll(RegExp(r'\s'), '').runes.length >= 2 &&
        RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(name));
    final validPhone = phone.isEmpty || (phone.length <= 40 &&
        RegExp(r'^\+?[0-9 ().-]+$').hasMatch(phone) &&
        RegExp(r'^[0-9]{4,15}$').hasMatch(phone.replaceAll(RegExp(r'\D'), '')));
    if ((name.isEmpty && phone.isEmpty) || !validName || !validPhone) {
      setState(() {
        _resetContactResults();
        _message = t('INVALID_CONTACT_SEARCH');
      });
      return Future<void>.value();
    }
    _mode = 'contact_lookup';
    _submitted = {
      'name': name, 'phone': phone, 'route': _route,
      'shipment_year': _year.isEmpty ? null : _year, 'voyage': _voyage,
    };
    return _loadPage();
  }

  Future<void> _lookup([Map<String, dynamic>? row]) {
    if (row != null) {
      return _loadPage();
    }
    _page = 0;
    _expandedParcels.clear();
    if (!isOperator) _expandedHistory.clear();
    if (_byContact) return _lookupContact();
    _mode = _queryType == 'tracking' ? 'lookup' : _queryType == 'statement' ? 'statement_lookup' : 'reference_lookup';
    _submitted = _queryType == 'tracking' ? {'carrier': _carrier, 'tracking_number': _number.text}
      : _queryType == 'statement' ? {'statement_number': _number.text.trim(), 'route': _route, 'shipment_year': _year, 'voyage': _voyage}
      : {'reference_type': _queryType, 'reference_number': _number.text.trim()};
    return _loadPage();
  }
  Future<void> _edit([Map<String, dynamic>? row, Map<String, dynamic>? linkSource]) async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) =>
            DomesticWaybillEditor(language: widget.language, row: row, linkSource: linkSource, callApi: widget.callApi, loadFilterBatches: widget.loadFilterBatches),
      ),
    );
    if (result != null && mounted) {
      if (_mode == 'statement_lookup' && _submitted.isEmpty) { await _list(); } else { await _loadPage(); }
    }
  }

  Future<void> _remove(List<Map<String,dynamic>> rows, {Map<String,dynamic>? photo}) async {
    if (_busy || !_valid || !isOperator || rows.any((r)=>r['can_manage']!=true)) return;
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text(t(photo == null ? 'delete' : 'deletePhoto')),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t(photo == null ? 'deleteConfirm' : 'deletePhotoConfirm')),
        if (photo?['url'] != null) Image.network('${photo!['url']}', height: 160, errorBuilder: (_, __, ___) => Text(t('photo'))),
        for (final row in rows) Text('${row['statement']?['receipt_number'] ?? row['reference_number'] ?? ''} · ${row['tracking_number'] ?? intakeText(widget.language,'referencePhotos')}'),
      ])),
      actions: [TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:Text(t('cancel'))),
        FilledButton(key:const Key('domestic-delete-confirm'),onPressed:()=>Navigator.pop(dialogContext,true),child:Text(t(photo == null ? 'delete' : 'deletePhoto')))],
    ));
    if (confirmed != true || !_valid) return;
    setState(()=>_busy=true);
    var saved=false;
    try {
      final body=<String,dynamic>{'confirmed':true,
        if(photo==null)...{'id':rows.first['id'],'updated_at':rows.first['updated_at']}
        else...{'photo_path':photo['path'],'parcels':rows.map((r)=>{'id':r['id'],'updated_at':r['updated_at']}).toList()}};
      await (widget.callApi?.call(photo==null?'delete':'remove_photo',body) ?? DomesticTrackingService.call(photo==null?'delete':'remove_photo',body));
      if(_valid){saved=true;ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('deleted'))));}
    } catch(e){if(_valid)setState(()=>_message=error(e));}
    finally{if(mounted)setState(()=>_busy=false);}
    if(saved&&_valid)await _loadPage();
  }
  Widget _managementActions(Map<String,dynamic> row) => Wrap(spacing:8,children:[
    TextButton(key:ValueKey('domestic-edit-${row['id']}'),onPressed:_busy?null:()=>_edit(row),child:Text(t('edit'))),
    TextButton(key:ValueKey('domestic-delete-${row['id']}'),onPressed:_busy?null:()=>_remove([row]),child:Text(t('delete'))),
  ]);
  Widget _managedPhoto(String url,List<Map<String,dynamic>> rows, _DeliveryPhotos photos){
    Map<String,dynamic>? photo;
    final linked=<Map<String,dynamic>>[];
    for(final row in rows){
      if (!photos.contains(row, url)) continue;
      // A read-only owner has the signed URL but no managed storage path.
      linked.add(row);
      for(final item in row['managed_photos'] as List? ?? []){
        if(item['url']==url){photo=Map<String,dynamic>.from(item);break;}
      }
    }
    return Column(mainAxisSize:MainAxisSize.min,children:[_photoView(url),
      if(isOperator)for(final row in linked.where((r)=>r['is_reference_photo']==true&&r['can_manage']==true))_managementActions(row),
      if(isOperator&&photo!=null&&linked.isNotEmpty&&linked.every((r)=>r['can_manage']==true))
        TextButton(key:ValueKey('domestic-photo-delete-${photo['path']}'),onPressed:_busy?null:()=>_remove(linked,photo:photo),child:Text(t('deletePhoto'))),
    ]);
  }

  Future<void> _addReferencePhotos(Map<String,dynamic> row) async {
    final result=await Navigator.of(context).push<Map<String,dynamic>>(MaterialPageRoute(builder:(_)=>WaybillIntakeScreen(
      language:widget.language,referenceOnly:true,fixedLink:{'parcel_id':row['id'],'receiver_name':row['receiver_name']})));
    if(result!=null&&mounted)await _loadPage();
  }
  Future<void> _automatic() async {
    final result=await Navigator.of(context).push<Map<String,dynamic>>(MaterialPageRoute(builder:(_)=>WaybillIntakeScreen(language:widget.language)));
    if(result!=null&&mounted)await _list();
  }

  Future<void> _addEvent(Map<String, dynamic> row) async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) =>
            DomesticEventEditor(language: widget.language, row: row),
      ),
    );
    if (result != null && mounted) await _lookup(result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t(isOperator ? 'title' : 'publicTitle'))),
    body: widget.user == null
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(t('LOGIN_REQUIRED')),
            ),
          )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(t(_byContact ? 'contactHint' : widget.manage ? 'manageHint' : 'hint')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(initialValue: _queryType, isExpanded: true,
                decoration: InputDecoration(labelText: t('lookupKind')),
                items: [for (final pair in [['statement','linkStatement'],['ecommerce','ecommerce'],['local','local'],['tracking','tracking'],['contact','contactLookup']]) DropdownMenuItem(value: pair[0], child: Text(t(pair[1])))],
                onChanged: _busy ? null : (v) => setState(() {
                  if (v != _queryType && (_byContact || v == 'contact')) {
                    _resetContactResults();
                  }
                  _queryType = v!;
                  _resolvedLink = null;
                })),
              const SizedBox(height: 12),
              if (_queryType == 'statement' || _byContact) _filters(),
              if (_queryType == 'tracking') DropdownButtonFormField<String>(
                initialValue: _carrier,
                isExpanded: true,
                decoration: InputDecoration(labelText: t('carrier')),
                items: [
                  DropdownMenuItem(value: '', child: Text(t('all'))),
                  ...carrierCatalog.choices(_carrier, history: true).entries.map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ),
                ],
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _carrier = v ?? ''),
              ),
              const SizedBox(height: 12),
              if (_byContact) ...[
                TextField(
                  key: const Key('domestic-contact-name'),
                  controller: _contactName,
                  enabled: !_busy,
                  maxLength: 160,
                  decoration: InputDecoration(labelText: t('contactName')),
                  onChanged: _contactEdited,
                  onSubmitted: _busy ? null : (_) => _lookup(),
                ),
                TextField(
                  key: const Key('domestic-contact-phone'),
                  controller: _contactPhone,
                  enabled: !_busy,
                  maxLength: 40,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: t('contactPhone')),
                  onChanged: _contactEdited,
                  onSubmitted: _busy ? null : (_) => _lookup(),
                ),
              ] else TextField(
                controller: _number,
                onChanged: (_) => _resolvedLink = null,
                maxLength: _queryType == 'tracking' ? 40 : 80,
                decoration: InputDecoration(labelText: t(_queryType == 'tracking' ? 'tracking' : _queryType == 'statement' ? 'statement' : 'referenceNumber')),
                onSubmitted: _busy ? null : (_) => _lookup(),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : () => _lookup(),
                icon: const Icon(Icons.search),
                label: Text(t('search')),
              ),
              if (isOperator)
                Wrap(
                  spacing: 10,
                  children: [
                    if (isOperator)
                      OutlinedButton.icon(
                        key: const Key('domestic-new'), onPressed: _busy ? null : () => _edit(null, _resolvedLink),
                        icon: const Icon(Icons.add),
                        label: Text(t('add')),
                      ),
                    OutlinedButton(onPressed:_busy?null:_automatic,child:Text(intakeText(widget.language,'auto'))),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () {
                              _page = 0;
                              _list();
                            },
                      child: Text(t('list')),
                    ),
                  ],
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(_message!, semanticsLabel: _message),
                ),
              if (_rows.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(t('autoRefreshHint'))),
              ..._groups(),
              if (_page > 0 || _more)
                Wrap(
                  spacing: 12,
                  children: [
                    if (_page > 0)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                _page--;
                                _expandedParcels.clear();
                                if (!isOperator) _expandedHistory.clear();
                                _loadPage();
                              },
                        child: Text(t('prev')),
                      ),
                    if (_more)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () {
                                _page++;
                                _expandedParcels.clear();
                                if (!isOperator) _expandedHistory.clear();
                                _loadPage();
                              },
                        child: Text(t('more')),
                      ),
                  ],
                ),
            ],
          ),
  );
  Widget _filters() {
    final routes = _batches.map((b) => b.route).toSet().toList()..sort();
    final years = _batches.where((b) => _route.isEmpty || b.route == _route)
        .map((b) => b.year.toString()).toSet().toList()..sort((a,b) => b.compareTo(a));
    final voyages = _batches.where((b) => (_route.isEmpty || b.route == _route) &&
        (_year.isEmpty || b.year.toString() == _year)).map((b) => b.voyage).toSet().toList()
      ..sort((a, b) {
        final an = int.tryParse(a.replaceAll(RegExp(r'[^0-9]'), '')) ?? -1;
        final bn = int.tryParse(b.replaceAll(RegExp(r'[^0-9]'), '')) ?? -1;
        return an == bn ? a.compareTo(b) : bn.compareTo(an);
      });
    Widget select(String key, String value, List<String> values, ValueChanged<String> onChanged) =>
        Padding(padding: const EdgeInsets.only(bottom: 12), child: DropdownButtonFormField<String>(
          key: ValueKey('$key-$value-${values.join(',')}'), initialValue: value,
          isExpanded: true, decoration: InputDecoration(labelText: t(key)),
          items: [DropdownMenuItem(value: '', child: Text(t('any'))),
            ...values.map((v) => DropdownMenuItem(value: v,
              child: Text(key == 'route' ? RouteCatalog.localizedLabel(v, widget.language) : key == 'voyage' ? ShipmentPeriodLabels.voyage(v, widget.language) : ShipmentPeriodLabels.year(v, widget.language))))],
          onChanged: _busy || _filtersLoading || values.isEmpty ? null : (v) => setState(() {
            onChanged(v ?? '');
            if (_byContact) _resetContactResults();
            _resolvedLink = null;
          }),
        ));
    return Column(children: [
      if (_filtersLoading) Text(t('filtersLoading')),
      if (_filtersFailed) Row(children: [
        Expanded(child: Text(t(_byContact ? 'contactFiltersFailed' : 'filtersFailed'))),
        TextButton(onPressed: _busy ? null : _loadFilters, child: Text(t('retry'))),
      ]),
      if (!_byContact && !_filtersLoading && !_filtersFailed && _batches.isEmpty) Text(t('filtersEmpty')),
      select('route', _route, routes, (v) { _route = v; _year = ''; _voyage = ''; }),
      select('year', _year, years, (v) { _year = v; _voyage = ''; }),
      select('voyage', _voyage, voyages, (v) => _voyage = v),
    ]);
  }
  List<Widget> _groups() {
    if (!isOperator && !widget.manage) return _customerGroups();
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final row in _rows) {
      final key = '${row['group_key'] ?? row['id']}';
      (groups[key] ??= []).add(row);
    }
    return groups.entries.map((entry) {
      final rows = entry.value, first = rows.first;
      final statement = first['statement'] ?? first['cargo'];
      final title = statement is Map ? '${t('statementNumber')}: ${statement['receipt_number'] ?? statement['box_number']}'
          : first['reference_number'] != null ? '${t('${first['reference_type']}')}: ${first['reference_number']}' : t('linkLegacy');
      final photos = _DeliveryPhotos(rows);
      return Card(key: ValueKey('statement-group-${entry.key}'), margin: const EdgeInsets.symmetric(vertical: 12),
        child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(title, style: Theme.of(context).textTheme.titleLarge),
          if (statement is Map) Text('${RouteCatalog.localizedLabel('${statement['route']}', widget.language)} · ${statement['shipment_year']} / ${statement['voyage']}'),
          Text('${t('waybillCount')}: ${rows.where((r)=>r['is_reference_photo']!=true).length}'),
          if (isOperator) TextButton.icon(onPressed: _busy ? null : () => _edit(null, first), icon: const Icon(Icons.add), label: Text(t('addWaybill'))),
          if(isOperator&&rows.any((r)=>r['can_manage']==true)) TextButton.icon(onPressed:_busy?null:()=>_addReferencePhotos(rows.firstWhere((r)=>r['can_manage']==true)),icon:const Icon(Icons.image_outlined),label:Text(intakeText(widget.language,'addReferencePhotos'))),
          const SizedBox(height: 12),
          for (final row in rows)
            if (row['is_reference_photo'] != true) _card(row, photos),
          _gallery(rows, photos),
        ])));
    }).toList();
  }

  Object _parcelIdentity(Map<String, dynamic> row) {
    final id = row['id']?.toString().trim();
    return id == null || id.isEmpty ? row : id;
  }

  Key _parcelWidgetKey(String prefix, Object id) =>
      id is String ? ValueKey('$prefix-$id') : ValueKey((prefix, id));

  // Only complete, unmasked customer identities can join different statements.
  // Otherwise keep the group within the exact link supplied by the tracking API.
  List<Widget> _customerGroups() {
    final groups = <(String, String, String, (String, String)?, Object?), List<Map<String, dynamic>>>{};
    // Cargo-only rows can omit the recipient. Resolve them within the exact
    // statement only when there is one unambiguous, unmasked recipient.
    final recipients = <String, Set<(String, String)>>{};
    for (final row in _rows) {
      final group = row['group_key']?.toString().trim();
      if (group == null || group.isEmpty || row['recipient_masked'] != false) continue;
      final person = cargoResultRecipientKey(row['receiver_name'], row['receiver_phone']);
      if (person != null) (recipients[group] ??= {}).add(person);
    }
    for (final row in _rows) {
      final link = row['statement'] ?? row['cargo'];
      final route = link is Map ? '${link['route'] ?? ''}'.trim() : '';
      final year = link is Map ? '${link['shipment_year'] ?? ''}'.trim() : '';
      final voyage = cargoResultVoyageKey(link is Map ? link['voyage'] : null);
      final group = row['group_key']?.toString().trim();
      var identity = row['recipient_masked'] == false
          ? cargoResultRecipientKey(row['receiver_name'], row['receiver_phone']) : null;
      if (identity == null && row['is_reference_photo'] == true &&
          row['recipient_masked'] == false && recipients[group]?.length == 1) {
        identity = recipients[group]!.single;
      }
      final trusted = identity != null && route.isNotEmpty && year.isNotEmpty && voyage.isNotEmpty;
      final fallback = group != null && group.isNotEmpty
          ? (group, row['receiver_name']?.toString().trim(), row['receiver_phone']?.toString().trim())
          : _parcelIdentity(row);
      final key = (RouteCatalog.keyFor(route), year, voyage, identity, trusted ? null : fallback);
      (groups[key] ??= []).add(row);
    }
    return groups.values.map((rows) {
      final first = rows.firstWhere((row) => row['is_reference_photo'] != true, orElse: () => rows.first);
      final photos = _DeliveryPhotos(rows);
      final link = first['statement'] ?? first['cargo'];
      final trip = link is Map ? [
        RouteCatalog.localizedLabel('${link['route'] ?? ''}', widget.language),
        ShipmentPeriodLabels.year(link['shipment_year'], widget.language),
        ShipmentPeriodLabels.voyage(link['voyage'], widget.language),
      ].where((s) => s.isNotEmpty).join(' · ') : '';
      final count = rows.where((row) => row['is_reference_photo'] != true).length;
      final tripAndCount = [if (trip.isNotEmpty) trip, "${t('waybillCount')}: $count"].join(' · ');
      final recipient = [first['receiver_name'], first['receiver_phone']]
          .whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');
      return Card(
        key: _parcelWidgetKey('domestic-customer-group', _parcelIdentity(first)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Text([if (recipient.isNotEmpty) recipient, tripAndCount].join('\n'),
              style: Theme.of(context).textTheme.titleSmall)),
          for (final row in rows)
            if (row['is_reference_photo'] != true) _customerParcel(row, photos),
          if (photos.all.isNotEmpty || rows.any((r) => r['is_reference_photo'] == true))
            _gallery(rows, photos),
        ]),
      );
    }).toList();
  }

  Widget _gallery(List<Map<String, dynamic>> rows, _DeliveryPhotos photos) {
    final reference = rows.where((r) => r['is_reference_photo'] == true);
    final id = reference.isNotEmpty
        ? _parcelIdentity(reference.first)
        : ('gallery', _parcelIdentity(rows.first));
    Widget contents() {
      if (photos.all.isEmpty) {
        return Text(t(rows.any((r) => r['photo_restricted'] == true) ? 'restricted' : 'noPhoto'));
      }
      return Wrap(key: _parcelWidgetKey('domestic-gallery', _parcelIdentity(rows.first)),
        spacing: 12, runSpacing: 12, children: [
          for (final url in photos.all)
            if (isOperator) _managedPhoto(url, rows, photos) else _photoView(url),
        ]);
    }
    if (isOperator && (photos.all.isEmpty || reference.length == rows.length)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t('photo'), style: Theme.of(context).textTheme.titleSmall),
        contents(),
      ]);
    }
    return _summary(id, t('photo'), contents);
  }

  Widget _customerParcel(Map<String, dynamic> row, _DeliveryPhotos photos) {
    final id = _parcelIdentity(row);
    final cargo = row['cargo'];
    final statement = row['statement'] ?? cargo;
    final reference = row['reference_number'];
    final receipt = statement is Map ? statement['receipt_number'] : null;
    final box = cargo is Map ? cargo['box_number'] : null;
    final summary = [
      if (receipt != null && '$receipt'.isNotEmpty) "${t('statementNumber')}: $receipt",
      if (reference != null && '$reference'.isNotEmpty) "${t('${row['reference_type']}')}: $reference",
      if (box != null && '$box'.isNotEmpty) "${intakeText(widget.language, 'box')}: $box",
      if (row['status'] != null) t(row['status']),
    ];
    final title = [row['carrier_name'], row['tracking_number']]
        .whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return _summary(id, title, () => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (statement == null && reference == null) Text(t('linkLegacy')),
      _card(row, photos),
    ]), subtitle: summary.isEmpty ? null : summary.join(' · '));
  }

  void _toggleParcel(Object id) => setState(() {
    if (!_expandedParcels.remove(id)) _expandedParcels.add(id);
  });

  Widget _summary(Object id, String title, Widget Function() contents, {String? subtitle}) {
    final open = _expandedParcels.contains(id);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(expanded: open, child: ListTile(
        key: _parcelWidgetKey('domestic-summary', id),
        dense: true,
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: RotatedBox(
          quarterTurns: open ? 2 : 0,
          child: const Icon(Icons.expand_more_rounded),
        ),
        onTap: () => _toggleParcel(id),
      )),
      if (open) Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: contents()),
    ]);
  }

  Widget _photoView(String url) => InkWell(
    onTap: () => showDialog<void>(context: context, builder: (dialogContext) => Dialog(child: Stack(children: [
      InteractiveViewer(child: Image.network(url, errorBuilder: (_, __, ___) => Text(t('REQUEST_FAILED')))),
      Positioned(right: 0, top: 0, child: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(dialogContext))),
    ]))),
    child: Image.network(url, height: 160, width: 180, fit: BoxFit.contain, errorBuilder: (_, __, ___) => SizedBox(width: 180, child: Text(t('REQUEST_FAILED')))));

  Widget _card(Map<String, dynamic> r, _DeliveryPhotos photos) {
    // The carrier text stays authoritative. Read localized lines at build
    // time so changing the language keeps the current lookup and history.
    String normalized(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    List<Widget> trackingText(String original, Object? translations, {TextStyle? style}) {
      if (original.trim().isEmpty) return const [];
      final language = widget.language;
      final value = r['recipient_masked'] != true && language != AppLanguage.lao && translations is Map
          ? translations[language.code] : null;
      final translated = value is String ? value.trim() : '';
      return [
        Text(original, style: style),
        if (translated.isNotEmpty && normalized(translated) != normalized(original))
          Text(translated, style: Theme.of(context).textTheme.bodyMedium),
      ];
    }

    final origin = '${r['origin'] ?? ''}'.trim();
    final destination = '${r['destination'] ?? ''}'.trim();
    final route = '${origin.isEmpty ? '—' : origin} → ${destination.isEmpty ? '—' : destination}';
    final integration = r['integration'];
    final portal = integration == 'portal';
    final notice = portal
        ? null
        : ['planned', 'connection_required'].contains(integration)
        ? t('connection')
        : integration == 'verification_required'
        ? t('verify')
        : r['sync_state'] == 'error'
        ? t('failed')
        : null;
    final events = (r['events'] as List? ?? []).cast<Map>();
    final id = _parcelIdentity(r);
    final waybill = photos.waybill(r);
    final togglePhoto = isOperator && waybill.isNotEmpty;
    final showPhoto = !isOperator || _expandedParcels.contains(id);
    final expanded = _expandedHistory.contains(id);
    final displayedEvents = expanded ? events.reversed : events.take(1);
    final cargo = r['cargo'];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${r['carrier_name']} · ${t(r['delivery_kind'])} · ${t(r['service_kind'])}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Row(children: [
              Flexible(child: SelectableText(
                '${r['tracking_number']}',
                key: _parcelWidgetKey('domestic-number', id),
                onTap: togglePhoto ? () => _toggleParcel(id) : null,
                style: Theme.of(context).textTheme.titleLarge,
              )),
              if (togglePhoto) IconButton(
                key: _parcelWidgetKey('domestic-toggle-photo', id),
                tooltip: intakeText(widget.language, 'waybill'),
                onPressed: () => _toggleParcel(id),
                // Reuse glyphs already bundled in the installed Android release.
                icon: showPhoto
                    ? const RotatedBox(quarterTurns: 2, child: Icon(Icons.expand_more_rounded))
                    : const Icon(Icons.image_outlined),
              ),
            ]),
            if (showPhoto && waybill.isNotEmpty)
              Wrap(key: _parcelWidgetKey('domestic-waybill-photo', id),
                spacing: 12, runSpacing: 12, children: waybill.map(_photoView).toList()),
            if (waybill.isEmpty && r['photo_restricted'] == true)
              Text(t('restricted'))
            else if (waybill.isEmpty && photos.all.isNotEmpty)
              Text(t('galleryOnly'), style: Theme.of(context).textTheme.bodySmall)
            else if (!isOperator && waybill.isEmpty)
              Text(t('noPhoto')),
            if (r['can_manage'] == true && isOperator) _managementActions(r),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Chip(label: Text(t(r['status']))),
            ),
            if (cargo is Map)
              Text(
                '${cargo['receipt_number'] ?? cargo['invoice_number'] ?? cargo['box_number']} · ${cargo['box_number']}\n${RouteCatalog.localizedLabel('${cargo['route'] ?? ''}', widget.language)} · ${cargo['shipment_year']} / ${cargo['voyage']}',
              ),
            const SizedBox(height: 12),
            if ('${r['receiver_name'] ?? ''}'.isNotEmpty) Text('${t('receiver')}: ${r['receiver_name']}'),
            if ('${r['receiver_phone'] ?? ''}'.isNotEmpty) Text('${t('phone')}: ${r['receiver_phone']}'),
            if (r['recipient_masked'] == true) Text(t('recipientMasked'), style: Theme.of(context).textTheme.bodySmall),
            if (origin.isNotEmpty || destination.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: trackingText(route, r['route_i18n']),
                ),
              ),
            Text(
              "${t(portal ? 'portalConfirmed' : 'synced')}: ${DomesticTrackingService.laoDate(r['synced_at'])}",
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!portal) Text(
              '${t('checked')}: ${DomesticTrackingService.laoDate(r['checked_at'])}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (notice != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(vertical: 12),
                padding: const EdgeInsets.all(12),
                color: Colors.amber.shade50,
                child: Text(notice),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _lookup(r),
                  child: Text(t('refresh')),
                ),
                if (r['official_url'] != null)
                  TextButton(
                    onPressed: () async {
                      final ok = await launchUrl(
                        Uri.parse(r['official_url']),
                        mode: LaunchMode.externalApplication,
                      );
                      if (!ok && mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(t('REQUEST_FAILED'))),
                        );
                    },
                    child: Text(t('official')),
                  ),
                if (r['can_manage'] == true) ...[
                  TextButton(
                    onPressed: _busy ? null : () => _addEvent(r),
                    child: Text(t('manual')),
                  ),
                ],
              ],
            ),
            Text(t(expanded ? 'history' : 'latestEvent'), style: Theme.of(context).textTheme.titleMedium),
            if(events.length>1) TextButton(key:_parcelWidgetKey('domestic-history', id),onPressed:()=>setState((){if(expanded){_expandedHistory.remove(id);}else{_expandedHistory.add(id);}}),child:Text(t(expanded?'collapseHistory':'expandHistory'))),
            Text(t('timezone'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            if (events.isEmpty) Text(t('noEvents')),
            ...displayedEvents.map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 3, right: 12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xff315b9c),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            DomesticTrackingService.laoDate(e['occurred_at']),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          ...trackingText(
                            '${e['location'] ?? ''}',
                            e['location_i18n'],
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          ...trackingText('${e['description'] ?? ''}', e['description_i18n']),
                          Text(
                            '${t(e['source'] == 'staff' ? 'staff' : 'carrierSource')} · ${t(e['status'])}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DomesticPhotoSelection {
  const DomesticPhotoSelection(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

class _WaybillDraft {
  final number = TextEditingController();
  String carrier = '';
  bool chosen = false;
}

class DomesticWaybillEditor extends StatefulWidget {
  const DomesticWaybillEditor({super.key, required this.language, this.row,
    this.loadFilterBatches, this.callApi, this.linkSource, this.pickPhotos});
  final AppLanguage language;
  final Map<String, dynamic>? row;
  final Map<String, dynamic>? linkSource;
  final Future<List<DomesticPhotoSelection>> Function()? pickPhotos;
  final Future<List<ShipmentBatchOption>> Function()? loadFilterBatches;
  final Future<Map<String, dynamic>> Function(String, Map<String, dynamic>)? callApi;
  @override
  State<DomesticWaybillEditor> createState() => _DomesticWaybillEditorState();
}

class _DomesticWaybillEditorState extends State<DomesticWaybillEditor> with SharedUiTextState, CarrierCatalogState {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController(), _name = TextEditingController(),
    _phone = TextEditingController(), _cargoQuery = TextEditingController(),
    _receipt = TextEditingController(), _reference = TextEditingController();
  String _carrier = '', _kind = 'province', _service = 'domestic';
  String _scope = 'statement', _referenceType = 'ecommerce';
  String _route = '', _year = '', _voyage = '';
  bool _referencePhotos=false;
  bool get _referenceRecord => widget.row?['is_reference_photo']==true;
  bool _carrierChosen = false, _busy = false, _finding = false;
  bool _filtersLoading = false, _filtersFailed = false;
  int _lookupVersion = 0;
  int? _cargo, _cargoCount;
  Map<String, dynamic>? _confirmed;
  List<Map<String, dynamic>> _cargoRows = [];
  List<ShipmentBatchOption> _batches = [];
  final List<_WaybillDraft> _extraWaybills = [];

  @override
  void carrierCatalogChanged() {
    if (!_carrierChosen) _carrier = carrierCatalog.detect(_number.text) ?? '';
    for (final draft in _extraWaybills) {
      if (!draft.chosen) draft.carrier = carrierCatalog.detect(draft.number.text) ?? '';
    }
  }

  final List<DomesticPhotoSelection> _photos = [];
  bool _picking = false;
  String? _message, _owner;
  String t(String key) => domesticText(widget.language, key);
  bool get _valid => mounted && (widget.callApi != null || DomesticTrackingService.currentUserId == _owner);
  Future<Map<String, dynamic>> _call(String action, Map<String, dynamic> body) {
    if (!_valid) throw const DomesticTrackingException('LOGIN_REQUIRED');
    return widget.callApi?.call(action, body) ?? DomesticTrackingService.call(action, body);
  }
  @override
  void initState() {
    super.initState();
    _owner = DomesticTrackingService.currentUserId;
    final row = widget.row ?? widget.linkSource;
    if (row != null) {
      _kind = '${row['delivery_kind']}'; _service = '${row['service_kind']}';
      if (widget.row != null) { _carrier = '${row['carrier'] ?? ''}'; _number.text = '${row['tracking_number'] ?? ''}'; _referencePhotos=_referenceRecord; }
      _name.text = '${row['receiver_name'] ?? ''}'; _phone.text = '${row['receiver_phone'] ?? ''}';
      _cargo = (row['shipment_id'] as num?)?.toInt();
      _scope = '${row['link_scope'] ?? (_cargo == null ? 'standalone' : 'cargo')}';
      _referenceType = '${row['reference_type'] ?? 'ecommerce'}';
      _reference.text = '${row['reference_number'] ?? ''}'; _carrierChosen = widget.row != null;
      if (row['cargo'] is Map) _cargoRows = [Map<String, dynamic>.from(row['cargo'])];
      if (_scope == 'statement' && row['statement'] is Map) {
        _confirmed = Map<String, dynamic>.from(row['statement']);
        _route = '${RouteCatalog.localizedLabel('${_confirmed!['route']}', widget.language)}'; _year = '${_confirmed!['shipment_year']}';
        _voyage = '${_confirmed!['voyage']}'; _receipt.text = '${_confirmed!['receipt_number']}';
      }
    }
    _loadBatches();
  }
  @override
  void dispose() {
    for (final c in [_number, _name, _phone, _cargoQuery, _receipt, _reference, ..._extraWaybills.map((w) => w.number)]) { c.dispose(); }
    super.dispose();
  }
  Future<void> _loadBatches() async {
    if (_filtersLoading) return;
    setState(() { _filtersLoading = true; _filtersFailed = false; });
    try {
      final rows = await (widget.loadFilterBatches?.call() ?? ShipmentFilterOptionsService.instance.listBatches());
      if (_valid) setState(() {
        _batches = rows.where((r) => r.route.trim().isNotEmpty && r.voyage.trim().isNotEmpty && r.year >= 1900 && r.year <= 2200).toList();
        if (!_batches.any((r) => r.route == _route)) { _route = ''; _year = ''; _voyage = ''; _invalidate(); }
        if (!_batches.any((r) => r.route == _route && '${r.year}' == _year)) { _year = ''; _voyage = ''; _invalidate(); }
        if (!_batches.any((r) => r.route == _route && '${r.year}' == _year && r.voyage == _voyage)) { _voyage = ''; _invalidate(); }
      });
    } catch (_) { if (_valid) setState(() => _filtersFailed = true); }
    finally { if (mounted) setState(() => _filtersLoading = false); }
  }
  void _invalidate() { _lookupVersion++; _confirmed = null; _cargoCount = null; _message = null; }
  Future<void> _confirmStatement() async {
    if (_busy || _finding) return;
    if ([_route, _year, _voyage, _receipt.text.trim()].any((v) => v.isEmpty)) {
      setState(() => _message = t('STATEMENT_REQUIRED')); return;
    }
    final version = ++_lookupVersion;
    setState(() { _finding = true; _confirmed = null; _message = null; });
    try {
      final data = await _call('statement_resolve', {'route': _route, 'shipment_year': _year, 'voyage': _voyage, 'receipt_number': _receipt.text.trim()});
      if (!_valid || version != _lookupVersion) return;
      setState(() {
        if (data['statement'] == null) { _message = t('STATEMENT_NOT_FOUND'); return; }
        _confirmed = Map<String, dynamic>.from(data['statement']);
        _receipt.text = '${_confirmed!['receipt_number']}'; _cargoCount = (data['cargo_count'] as num?)?.toInt();
        final cargo = data['cargo'] as List? ?? [];
        _name.text = cargo.isEmpty ? '' : '${cargo.first['consignee_name'] ?? ''}';
        _phone.text = cargo.isEmpty ? '' : '${cargo.first['consignee_phone'] ?? ''}';
      });
    } catch (e) { if (_valid && version == _lookupVersion) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'REQUEST_FAILED')); }
    finally { if (mounted) setState(() => _finding = false); }
  }
  Future<void> _findCargo() async {
    if (_finding || _busy) return;
    final version = ++_lookupVersion; setState(() => _finding = true);
    try {
      final data = await _call('cargo_search', {'query': _cargoQuery.text});
      if (_valid && version == _lookupVersion) setState(() {
        _cargo = null; _cargoRows = (data['cargo'] as List).map((r) => Map<String, dynamic>.from(r)).toList();
        _message = _cargoRows.isEmpty ? t('empty') : null;
      });
    } catch (e) { if (_valid && version == _lookupVersion) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'REQUEST_FAILED')); }
    finally { if (mounted) setState(() => _finding = false); }
  }
  Future<void> _pick() async {
    if (_picking || _busy) return;
    setState(() => _picking = true);
    try {
      if(widget.row==null||_referencePhotos){
        final files=widget.pickPhotos!=null?(await widget.pickPhotos!()).map((p)=>IntakeFile(p.name,p.bytes.length,()async=>p.bytes)).toList():await WaybillIntakeService.pick();
        if(files.isEmpty||!_valid)return;
        WaybillIntakeService.validate(files);
        Map<String,dynamic>? fixed;
        if(_scope=='statement'&&_confirmed!=null)fixed={'link_scope':'statement','statement':_confirmed};
        if(_scope=='cargo'&&_cargo!=null)fixed={'link_scope':'cargo','shipment_id':_cargo};
        if(_scope=='reference'&&_reference.text.trim().isNotEmpty)fixed={'link_scope':'reference','reference':{'reference_type':_referenceType,'reference_number':_reference.text.trim()}};
        if(_referencePhotos&&widget.row!=null)fixed={'parcel_id':widget.row!['id']};
        fixed?.addAll({'receiver_name':_name.text,'receiver_phone':_phone.text,'delivery_kind':_kind,'service_kind':_service});
        if(_referencePhotos&&fixed==null)throw const DomesticTrackingException('STATEMENT_REQUIRED');
        final saved=await Navigator.of(context).push<Map<String,dynamic>>(MaterialPageRoute(builder:(_)=>WaybillIntakeScreen(language:widget.language,files:files,fixedLink:fixed,referenceOnly:_referencePhotos)));
        if(saved!=null&&_valid)Navigator.pop(context,saved);
        return;
      }
      final selected = <DomesticPhotoSelection>[];
      final existing = (widget.row?['photo_count'] as num?)?.toInt() ?? (widget.row?['photo_url'] == null ? 0 : 1);
      if (widget.pickPhotos != null) {
        selected.addAll(await widget.pickPhotos!());
      } else {
        final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['jpg', 'jpeg', 'png', 'webp']);
        if (existing + _photos.length + files.length > 50) throw const DomesticTrackingException('TOO_MANY_PHOTOS');
        var total = _photos.fold<int>(0, (n, p) => n + p.bytes.length);
        for (final file in files) {
          final size = await file.length();
          if (size > 5242880 || total + size > 262144000) throw const DomesticTrackingException('FILE_TOO_LARGE');
          final bytes = await file.readAsBytes(); total += bytes.length;
          selected.add(DomesticPhotoSelection(file.name, bytes));
        }
      }
      if (existing + _photos.length + selected.length > 50) throw const DomesticTrackingException('TOO_MANY_PHOTOS');
      if (selected.any((p) => p.bytes.length > 5242880) || [..._photos, ...selected].fold<int>(0, (n, p) => n + p.bytes.length) > 262144000) throw const DomesticTrackingException('FILE_TOO_LARGE');
      if (_valid) setState(() { _photos.addAll(selected); _message = null; });
    } catch (e) { if (_valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'REQUEST_FAILED')); }
    finally { if (mounted) setState(() => _picking = false); }
  }
  Future<void> _save() async {
    if(_referencePhotos&&!_referenceRecord){await _pick();return;}
    if (_busy || _finding || _picking || !_form.currentState!.validate()) return;
    if (_scope == 'statement' && _confirmed == null) { setState(() => _message = t('STATEMENT_REQUIRED')); return; }
    if (_scope == 'cargo' && _cargo == null) { setState(() => _message = t('CARGO_REQUIRED')); return; }
    setState(() => _busy = true);
    try {
      final stagedBatch=await WaybillIntakeService.stage(_photos.map((p)=>IntakeFile(p.name,p.bytes.length,()async=>p.bytes)).toList());
      if(!_valid)return;
      final data = await _call(widget.row == null ? 'save_batch' : 'save', {
        'id': widget.row?['id'], 'updated_at': widget.row?['updated_at'],
        'link_scope': _scope, 'statement': _scope == 'statement' ? _confirmed : null,
        'reference': _scope == 'reference' ? {'reference_type': _referenceType, 'reference_number': _reference.text} : null,
        'shipment_id': _scope == 'cargo' ? _cargo : null,
        'carrier': _carrier, 'tracking_number': _number.text,
        'delivery_kind': _kind, 'service_kind': _scope == 'reference' && _referenceType == 'ecommerce' ? 'ecommerce' : _service,
        'receiver_name': _name.text, 'receiver_phone': _phone.text,
        if (widget.row == null) 'waybills': [{'carrier': _carrier, 'tracking_number': _number.text}, ..._extraWaybills.map((w) => {'carrier': w.carrier, 'tracking_number': w.number.text})],
        'staged_batch_id': stagedBatch,
      });
      if (_valid) Navigator.pop(context, Map<String, dynamic>.from(widget.row == null ? (data['parcels'] as List).first : data['parcel']));
    } catch (e) { if (_valid) setState(() => _message = t(e is DomesticTrackingException ? e.code : 'REQUEST_FAILED')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Widget _extraWaybill(_WaybillDraft draft) => Container(key: ObjectKey(draft),
    margin: const EdgeInsets.only(bottom: 16), padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(border: Border.all(color: const Color(0xffd9e2ef)), borderRadius: BorderRadius.circular(8)),
    child: Column(children: [
      TextFormField(controller: draft.number, enabled: !_busy, maxLength: 40, decoration: InputDecoration(labelText: t('tracking')),
        validator: (v) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9\s-]{5,39}$').hasMatch(v?.trim() ?? '') ? null : t('INVALID_TRACKING'),
        onChanged: (v) => setState(() { if (!draft.chosen) draft.carrier = carrierCatalog.detect(v) ?? ''; })),
      DropdownButtonFormField<String>(key: ValueKey('extra-${identityHashCode(draft)}-${draft.carrier}'), initialValue: draft.carrier, isExpanded: true,
        decoration: InputDecoration(labelText: t('carrier')),
        items: [DropdownMenuItem(value: '', child: Text(t('selectCarrier'))), ...carrierCatalog.choices(draft.carrier).entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))],
        validator: (v) => !carrierCatalog.active.containsKey(v) ? t('selectCarrier') : null,
        onChanged: _busy ? null : (v) => setState(() { draft.carrier = v!; draft.chosen = v.isNotEmpty; })),
      TextButton.icon(onPressed: _busy ? null : () { setState(() => _extraWaybills.remove(draft)); WidgetsBinding.instance.addPostFrameCallback((_) => draft.number.dispose()); }, icon: const Icon(Icons.remove_circle_outline), label: Text(t('removeWaybill'))),
    ]));

  Widget _choice(String label, String value, List<String> values, ValueChanged<String?> changed) => Padding(
    padding: const EdgeInsets.only(bottom: 16), child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'), initialValue: value, isExpanded: true,
      decoration: InputDecoration(labelText: t(label)),
      items: values.map((v) => DropdownMenuItem(value: v, child: Text(t(v)))).toList(),
      onChanged: _busy ? null : changed,
    ));
  Widget _statementSelector() {
    final routes = _batches.map((r) => r.route).toSet().toList()..sort();
    final years = _batches.where((r) => _route.isEmpty || r.route == _route).map((r) => '${r.year}').toSet().toList()..sort((a,b) => b.compareTo(a));
    final voyages = _batches.where((r) => (_route.isEmpty || r.route == _route) && (_year.isEmpty || '${r.year}' == _year)).map((r) => r.voyage).toSet().toList()
      ..sort((a,b) { final an = int.tryParse(a.replaceAll(RegExp(r'\D'), '')) ?? -1; final bn = int.tryParse(b.replaceAll(RegExp(r'\D'), '')) ?? -1; return an == bn ? a.compareTo(b) : bn.compareTo(an); });
    Widget select(String key, String value, List<String> values, ValueChanged<String> changed) => Padding(
      padding: const EdgeInsets.only(bottom: 12), child: DropdownButtonFormField<String>(
        key: ValueKey('link-$key-$value-${values.join(',')}'), initialValue: values.contains(value) ? value : '', isExpanded: true,
        decoration: InputDecoration(labelText: t(key)),
        items: [DropdownMenuItem(value: '', child: Text(t('any'))), ...values.map((v) => DropdownMenuItem(value: v, child: Text(key == 'route' ? RouteCatalog.localizedLabel(v, widget.language) : key == 'voyage' ? ShipmentPeriodLabels.voyage(v, widget.language) : ShipmentPeriodLabels.year(v, widget.language))))],
        onChanged: _busy || _filtersLoading || values.isEmpty ? null : (v) => setState(() { changed(v ?? ''); _invalidate(); }),
      ));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t('mappingHelp')), const SizedBox(height: 12),
      if (_filtersLoading) Text(t('filtersLoading')),
      if (_filtersFailed) ...[Text(t('filtersFailed')), TextButton(onPressed: _busy ? null : _loadBatches, child: Text(t('retry')))],
      if (!_filtersLoading && !_filtersFailed && _batches.isEmpty) Text(t('filtersEmpty')),
      select('route', _route, routes, (v) { _route = v; _year = ''; _voyage = ''; }),
      select('year', _year, years, (v) { _year = v; _voyage = ''; }),
      select('voyage', _voyage, voyages, (v) => _voyage = v),
      TextFormField(key: const Key('delivery-receipt-number'), controller: _receipt, enabled: !_busy, maxLength: 80,
        decoration: InputDecoration(labelText: t('statementNumber'), hintText: t('exampleStatement')),
        onChanged: (_) => setState(_invalidate), onFieldSubmitted: (_) => _confirmStatement()),
      OutlinedButton(key: const Key('delivery-confirm-statement'), onPressed: _busy || _finding || _filtersLoading ? null : _confirmStatement, child: Text(t('confirmStatement'))),
      if (_confirmed != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('${t('statementConfirmed')}\n${RouteCatalog.localizedLabel('${_confirmed!['route']}', widget.language)} · ${_confirmed!['shipment_year']} / ${_confirmed!['voyage']} · ${_confirmed!['receipt_number']}${_cargoCount == null ? '' : '\n${t('cargoCount')} $_cargoCount'}')),
    ]);
  }
  Widget _cargoSelector() => Column(children: [
    TextField(controller: _cargoQuery, enabled: !_busy, decoration: InputDecoration(labelText: t('cargoSearch')), onSubmitted: (_) => _findCargo()),
    TextButton(onPressed: _finding || _busy ? null : _findCargo, child: Text(t('search'))),
    DropdownButtonFormField<int>(key: ValueKey('cargo-$_cargo-${_cargoRows.length}'), initialValue: _cargo ?? 0, isExpanded: true,
      decoration: InputDecoration(labelText: t('linkCargo')),
      items: [DropdownMenuItem(value: 0, child: Text(t('linkCargo'))), ..._cargoRows.map((r) => DropdownMenuItem(value: (r['id'] as num).toInt(), child: Text('${r['box_number']} · ${r['receipt_number'] ?? r['invoice_number'] ?? ''}', overflow: TextOverflow.ellipsis)))],
      onChanged: _busy ? null : (v) => setState(() {
        _cargo = v == 0 ? null : v; final rows = _cargoRows.where((r) => r['id'] == _cargo);
        _name.text = rows.isEmpty ? '' : '${rows.first['consignee_name'] ?? ''}'; _phone.text = rows.isEmpty ? '' : '${rows.first['consignee_phone'] ?? ''}';
      })),
  ]);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t(widget.row == null ? 'add' : 'edit'))),
    body: Form(key: _form, child: ListView(padding: const EdgeInsets.all(20), children: [
      Text(t('stepStatement'), style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: 12),
      DropdownButtonFormField<String>(key: ValueKey('scope-$_scope'), initialValue: _scope, isExpanded: true,
        decoration: InputDecoration(labelText: t('linkMethod')),
        items: [for (final pair in [['statement','linkStatement'],['reference','linkReference'],['cargo','linkCargo'],if (_scope == 'standalone') ['standalone','linkLegacy']]) DropdownMenuItem(value: pair[0], child: Text(t(pair[1])))],
        onChanged: _busy ? null : (v) => setState(() { _scope = v!; _lookupVersion++; _message = null; })),
      const SizedBox(height: 12),
      if (_scope == 'statement') _statementSelector(),
      if (_scope == 'reference') ...[
        Text(t('referenceHelp')), const SizedBox(height: 12),
        _choice('referenceType', _referenceType, ['ecommerce','local'], (v) => setState(() { _referenceType = v!; if (v == 'ecommerce') _service = 'ecommerce'; })),
        TextFormField(key: const Key('delivery-reference-number'), controller: _reference, enabled: !_busy, maxLength: 80, decoration: InputDecoration(labelText: t('referenceNumber')),
          validator: (v) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ./_-]{0,79}$').hasMatch(v?.trim() ?? '') ? null : t('INVALID_REFERENCE')),
      ],
      if (_scope == 'cargo') _cargoSelector(),
      DropdownButtonFormField<bool>(initialValue:_referencePhotos,decoration:InputDecoration(labelText:intakeText(widget.language,'photoMode')),items:[DropdownMenuItem(value:false,child:Text(intakeText(widget.language,'recognizeWaybill'))),DropdownMenuItem(value:true,child:Text(intakeText(widget.language,'referencePhotos')))],onChanged:_busy||_picking||_referenceRecord?null:(v)=>setState(()=>_referencePhotos=v??false)),
      if(!_referencePhotos)...[
      const SizedBox(height: 20), Text(t('stepWaybill'), style: Theme.of(context).textTheme.titleMedium), Text(t('waybillHelp')), const SizedBox(height: 12),
      TextFormField(key: const Key('delivery-tracking-number'), controller: _number, enabled: !_busy, maxLength: 40, decoration: InputDecoration(labelText: t('tracking')),
        onChanged: (v) => setState(() { if (!_carrierChosen) _carrier = carrierCatalog.detect(v) ?? ''; }),
        validator: (v) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9\s-]{5,39}$').hasMatch(v?.trim() ?? '') ? null : t('INVALID_TRACKING')),
      DropdownButtonFormField<String>(key: ValueKey('carrier-$_carrier'), initialValue: _carrier, isExpanded: true, decoration: InputDecoration(labelText: t('carrier')),
        items: [DropdownMenuItem(value: '', child: Text(t('selectCarrier'))), ...carrierCatalog.choices(_carrier).entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))],
        validator: (v) => (v ?? '').isEmpty || (!carrierCatalog.active.containsKey(v) && v != widget.row?['carrier']) ? t('selectCarrier') : null,
        onChanged: _busy ? null : (v) => setState(() { _carrier = v!; _carrierChosen = v.isNotEmpty; })),
      Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(t('carrierHint'))),
      ..._extraWaybills.map(_extraWaybill),
      if (widget.row == null) OutlinedButton.icon(key: const Key('delivery-add-waybill'), onPressed: _busy || _extraWaybills.length >= 49 ? null : () => setState(() => _extraWaybills.add(_WaybillDraft())), icon: const Icon(Icons.add), label: Text(t('addWaybill'))),
      if (widget.row != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(t('correctionHelp'))),
      ],
      if(_referencePhotos)Text(intakeText(widget.language,'referenceHelp')),
      _choice('kind', _kind, ['city','province'], (v) => setState(() => _kind = v!)),
      _choice('service', _service, ['domestic','inbound','outbound','ecommerce','express'], (v) => setState(() => _service = v!)),
      TextField(controller: _name, enabled: !_busy, readOnly: ['statement','cargo'].contains(_scope), maxLength: 160, decoration: InputDecoration(labelText: t('receiver'))),
      TextField(controller: _phone, enabled: !_busy, readOnly: ['statement','cargo'].contains(_scope), maxLength: 40, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: t('phone'))),
      Text(t('photoHelp')),
      OutlinedButton.icon(key:const Key('delivery-add-reference-photos'),onPressed:_busy||_picking?null:(){setState(()=>_referencePhotos=true);_pick();},icon:const Icon(Icons.image_outlined),label:Text(intakeText(widget.language,'addReferencePhotos'))),
      OutlinedButton.icon(key: const Key('delivery-pick-photos'), onPressed: _busy || _picking ? null : _pick, icon: const Icon(Icons.image_outlined), label: Text(t('photoInput'))),
      for (final photo in _photos) ListTile(title: Text(photo.name), leading: Image.memory(photo.bytes, width: 48, height: 48, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined)), trailing: IconButton(tooltip: t('removePhoto'), icon: const Icon(Icons.close), onPressed: _busy ? null : () => setState(() => _photos.remove(photo)))),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(_message!)),
      if (_busy || _finding) const LinearProgressIndicator(),
      FilledButton(key: const Key('delivery-save'), onPressed: _busy || _finding || _picking ? null : _save, child: Text(_referencePhotos&&!_referenceRecord?intakeText(widget.language,'uploadPhotos'):t('save'))),
    ])),
  );
}

class DomesticEventEditor extends StatefulWidget {
  const DomesticEventEditor({
    super.key,
    required this.language,
    required this.row,
  });
  final AppLanguage language;
  final Map<String, dynamic> row;
  @override
  State<DomesticEventEditor> createState() => _DomesticEventEditorState();
}

class _DomesticEventEditorState extends State<DomesticEventEditor> with SharedUiTextState {
  final _where = TextEditingController(),
      _description = TextEditingController();
  late final TextEditingController _when;
  String _status = 'accepted';
  String? _message;
  bool _busy = false;
  String t(String k) => domesticText(widget.language, k);
  @override
  void initState() {
    super.initState();
    _when = TextEditingController(
      text: DomesticTrackingService.laoDate(
        DateTime.now().toUtc().toIso8601String(),
      ),
    );
  }

  @override
  void dispose() {
    _where.dispose();
    _description.dispose();
    _when.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final time = DateTime.tryParse(
      '${_when.text.trim().replaceAll(' ', 'T')}:00+07:00',
    );
    if (time == null || _description.text.trim().isEmpty) {
      setState(() => _message = t('REQUEST_FAILED'));
      return;
    }
    setState(() => _busy = true);
    try {
      final data = await DomesticTrackingService.call('add_event', {
        'id': widget.row['id'],
        'updated_at': widget.row['updated_at'],
        'occurred_at': time.toUtc().toIso8601String(),
        'location': _where.text,
        'description': _description.text,
        'status': _status,
      });
      if (mounted)
        Navigator.pop(context, Map<String, dynamic>.from(data['parcel']));
    } catch (e) {
      if (mounted)
        setState(
          () => _message = t(
            e is DomesticTrackingException ? e.code : 'REQUEST_FAILED',
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t('manual'))),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextField(
          controller: _when,
          decoration: InputDecoration(
            labelText: t('when'),
            helperText: 'YYYY-MM-DD HH:mm',
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _status,
          isExpanded: true,
          decoration: InputDecoration(labelText: t('status')),
          items: DomesticTrackingService.statuses
              .map((s) => DropdownMenuItem(value: s, child: Text(t(s))))
              .toList(),
          onChanged: _busy ? null : (v) => setState(() => _status = v!),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _where,
          maxLength: 240,
          decoration: InputDecoration(labelText: t('location')),
        ),
        TextField(
          controller: _description,
          maxLength: 1200,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(labelText: t('description')),
        ),
        if (_message != null) Text(_message!),
        if (_busy) const LinearProgressIndicator(),
        FilledButton(onPressed: _busy ? null : _save, child: Text(t('save'))),
      ],
    ),
  );
}



