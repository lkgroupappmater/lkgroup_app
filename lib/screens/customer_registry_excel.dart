import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState, FunctionException;

import '../core/app_language.dart';
import '../services/domestic_tracking_service.dart';
import '../services/supabase_service.dart';

typedef _Row = Map<String, dynamic>;
typedef RegistryWorkbook = ({String name, int size, Future<Uint8List> Function() readBytes});

/// Keep the workbook in memory between preview and approval. The server
/// validates the same bytes and checks the live registry again on apply.
class RegistryExcelFiles {
  const RegistryExcelFiles();

  Future<RegistryWorkbook?> pick() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['xlsx']);
    if (file == null) return null;
    return (name: file.name, size: await file.length(), readBytes: file.readAsBytes);
  }

  Future<bool> save(String name, Uint8List bytes) async {
    final saved = await FilePicker.saveFile(
      fileName: name, bytes: bytes, type: FileType.custom, allowedExtensions: ['xlsx'],
      mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
    return saved != null;
  }
}

class CustomerRegistryExcel extends StatefulWidget {
  const CustomerRegistryExcel({
    super.key, required this.language, required this.files, this.request,
  });

  final AppLanguage language;
  final RegistryExcelFiles files;
  final Future<_Row> Function(_Row)? request;

  @override
  State<CustomerRegistryExcel> createState() => _CustomerRegistryExcelState();
}

class _ExcelFailure implements Exception {
  const _ExcelFailure(this.message);
  final String message;
}

class _CustomerRegistryExcelState extends State<CustomerRegistryExcel> {
  static const _maxBytes = 5 * 1024 * 1024;
  final _reason = TextEditingController();
  final _scroll = ScrollController();
  late final String? _owner;
  StreamSubscription<AuthState>? _auth;
  String? _file, _token, _name, _message;
  bool _busy = false, _reviewed = false, _expired = false;
  List<_Row> _changes = [], _errors = [];

  String t(String ko, String en, String lo) => switch (widget.language) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };

  bool get _valid => mounted && !_expired && (_owner != null || widget.request != null) &&
      DomesticTrackingService.currentUserId == _owner;
  bool get _ready => _file != null && _token != null && _changes.isNotEmpty && _errors.isEmpty;
  bool get _canApply => _valid && !_busy && _ready && _reviewed &&
      _reason.text.trim().isNotEmpty && _reason.text.trim().length <= 500;

  @override
  void initState() {
    super.initState();
    _owner = DomesticTrackingService.currentUserId;
    if (widget.request == null && SupabaseService.isReady) {
      _auth = SupabaseService.client.auth.onAuthStateChange.listen((event) {
        if (event.session?.user.id != _owner) _expire();
      }, onError: (_) => _expire());
    }
  }

  void _clearPreview() {
    _file = _token = _name = null;
    _changes = [];
    _errors = [];
    _reviewed = false;
    _reason.clear();
  }

  void _expire() {
    if (!mounted || _expired) return;
    setState(() {
      _clearPreview();
      _expired = true;
      _message = null;
    });
  }

  @override
  void dispose() {
    _auth?.cancel();
    _file = _token = _name = null;
    _changes = [];
    _errors = [];
    _reason.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _failure => t(
    '처리 결과를 확인할 수 없습니다. 최신 자료를 다시 확인해 주세요.',
    'Could not verify the result. Check the latest records before trying again.',
    'ບໍ່ສາມາດກວດສອບຜົນໄດ້. ກະລຸນາກວດຂໍ້ມູນຫຼ້າສຸດອີກຄັ້ງ.',
  );

  _ExcelFailure _serverError(dynamic details) {
    if (details is String) {
      try {
        details = jsonDecode(details);
      } on FormatException {
        return _ExcelFailure(_failure);
      }
    }
    final error = details is Map ? details['error'] : null;
    return _ExcelFailure(error is String && error.trim().isNotEmpty ? error : _failure);
  }

  Future<_Row> _request(String action, [_Row fields = const {}]) async {
    if (!_valid) throw _ExcelFailure(_failure);
    final body = {'action': action, 'lang': widget.language.code, ...fields};
    final request = widget.request;
    final _Row result;
    try {
      if (request != null) {
        result = await request(body);
      } else {
        final response = await SupabaseService.client.functions.invoke('customer-registry-excel', body: body);
        if (response.status < 200 || response.status >= 300) throw _serverError(response.data);
        result = _Row.from(response.data as Map);
      }
    } on FunctionException catch (error) {
      throw _serverError(error.details);
    }
    if (!_valid) throw _ExcelFailure(_failure);
    if (result['error'] != null || result['success'] == false || result['ok'] == false) {
      throw _serverError(result);
    }
    return result;
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_valid) return;
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _message = null; });
    try {
      await operation();
    } catch (error) {
      if (!_valid) return;
      // A stale or uncertain write cannot be repeated with a previous approval.
      _clearPreview();
      _message = error is _ExcelFailure ? error.message : _failure;
    } finally {
      if (mounted) {
        if (!_valid) _expire();
        setState(() => _busy = false);
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }
    }
  }

  Future<void> _download() async {
    final data = await _request('export');
    final name = data['filename'] as String;
    final bytes = base64Decode(data['file'] as String);
    if (bytes.isEmpty || !name.toLowerCase().endsWith('.xlsx') || name.contains(RegExp(r'[\\/]'))) {
      throw _ExcelFailure(_failure);
    }
    if (!_valid || !await widget.files.save(name, bytes) || !_valid) return;
    final count = data['count'] as int, candidates = data['candidates'] as int;
    _message = t(
      '고객 $count건을 저장했습니다. 중복 후보 $candidates건',
      'Saved $count customers. Duplicate candidates: $candidates',
      'ບັນທຶກລູກຄ້າ $count ລາຍການແລ້ວ. ອາດຊ້ຳກັນ $candidates ລາຍການ',
    );
  }

  Future<void> _preview() async {
    final picked = await widget.files.pick();
    if (picked == null || !_valid) return;
    _clearPreview();
    final invalid = _ExcelFailure(t(
      '5 MB 이하의 .xlsx 파일을 선택해 주세요.',
      'Choose an .xlsx file up to 5 MB.',
      'ເລືອກໄຟລ໌ .xlsx ບໍ່ເກີນ 5 MB.',
    ));
    if (!picked.name.toLowerCase().endsWith('.xlsx') || picked.size <= 0 || picked.size > _maxBytes) {
      throw invalid;
    }
    final bytes = await picked.readBytes();
    if (!_valid) return;
    if (bytes.isEmpty || bytes.length > _maxBytes) throw invalid;
    final file = base64Encode(bytes);
    final data = await _request('preview', {'file': file});
    if (!_valid) return;
    List<_Row> rows(String key) => (data[key] as List).map((item) => _Row.from(item as Map)).toList();
    _errors = rows('errors');
    _changes = rows('changes');
    _name = picked.name;
    if (_errors.isNotEmpty || _changes.isEmpty) return;
    final token = data['token'];
    if (token is! String || token.trim().isEmpty ||
        _changes.any((r) => !['edit', 'merge'].contains(r['action']) ||
          r['code'] is! String || r['new_name'] is! String || r['new_phone'] is! String ||
          (r['action'] == 'merge' && (r['target'] is! String || r['target'] == '')))) {
      throw _ExcelFailure(_failure);
    }
    _token = token;
    _file = file;
  }

  Future<void> _apply() async {
    if (!_canApply) return;
    await _run(() async {
      final response = await _request('apply', {
        'file': _file, 'token': _token, 'confirmed': true, 'reason': _reason.text.trim(),
      });
      if (!_valid) return;
      final edits = response['updated_count'] as int, merges = response['merged_count'] as int;
      final links = response['moved_sources'] as int;
      if (edits < 0 || merges < 0 || edits + merges == 0 || links < 0) throw _ExcelFailure(_failure);
      _clearPreview();
      Navigator.pop(context, t(
        '수정 $edits건 · 통합 $merges건 · 연결 이동 $links건 완료',
        'Updated $edits · Merged $merges · Moved $links links',
        'ແກ້ໄຂ $edits · ລວມ $merges · ຍ້າຍການເຊື່ອມໂຍງ $links ລາຍການ',
      ));
    });
  }

  Widget _intro() {
    final merges = _changes.where((r) => r['action'] == 'merge').length;
    final edits = _changes.length - merges;
    final errors = _errors.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_name == null) ...[
        Text(t(
          '1. 전체 고객 목록을 내려받으세요. ‘고객 ID’ 시트의 ‘검토 그룹’과 Remark 열로 정렬하거나 필터링해 중복 후보를 확인하세요.',
          '1. Download all customers from the database. On the “고객 ID” sheet, sort or filter by “검토 그룹” and Remark to review possible matches.',
          '1. ດາວໂຫຼດລູກຄ້າທັງໝົດຈາກຖານຂໍ້ມູນ. ໃນຊີດ “고객 ID” ໃຫ້ຈັດລຽງ ຫຼື ກັ່ນຕອງຕາມກຸ່ມຊ້ຳ “검토 그룹” ແລະ Remark ເພື່ອກວດສອບ.',
        )),
        const SizedBox(height: 8),
        Text(t(
          '2. 바꿀 항목만 E열 ‘수정 이름’ 또는 F열 ‘수정 연락처’에 입력하세요. 빈칸은 기존 값을 유지합니다. 번호를 추가하려면 기존 번호 / 새 번호를 함께 적으세요. 새 번호만 적으면 기존 번호가 바뀝니다.',
          '2. Edit only the new name (E) or phone (F) where needed. Blank cells keep the original. A new number replaces the old one. To add a number, enter old / new.',
          '2. ປ້ອນຊື່ (E) ຫຼື ເບີໂທໃໝ່ (F) ສະເພາະທີ່ຕ້ອງການແກ້. ຊ່ອງຫວ່າງຈະຄົງຄ່າເດີມ. ເບີໃໝ່ຈະແທນເບີເກົ່າ. ຖ້າຈະເພີ່ມເບີ ໃຫ້ປ້ອນ ເບີເກົ່າ / ເບີໃໝ່.',
        )),
        const SizedBox(height: 8),
        Text(t(
          '3. 통합할 때는 없어질 ID 행의 G열 ‘통합할 대표 ID’에만 남길 가장 작은 LK 번호를 입력하세요. 같은 ID의 수정과 통합은 따로 진행하세요.',
          '3. For a merge, enter the lowest LK code to keep in column G (“통합할 대표 ID”) only on the rows being retired. Edit and merge the same ID separately.',
          '3. ເມື່ອລວມ ID ໃຫ້ປ້ອນເລກ LK ນ້ອຍສຸດທີ່ຈະເກັບໃນຖັນ G “통합할 대표 ID” ສະເພາະແຖວຂອງ ID ທີ່ຈະຢຸດໃຊ້. ແຍກການແກ້ໄຂ ແລະ ການລວມ ID ດຽວກັນ.',
        )),
      ],
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (_name == null)
          OutlinedButton(key: const Key('registry-download'), onPressed: _busy ? null : () => _run(_download),
            child: Text(t('고객 ID 전체 다운로드', 'Download customer list', 'ດາວໂຫຼດລາຍຊື່ລູກຄ້າ'))),
        FilledButton(key: const Key('registry-upload'), onPressed: _busy ? null : () => _run(_preview),
          child: Text(t('엑셀 업로드 및 미리보기', 'Upload and preview', 'ອັບໂຫຼດ ແລະ ເບິ່ງກ່ອນ'))),
        if (_name != null)
          TextButton(onPressed: _busy ? null : () => setState(_clearPreview),
            child: Text(t('검토 취소', 'Discard preview', 'ຍົກເລີກການກວດ'))),
      ]),
      if (_busy) const LinearProgressIndicator(),
      if (_message != null) Text(_message!, semanticsLabel: _message),
      if (_name != null) ...[
        const Divider(),
        Text(_name!, style: Theme.of(context).textTheme.titleMedium),
        Text(t('수정 $edits건 · 통합 $merges건 · 오류 $errors건',
          'Edits $edits · Merges $merges · Errors $errors',
          'ແກ້ໄຂ $edits · ລວມ $merges · ຜິດພາດ $errors')),
        if (errors > 0)
          Text(t('오류가 있어 전체 반영이 차단됐습니다. 파일을 수정한 후 다시 올려 주세요.',
            'No changes can be applied. Fix all errors and upload again.',
            'ຍັງບັນທຶກບໍ່ໄດ້. ແກ້ໄຂຂໍ້ຜິດພາດທັງໝົດແລ້ວອັບໂຫຼດອີກຄັ້ງ.'),
            style: TextStyle(color: Theme.of(context).colorScheme.error))
        else if (_changes.isEmpty)
          Text(t('변경 내용이 없습니다.', 'No changes found.', 'ບໍ່ມີການປ່ຽນແປງ.')),
        if (merges > 0)
          Text(t(
            '통합하면 회원 계정과 화물 연결이 가장 작은 대표 ID로 이동하고 연락처가 합쳐집니다. 같은 고객인지 꼭 확인하세요.',
            'Merging moves account and shipment links to the lowest ID and combines the contacts there. Verify that the IDs belong to the same customer.',
            'ການລວມຈະຍ້າຍການເຊື່ອມໂຍງບັນຊີ ແລະ ສິນຄ້າໄປຫາ ID ນ້ອຍສຸດ ແລະ ລວມເບີໂທໄວ້ນຳກັນ. ກວດວ່າເປັນລູກຄ້າຄົນດຽວກັນ.',
          ), style: const TextStyle(fontWeight: FontWeight.bold)),
      ],
    ]);
  }

  String _rowLabel(_Row row) => t('${row['row']}행', 'Row ${row['row']}', 'ແຖວ ${row['row']}');

  Widget _change(_Row row) {
    final merge = row['action'] == 'merge';
    final label = merge ? t('통합', 'Merge', 'ລວມ') : t('수정', 'Edit', 'ແກ້ໄຂ');
    String contact(String prefix) => [row['${prefix}name'], row['${prefix}phone']]
        .whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_rowLabel(row)} · $label · ${row['code']}', style: Theme.of(context).textTheme.titleMedium),
        Text('${t('현재', 'Current', 'ປັດຈຸບັນ')}  ${contact('')}'),
        if (merge) Text('${t('대표 ID', 'Keep', 'ID ທີ່ເກັບ')}  ${row['target']} · ${contact('target_')}'),
        Text('${t('반영 후', 'Result', 'ຫຼັງບັນທຶກ')}  ${contact('new_')}', style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(t('연결 화물 ${row['shipments']}건 · 회원 ${row['members']}명',
          'Shipments ${row['shipments']} · Members ${row['members']}',
          'ສິນຄ້າ ${row['shipments']} · ສະມາຊິກ ${row['members']}')),
      ],
    )));
  }

  Widget _approval() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const SizedBox(height: 12),
    TextField(
      key: const Key('registry-reason'), controller: _reason, enabled: !_busy, maxLength: 500,
      decoration: InputDecoration(border: const OutlineInputBorder(),
        labelText: t('변경 사유 (필수)', 'Reason (required)', 'ເຫດຜົນ (ຈຳເປັນ)')),
      onChanged: (_) => setState(() => _reviewed = false),
    ),
    CheckboxListTile(
      key: const Key('registry-confirm'), contentPadding: EdgeInsets.zero, value: _reviewed,
      onChanged: _busy ? null : (value) => setState(() => _reviewed = value == true),
      title: Text(t('변경 내용과 통합 대상을 확인했으며 전체 반영을 승인합니다.',
        'I have reviewed the changes and any merges and approve applying them.',
        'ຂ້ອຍກວດການປ່ຽນແປງ ແລະ ລາຍການລວມແລ້ວ ແລະ ອະນຸມັດໃຫ້ບັນທຶກ.')),
    ),
    FilledButton(key: const Key('registry-apply'), onPressed: _canApply ? _apply : null,
      child: Text(t('승인 후 전체 반영', 'Apply approved changes', 'ບັນທຶກລາຍການທີ່ອະນຸມັດ'))),
  ]);

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy || _expired,
    child: Scaffold(
      appBar: AppBar(title: Text(t('고객 ID 엑셀 관리', 'Customer ID Excel', 'Excel ID ລູກຄ້າ'))),
      body: SafeArea(child: !_valid
        ? Center(child: Text(t('다시 로그인해 주세요.', 'Please sign in again.', 'ກະລຸນາເຂົ້າລະບົບອີກຄັ້ງ.')))
        : ListView.builder(
            controller: _scroll, padding: const EdgeInsets.all(16),
            itemCount: 1 + _errors.length + _changes.length + (_ready ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == 0) return _intro();
              if (index <= _errors.length) {
                final row = _errors[index - 1];
                final detail = [if (row['row'] != 0) _rowLabel(row), row['code'], row['message']]
                    .whereType<String>().where((s) => s.isNotEmpty).join(' · ');
                return Text(detail,
                  style: TextStyle(color: Theme.of(context).colorScheme.error));
              }
              final n = index - 1 - _errors.length;
              if (n < _changes.length) return _change(_changes[n]);
              return _approval();
            },
          )),
    ),
  );
}
