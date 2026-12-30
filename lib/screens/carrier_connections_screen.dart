import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_language.dart';
import '../core/carrier_connections_text.dart';
import '../models/app_user.dart';
import '../services/carrier_connection_form.dart';
import '../services/carrier_connections.dart';
import '../services/domestic_tracking_service.dart';
import '../services/shared_ui_text_service.dart';
import '../services/supabase_service.dart';
import '../services/waybill_intake_service.dart';

abstract class _AdminPage extends StatefulWidget {
  const _AdminPage({super.key, required this.user, required this.language});

  final AppUser user;
  final AppLanguage language;
}

mixin _AdminState<T extends _AdminPage> on State<T> {
  StreamSubscription<dynamic>? _session;
  bool _revoked = false;

  bool get allowed => !_revoked && widget.user.role == UserRole.admin &&
      widget.user.id.isNotEmpty && widget.user.id == DomesticTrackingService.currentUserId;
  String t(String key) => connectionText(widget.language, key);
  Widget get denied => Scaffold(
    appBar: AppBar(title: Text(t('title'))),
    body: Center(child: Text(t('FORBIDDEN'))),
  );

  @override
  void initState() {
    super.initState();
    if (!allowed) return;
    _session = SupabaseService.client.auth.onAuthStateChange.listen((_) {
      if (mounted && !allowed) revoke();
    });
  }

  void revoke() {
    if (mounted) setState(() => _revoked = true);
  }

  String error(Object e) {
    final code = e is DomesticTrackingException ? e.code : 'REQUEST_FAILED';
    if (code == 'FORBIDDEN' || code == 'LOGIN_REQUIRED') revoke();
    return t(code);
  }

  @override
  void dispose() {
    _session?.cancel();
    super.dispose();
  }
}

class CarrierConnectionsScreen extends _AdminPage {
  const CarrierConnectionsScreen({super.key, required super.user, required super.language});

  @override
  State<CarrierConnectionsScreen> createState() => _ConnectionsState();
}

class _ConnectionsState extends State<CarrierConnectionsScreen>
    with SharedUiTextState, _AdminState {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void revoke() {
    _rows.clear();
    super.revoke();
  }

  Future<void> _load() async {
    if (!allowed || _loading) return;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final data = await CarrierConnections.call('list');
      if (!mounted || !allowed) return;
      _rows = (data['carriers'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map)).toList();
    } catch (e) {
      if (mounted) _message = error(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit([Map<String, dynamic>? row]) async {
    if (!allowed || _loading) return;
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _CarrierEditor(
        user: widget.user, language: widget.language,
        row: row ?? const {},
        codes: _rows.map((r) => '${r['code']}').toSet(),
      ),
    ));
    if (!mounted || !allowed) return;
    if (saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('saved'))));
    }
    await _load();
  }

  Future<void> _test(Map<String, dynamic> row) async {
    if (!allowed || _loading) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ConnectionTest(
        user: widget.user, language: widget.language,
        code: '${row['code']}', name: '${row['name']}',
      ),
    );
  }

  Widget _item(Map<String, dynamic> row) {
    final count = (row['samples'] as List? ?? []).length;
    final patterns = (row['patterns'] as List? ?? []).length;
    final configured = '${row['config']?['endpoint'] ?? ''}'.isNotEmpty;
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          enabled: !_loading,
          onTap: () => _edit(row),
          trailing: const Icon(Icons.chevron_right),
          title: Text('${row['name']} · ${row['code']}'),
          subtitle: Text([
            [if (row['builtin'] == true) t('builtin'), t('${row['mode']}')].join(' · '),
            "${t('samples')} $count · ${t('patterns')} $patterns",
          ].join('\n')),
        ),
        if (configured)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _loading ? null : () => _test(row),
              child: Text(t('test')),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!allowed) return denied;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('title')),
        actions: [
          IconButton(
            tooltip: t('reload'), icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: SafeArea(child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Text(t('guide')),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _loading || _message != null ? null : () => _edit(),
              icon: const Icon(Icons.add), label: Text(t('add')),
            ),
            const SizedBox(height: 12),
            if (_loading) const LinearProgressIndicator(),
            if (_message != null) ...[
              Text(_message!),
              TextButton(onPressed: _load, child: Text(t('retry'))),
            ],
            for (final row in _rows) _item(row),
          ],
        ),
      )),
    );
  }
}

class _ConnectionTest extends _AdminPage {
  const _ConnectionTest({
    required super.user, required super.language,
    required this.code, required this.name,
  });
  final String code, name;

  @override
  State<_ConnectionTest> createState() => _TestState();
}

class _TestState extends State<_ConnectionTest> with _AdminState {
  String _number = '';
  String? _result;
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || !allowed) return;
    final number = normalizedTracking(_number);
    if (!RegExp(r'^[A-Z0-9][A-Z0-9-]{5,39}$').hasMatch(number)) {
      setState(() => _result = t('INVALID_TRACKING'));
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final response = await CarrierConnections.call('test', {
        'code': widget.code, 'tracking_number': number,
      });
      if (!mounted || !allowed) return;
      final count = '${response['event_count']}';
      final status = t('${response['status']}');
      _result = "${t('tested').replaceAll('{n}', count)} · $status";
    } catch (e) {
      if (mounted) _result = error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(allowed ? widget.name : t('FORBIDDEN')),
    content: !allowed ? null : Column(mainAxisSize: MainAxisSize.min, children: [
      Text(t('testHelp')),
      TextFormField(
        enabled: !_busy, maxLength: 40,
        decoration: InputDecoration(labelText: t('tracking')),
        onChanged: (v) => setState(() {
          _number = v;
          _result = null;
        }),
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_result != null) Text(_result!),
    ]),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context), child: Text(t('close')),
      ),
      if (allowed) FilledButton(
        onPressed: _busy ? null : _run, child: Text(t('test')),
      ),
    ],
  );
}

class _CarrierEditor extends _AdminPage {
  const _CarrierEditor({
    required super.user, required super.language, required this.row, required this.codes,
  });
  final Map<String, dynamic> row;
  final Set<String> codes;

  @override
  State<_CarrierEditor> createState() => _EditorState();
}

class _EditorState extends State<_CarrierEditor> with SharedUiTextState, _AdminState {
  late final CarrierConnectionForm _form = CarrierConnectionForm.fromRow(widget.row);
  final _apiKey = TextEditingController();
  final _photos = <Map<String, String>, IntakeFile>{};
  final _errors = <Map<String, String>, String>{};
  bool _dirty = false, _saving = false, _scanning = false, _cancel = false;
  bool _verifySamples = false, _reviewed = false;
  String _progress = '';
  String? _message;
  bool get _busy => _scanning || _saving;

  @override
  void revoke() {
    _apiKey.clear();
    _photos.clear();
    super.revoke();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _photos.clear();
    super.dispose();
  }

  void _changed({bool sample = false}) {
    if (sample || !_dirty || _message != null) {
      setState(() {
        _dirty = true;
        _message = null;
        if (sample) {
          _verifySamples = true;
          _reviewed = false;
        }
      });
    }
  }

  void _update(VoidCallback change, {bool sample = false}) {
    setState(change);
    _changed(sample: sample);
  }

  Future<void> _discard() async {
    if (_busy || !_dirty) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(t('discard')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('close'))),
        ],
      ),
    );
    if (mounted && discard == true) Navigator.pop(context, false);
  }

  String _code() {
    final code = _form.normalizedCode;
    if (!CarrierCatalog.codeFormat.hasMatch(code)) {
      throw const DomesticTrackingException('INVALID_CARRIER');
    }
    if (_form.version == 0 && widget.codes.contains(code)) {
      throw const DomesticTrackingException('changedCode');
    }
    return code;
  }

  Future<void> _save() async {
    if (_busy || !allowed) return;
    if (_verifySamples && _form.samples.isNotEmpty && !_reviewed) {
      setState(() => _message = t('review'));
      return;
    }
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      _code();
      final payload = _form.payload(key: _apiKey.text);
      final result = await CarrierConnections.call('save', payload);
      if (result['ok'] != true) throw const DomesticTrackingException('REQUEST_FAILED');
      CarrierConnections.saved.value++;
      if (!mounted || !allowed) return;
      _apiKey.clear();
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _message = error(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addSample({Map<String, String>? row, IntakeFile? file, String? problem}) {
    final draft = row ?? {'number': '', 'brand': ''};
    _update(() {
      _form.samples.add(draft);
      if (file != null) _photos[draft] = file;
      if (problem != null) _errors[draft] = problem;
    }, sample: true);
  }

  Future<void> _scan(CarrierSampleMode mode) async {
    if (_busy || !allowed) return;
    setState(() {
      _cancel = false;
      _scanning = true;
      _progress = '';
      _message = null;
    });
    try {
      final code = _code();
      final files = await WaybillIntakeService.pick();
      if (!mounted || !allowed || _cancel) return;
      if (files.length + _form.samples.length > 40) {
        throw const DomesticTrackingException('INVALID_SAMPLE');
      }
      for (var i = 0; i < files.length; i++) {
        if (!mounted || !allowed || _cancel) break;
        if (_form.samples.length >= 40) throw const DomesticTrackingException('INVALID_SAMPLE');
        setState(() => _progress = '${i + 1}/${files.length}');
        final file = files[i];
        List<Map<String, String>> candidates;
        try {
          candidates = await scanCarrierSample(
            file, code, widget.user.id, mode,
            cancelled: () => !mounted || !allowed || _cancel,
          );
        } catch (e) {
          if (!mounted || !allowed || _cancel) break;
          final problem = error(e);
          if (!allowed) break;
          _addSample(file: file, problem: problem);
          if (e is DomesticTrackingException && const {
            'TOO_MANY_REQUESTS', 'RATE_LIMITED', 'OCR_RATE_LIMIT', 'OCR_AUTH',
            'OCR_NOT_CONFIGURED', 'OCR_MODEL', 'OCR_QUOTA',
          }.contains(e.code)) break;
          continue;
        }
        if (!mounted || !allowed || _cancel) break;
        if (candidates.isEmpty) {
          final key = mode == CarrierSampleMode.ai ? 'aiScanFailure' : 'scanFailure';
          _addSample(file: file, problem: t(key));
        } else {
          for (final row in candidates) {
            if (_form.samples.length >= 40) throw const DomesticTrackingException('INVALID_SAMPLE');
            _addSample(row: row, file: file);
          }
        }
      }
    } catch (e) {
      if (mounted) _message = error(e);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _preview(IntakeFile file) async {
    try {
      final data = await file.readBytes();
      if (!mounted || !allowed) return;
      await showDialog<void>(context: context, builder: (_) => Dialog(
        child: InteractiveViewer(
          maxScale: 6,
          child: Image.memory(
            data,
            errorBuilder: (_, __, ___) => Text(t('INVALID_IMAGE')),
          ),
        ),
      ));
    } catch (_) {
      if (mounted) setState(() => _message = t('INVALID_IMAGE'));
    }
  }

  Widget _field(
    String label, String value, ValueChanged<String> write, {
    int? limit, String? hint, bool readOnly = false, bool sample = false,
    bool multiline = false, TextInputType? keyboard,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      key: ValueKey(label),
      enabled: !_busy, readOnly: readOnly,
      initialValue: value, maxLength: limit, maxLines: multiline ? 3 : 1,
      autocorrect: false, enableSuggestions: false,
      keyboardType: keyboard,
      decoration: InputDecoration(
        labelText: t(label), hintText: hint, counterText: '',
      ),
      onChanged: (value) {
        write(value);
        _changed(sample: sample);
      },
    ),
  );

  Widget _hint(String key) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    child: Text(t(key), style: Theme.of(context).textTheme.bodySmall),
  );

  Widget _title(String label) => Text(
    label, style: Theme.of(context).textTheme.titleMedium,
  );

  Widget _section(List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );

  Widget _identity() => _section([
    SwitchListTile(
      contentPadding: EdgeInsets.zero, value: _form.active, title: Text(t('active')),
      onChanged: _busy ? null : (v) => _update(() => _form.active = v),
    ),
    _field('code', _form.code, (v) => _form.code = v,
        readOnly: _form.version != 0, limit: 24, hint: 'ABC_EXPRESS',
        sample: _form.samples.isNotEmpty),
    if (_form.version == 0) _hint('codeHelp'),
    _field('name', _form.name, (v) => _form.name = v, limit: 80),
    _field('aliases', _form.aliases, (v) => _form.aliases = v, multiline: true),
    _field('official', _form.official, (v) => _form.official = v,
        limit: 1024, keyboard: TextInputType.url,
        hint: 'https://example.com/track/{tracking}'),
    _hint('officialHelp'),
  ]);

  Widget _dropdown(
    String key, String value, Map<String, String> labels, ValueChanged<String> change,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: DropdownButtonFormField<String>(
      key: ValueKey(key), initialValue: value, isExpanded: true,
      decoration: InputDecoration(labelText: t(key)),
      items: [
        for (final entry in labels.entries)
          DropdownMenuItem(value: entry.key, child: Text(entry.value)),
      ],
      onChanged: _busy ? null : (v) {
        if (v != null) _update(() => change(v));
      },
    ),
  );

  Widget _apiField(String field) => _field(
    field, _form.fields[field]!, (v) => _form.fields[field] = v,
    limit: field == 'endpoint' ? 1024 : field == 'number_field' ? 64 : 120,
    hint: field == 'endpoint'
        ? 'https://example.com/api/track/{tracking}'
        : carrierApiFields[field],
    keyboard: field == 'endpoint' ? TextInputType.url : null,
  );

  Widget _status(Map<String, String> row) => Column(
    key: ObjectKey(row),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      _field('statusFrom', row['source']!, (v) => row['source'] = v, limit: 80),
      _dropdown('statusTo', row['target']!, {
        for (final status in DomesticTrackingService.statuses) status: t(status),
      }, (v) => row['target'] = v),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: _busy ? null : () => _update(() => _form.mappings.remove(row)),
          child: Text(t('remove')),
        ),
      ),
    ],
  );

  Widget _api() => _section([
    _title(t('api')),
    _hint('apiHelp'),
    SwitchListTile(
      contentPadding: EdgeInsets.zero, value: _form.enabled,
      title: Text(t('enabled')),
      onChanged: _busy ? null : (v) => _update(() => _form.enabled = v),
    ),
    _apiField('endpoint'),
    _dropdown('method', _form.method, const {'GET': 'GET', 'POST': 'POST'},
        (v) => _form.method = v),
    _apiField('number_field'),
    _hint('fieldHelp'),
    _dropdown('auth', _form.auth, {
      'none': t('none'), 'bearer': 'Bearer', 'header': t('header'),
    }, (v) {
      _form.auth = v;
      if (v == 'none') _apiKey.clear();
    }),
    if (_form.auth == 'header') ...[_apiField('header'), _hint('headerHelp')],
    if (_form.auth != 'none') ...[
      const SizedBox(height: 12),
      TextFormField(
        key: const Key('carrier-api-key'),
        controller: _apiKey,
        enabled: !_busy && !_form.clearKey,
        decoration: InputDecoration(labelText: t('key')),
        obscureText: true, autocorrect: false, enableSuggestions: false,
        enableIMEPersonalizedLearning: false, autofillHints: null,
        onChanged: (_) => _changed(),
      ),
      _hint('keyHelp'),
    ],
    if (_form.hasKey) ...[
      _hint('keepKey'),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero, value: _form.clearKey,
        title: Text(t('clearKey')),
        onChanged: _busy ? null : (v) => _update(() {
          _form.clearKey = v == true;
          if (_form.clearKey) _apiKey.clear();
        }),
      ),
    ],
    ExpansionTile(
      maintainState: true,
      tilePadding: EdgeInsets.zero,
      title: _title(t('mapping')),
      children: [
        _hint('mappingHelp'),
        for (final key in carrierApiFields.keys.where((k) => k.endsWith('_path')))
          _apiField(key),
        for (final row in _form.mappings) _status(row),
        OutlinedButton.icon(
          onPressed: _busy || _form.mappings.length >= 100 ? null :
              () => _update(() => _form.mappings.add({'source': '', 'target': 'unknown'})),
          icon: const Icon(Icons.add), label: Text(t('statusAdd')),
        ),
      ],
    ),
  ]);

  Widget _sample(Map<String, String> row, int index) {
    final photo = _photos[row];
    final problem = _errors[row];
    return Column(
      key: ObjectKey(row),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Row(children: [
          Text('$index'),
          if (photo != null) Expanded(
            child: TextButton.icon(
              onPressed: _busy ? null : () => _preview(photo),
              icon: const Icon(Icons.image_outlined),
              label: Text("${t('photo')} · ${photo.name}", overflow: TextOverflow.ellipsis),
            ),
          ) else const Spacer(),
          IconButton(
            tooltip: t('remove'), icon: const Icon(Icons.remove_circle_outline),
            onPressed: _busy ? null : () => _update(() {
              _form.samples.remove(row);
              _photos.remove(row);
              _errors.remove(row);
            }, sample: true),
          ),
        ]),
        if (problem != null) Text(problem, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        _field('tracking', row['number']!, (v) {
          row['number'] = v;
          _errors.remove(row);
        }, limit: 40, sample: true),
        _field('brand', row['brand']!, (v) => row['brand'] = v, limit: 60, sample: true),
      ],
    );
  }

  Widget _samples() => _section([
    _title("${t('samples')} · ${_form.samples.length}/40"),
    _hint('sampleHelp'),
    _hint('sampleGuide'),
    if (widget.row['patterns'] is List)
      Text("${t('patterns')} · ${widget.row['patterns'].length}"),
    for (final (i, row) in _form.samples.indexed) _sample(row, i + 1),
    const SizedBox(height: 12),
    Text(t('aiNotice')),
    const SizedBox(height: 8),
    Wrap(spacing: 8, children: [
      OutlinedButton.icon(
        onPressed: _busy || _form.samples.length >= 40
            ? null : () => _scan(CarrierSampleMode.barcode),
        icon: const Icon(Icons.image_outlined),
        label: Text(t('scan')),
      ),
      OutlinedButton.icon(
        onPressed: _busy || _form.samples.length >= 40
            ? null : () => _scan(CarrierSampleMode.ai),
        icon: const Icon(Icons.image_outlined),
        label: Text(t('aiScan')),
      ),
      OutlinedButton.icon(
        onPressed: _busy || _form.samples.length >= 40 ? null : () => _addSample(),
        icon: const Icon(Icons.add),
        label: Text(t('manual')),
      ),
    ]),
    if (_verifySamples && _form.samples.isNotEmpty) ...[
      _hint('review'),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(t('verified')),
        value: _reviewed,
        onChanged: _busy ? null : (v) => setState(() => _reviewed = v == true),
      ),
    ],
  ]);

  @override
  Widget build(BuildContext context) {
    if (!allowed) return denied;
    return PopScope<bool>(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _discard();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.row['name'] as String? ?? t('add'))),
        body: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [_identity(), _samples(), _api()]),
            )),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_message!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (_busy) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: _scanning ? TextButton(
                onPressed: _cancel ? null : () => setState(() => _cancel = true),
                child: Text("$_progress · ${t('cancel')}"),
              ) : FilledButton(
                onPressed: _busy ? null : _save, child: Text(t('save')),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
