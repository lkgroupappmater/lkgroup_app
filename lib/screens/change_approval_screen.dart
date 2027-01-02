import '../core/route_catalog.dart';
import '../core/operational_localizations.dart';
import '../widgets/management_field_search.dart';
import '../widgets/auto_refresh_state.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/app_language.dart';
import '../core/measurement_input.dart';
import '../widgets/measurement_warning.dart';
import '../core/approval_batch.dart';
import '../models/app_user.dart';
import '../services/auth_service.dart';
import '../services/approval_batch_service.dart';
import '../widgets/approval_batch_editor.dart';
import '../services/shipment_service.dart';
import '../services/unknown_recipient_service.dart';

class ChangeApprovalScreen extends StatefulWidget {
  const ChangeApprovalScreen({super.key, this.language = AppLanguage.korean});

  final AppLanguage language;
  @override
  State<ChangeApprovalScreen> createState() => _ChangeApprovalScreenState();
}

class _ChangeApprovalScreenState extends State<ChangeApprovalScreen> with AutoRefreshState {
  String _l(String value) => OperationalLocalizations.text(widget.language, value);
  String _routeText(String value) => RouteCatalog.localizedLabel(value, widget.language);

  bool _automaticLoad = false;
  final _fieldFilter = ManagementFieldFilter();
  @override
  Set<String> get autoRefreshTopics => {'*'};
  @override
  Future<void> refreshAutomatically() async { if (!canApplyAutoRefresh) return; _automaticLoad = true; try { await _load(); } finally { _automaticLoad = false; } }
  @override
  bool get autoRefreshAllowed => !_processing && !_batchDialogOpen && _editing.isEmpty && _selected.isEmpty && _batchDrafts.isEmpty && _singleDrafts.isEmpty;

  List<Map<String, dynamic>> _requests = const [];
  List<Map<String, dynamic>> _unknownClaims = const [];
  List<Map<String, dynamic>> _invoiceCorrections = const [];
  List<Map<String, dynamic>> _autoUnmatched = const [];
  List<Map<String, dynamic>> _incomplete = const [];
  final Set<String> _selected = {};
  final Map<String, Map<String, dynamic>> _batchDrafts = {};
  bool _processing = false;
  bool _batchDialogOpen = false;
  String _progress = '';

  List<Map<String, dynamic>> _rowsFor(ApprovalKind kind) => switch (kind) {
    ApprovalKind.changes => _requests,
    ApprovalKind.invoiceClaims => _invoiceCorrections,
    ApprovalKind.unknownClaims => _unknownClaims,
    ApprovalKind.autoUnmatched => _autoUnmatched,
    ApprovalKind.incomplete => _incomplete,
  };

  List<ApprovalItem> _itemsFor(ApprovalKind kind) =>
      _rowsFor(kind).where(_fieldFilter.matches).map((row) => ApprovalItem(kind, row)).toList();

  void _pruneSelection() {
    final keys = {
      for (final kind in ApprovalKind.values)
        ..._itemsFor(kind).map((item) => item.key),
    };
    _selected.retainAll(keys);
    _batchDrafts.removeWhere((key, _) => !keys.contains(key));
  }

  Widget _selectionCheckbox(ApprovalKind kind, Map<String, dynamic> row) {
    final key = ApprovalItem(kind, row).key;
    return Checkbox(
      value: _selected.contains(key),
      onChanged: _processing
          ? null
          : (value) => setState(() {
              value == true ? _selected.add(key) : _selected.remove(key);
            }),
    );
  }

  Widget _selectionToolbar(ApprovalKind kind) {
    final items = _itemsFor(kind);
    final count = items.where((item) => _selected.contains(item.key)).length;
    Widget action(String label, String action, {bool edit = false}) =>
        TextButton(
          onPressed: count == 0 || _processing
              ? null
              : () => edit ? _editBatch(kind) : _runBatch(kind, action),
          child: Text(_l(label)),
        );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(
              tristate: true,
              value: count == 0
                  ? false
                  : count == items.length
                  ? true
                  : null,
              onChanged: _processing
                  ? null
                  : (_) => setState(() {
                      if (count == items.length) {
                        _selected.removeAll(items.map((item) => item.key));
                      } else {
                        _selected.addAll(items.map((item) => item.key));
                      }
                    }),
            ),
            Text(_l('전체 선택')),
          ],
        ),
        Text(_l('$count / ${items.length}건 선택')),
        if (kind == ApprovalKind.changes) ...[
          action('선택 수정 후 승인', 'modified_approve', edit: true),
          action('선택 승인', 'approve'),
          action('선택 거절', 'reject'),
        ] else if (kind == ApprovalKind.invoiceClaims ||
            kind == ApprovalKind.unknownClaims) ...[
          action('선택 승인', 'approve'),
          action('선택 거절', 'reject'),
        ] else if (kind == ApprovalKind.autoUnmatched) ...[
          action('선택 수정 후 정상화', 'resolve', edit: true),
          action('선택 불명 유지', 'keep'),
        ] else ...[
          action('선택 수정', 'edit', edit: true),
          action('선택 확정/잠금', 'complete'),
        ],
      ],
    );
  }

  Future<void> _editBatch(ApprovalKind kind) async {
    if (_processing || _batchDialogOpen) return;
    final items = _itemsFor(kind)
        .where((item) => _selected.contains(item.key))
        .toList();
    if (items.isEmpty) return;
    _batchDialogOpen = true;
    final values = await showDialog<Map<String, Map<String, dynamic>>>(
      context: context,
      builder: (_) =>
          ApprovalBatchEditor(language: widget.language, items: items, savedDrafts: _batchDrafts),
    );
    _batchDialogOpen = false;
    if (!mounted || values == null) return;
    _batchDrafts.addAll(values);
    await _runBatch(
      kind,
      kind == ApprovalKind.changes
          ? 'modified_approve'
          : kind == ApprovalKind.autoUnmatched
          ? 'resolve'
          : 'edit',
    );
  }

  Future<void> _runBatch(ApprovalKind kind, String action) async {
    if (_processing || _loading) return;
    final items = _itemsFor(kind)
        .where((item) => _selected.contains(item.key))
        .toList();
    if (items.isEmpty) return;
    final owner = AuthService.instance.currentUser;
    if (owner?.role != UserRole.admin) {
      _message('총괄 관리자 권한이 필요합니다.');
      return;
    }
    setState(() {
      _processing = true;
      _progress = '';
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_l('선택 ${items.length}건 일괄 처리')),
          content: Text(
            _l('요청 내용과 실제 화물·송장 정보를 확인하셨습니까?\n선택한 ${items.length}건만 처리합니다.\n${action == 'complete'
                ? '현재 값으로 확인 완료하고 데이터 잠금을 적용합니다.'
                : action == 'keep'
                ? '수취인 불명 상태를 유지하고 확인 완료합니다.'
                : action == 'reject'
                ? '선택한 요청을 거절합니다.'
                : '각 항목의 요청 값 또는 검토한 수정 값을 반영합니다.'}'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_l('취소')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_l('확인 후 처리')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final service = ApprovalBatchService();
      if (kind == ApprovalKind.changes) {
        await service.applyChanges(items, action, drafts: _batchDrafts);
        for (final item in items) {
          _selected.remove(item.key);
          _batchDrafts.remove(item.key);
        }
        await _load();
        if (mounted) _message('선택한 ${items.length}건을 함께 처리했습니다.');
        return;
      }
      final conflicts = conflictingApprovalKeys(items, action);
      final result = await processApprovalBatch(
        items: items,
        canContinue: () =>
            mounted &&
            AuthService.instance.currentUser?.id == owner!.id &&
            AuthService.instance.currentUser?.role == UserRole.admin,
        worker: (item) async {
          if (conflicts.contains(item.key))
            throw StateError('같은 화물에 여러 소유 확인 요청이 선택되어 있습니다. 한 요청만 선택해 주세요.');
          await service.apply(
            item,
            action,
            changes:
                const ['modified_approve', 'resolve', 'edit'].contains(action)
                ? _batchDrafts[item.key] ?? const {}
                : const {},
          );
        },
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = '$done / $total');
        },
      );
      for (final key in result.succeeded) {
        _selected.remove(key);
        _batchDrafts.remove(key);
      }
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      await _load();
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      final summary =
          '일괄 처리 완료 · 성공 ${result.succeeded.length}건 · 실패 ${result.failures.length}건';
      if (result.failures.isEmpty) {
        _message(summary);
      } else {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(summary),
            content: SingleChildScrollView(
              child: Text(
                result.failures.entries
                    .map((entry) {
                      final item = items.firstWhere(
                        (item) => item.key == entry.key,
                      );
                      return '${item.label}: ${entry.value}';
                    })
                    .join('\n\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_l('닫기')),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted)
        setState(() {
          _processing = false;
          _progress = '';
        });
    }
  }

  final Set<int> _editing = <int>{};
  final Map<int, Map<String, TextEditingController>> _controllers = {};
  final Map<int, ApprovalDraft> _singleDrafts = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _clearSingleEditors();
    super.dispose();
  }

  void _clearSingleEditors() {
    for (final group in _controllers.values) {
      for (final controller in group.values) {
        controller.dispose();
      }
    }
    _controllers.clear();
    _singleDrafts.clear();
  }

  Future<void> _load() async {
    if (!_automaticLoad) setState(() => _loading = true);
    try {
      final rows = await ShipmentService.instance.getPendingChangeRequests();

      // 변경 요청 RPC가 data_locked를 포함하지 않는 DB 버전도 있으므로,
      // 실제 shipments 행의 현재 잠금 상태를 보강해 승인 카드에서 확실히 표시합니다.
      final shipmentIds = rows
          .map((r) => '${r['shipment_id'] ?? ''}'.trim())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (shipmentIds.isNotEmpty) {
        final shipmentRows = await ShipmentService.instance.getRowsByIds(
          shipmentIds,
        );
        final shipmentById = <String, Map<String, dynamic>>{
          for (final shipment in shipmentRows) '${shipment['id']}': shipment,
        };
        for (final row in rows) {
          final shipmentId = '${row['shipment_id'] ?? ''}'.trim();
          final shipment = shipmentById[shipmentId];
          if (shipment != null) {
            for (final key in const [
              'sender_name',
              'contents',
              'package_type',
              'quantity',
              'receipt_number',
              'unloading_zone',
              'received_at',
              'data_locked',
            ]) {
              row[key] = shipment[key];
            }
          }
        }
      }

      final unknownClaims = await UnknownRecipientService.instance
          .listPendingClaimsForAdmin();
      final invoiceCorrections = await UnknownRecipientService.instance
          .listPendingInvoiceCorrectionsForAdmin();
      final autoUnmatched = await UnknownRecipientService.instance
          .listAutoUnmatchedForAdmin();
      final incomplete = <Map<String, dynamic>>[
        ...await UnknownRecipientService.instance.listIncompleteForAdmin(),
      ];
      final manualUncertain = await ShipmentService.instance
          .listManualUncertainForAdmin();
      final incompleteById = <String, Map<String, dynamic>>{
        for (final row in incomplete)
          '${row['shipment_id'] ?? row['id'] ?? ''}': row,
      };
      for (final row in manualUncertain) {
        final id = '${row['id'] ?? ''}';
        if (id.isEmpty) continue;
        final existing = incompleteById[id];
        if (existing != null) {
          existing['manual_uncertain'] = true;
          existing['reason'] ??= '관리자 수동 불확실 표시';
        } else {
          final copy = Map<String, dynamic>.from(row);
          copy['shipment_id'] = id;
          copy['manual_uncertain'] = true;
          copy['reason'] = '관리자 수동 불확실 표시';
          incomplete.add(copy);
          incompleteById[id] = copy;
        }
      }
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      setState(() {
        _clearSingleEditors();
        _requests = rows;
        _unknownClaims = unknownClaims;
        _invoiceCorrections = invoiceCorrections;
        _autoUnmatched = autoUnmatched;
        _incomplete = incomplete;
        _pruneSelection();
        _editing.clear();
      });
    } catch (error) {
      if (mounted) _message('승인 요청 조회 실패: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, TextEditingController> _editControllersFor(
    Map<String, dynamic> r,
  ) {
    final id = (r['request_id'] as num).toInt();
    return _controllers.putIfAbsent(id, () {
      final draft = ApprovalDraft(ApprovalItem(ApprovalKind.changes, r));
      _singleDrafts[id] = draft;
      String value(String key) => draft.values[key] ?? '';
      return {
        'box_number': TextEditingController(text: value('box_number')),
        'invoice_number': TextEditingController(text: value('invoice_number')),
        'sender_name': TextEditingController(text: value('sender_name')),
        'consignee_name': TextEditingController(text: value('consignee_name')),
        'consignee_phone': TextEditingController(
          text: value('consignee_phone'),
        ),
        'contents': TextEditingController(text: value('contents')),
        'package_type': TextEditingController(text: value('package_type')),
        'quantity': TextEditingController(text: value('quantity')),
        'notes': TextEditingController(text: value('notes')),
        'weight_kg': TextEditingController(text: value('weight_kg')),
        'length_cm': TextEditingController(text: value('length_cm')),
        'width_cm': TextEditingController(text: value('width_cm')),
        'height_cm': TextEditingController(text: value('height_cm')),
        'receipt_number': TextEditingController(text: value('receipt_number')),
        'unloading_zone': TextEditingController(text: value('unloading_zone')),
        'received_at': TextEditingController(text: value('received_at')),
      };
    });
  }

  Map<String, dynamic> _adminChanges(Map<String, dynamic> r) {
    final c = _editControllersFor(r);
    final draft = _singleDrafts[(r['request_id'] as num).toInt()]!;
    final measureChanged = MeasurementInput.fields.any((key) => c[key]!.text != (draft.values[key] ?? ''));
    if (measureChanged) MeasurementInput.validate({for(final key in MeasurementInput.fields) key: c[key]!.text});
    for (final entry in c.entries) {
      draft.values[entry.key] = entry.value.text;
    }
    return draft.payload();
  }

  Future<void> _review(Map<String, dynamic> r, String action) async {
    final id = (r['request_id'] as num).toInt();
    try {
      final adminChanges = action == 'modified_approve'
          ? _adminChanges(r)
          : <String, dynamic>{};
      await ShipmentService.instance.reviewChangeRequest(
        requestId: id,
        action: action,
        adminChanges: adminChanges,
      );
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      _message(
        action == 'reject'
            ? '거절되었습니다.'
            : action == 'modified_approve'
            ? '수정 후 승인되었습니다.'
            : '승인되었습니다.',
      );
      await _load();
    } catch (error) {
      _message('처리 실패: $error');
    }
  }

  Future<void> _resolveAutoUnmatched(Map<String, dynamic> row) async {
    final name = TextEditingController(text: '${row['consignee_name'] ?? ''}');
    final phone = TextEditingController(
      text: '${row['consignee_phone'] ?? ''}',
    );
    final invoice = TextEditingController(
      text: '${row['invoice_number'] ?? ''}',
    );
    final notes = TextEditingController(text: '${row['notes'] ?? ''}');

    final save =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(_l('수취인 불명 데이터 정상화')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: name,
                    decoration: InputDecoration(
                      labelText: _l('수취인 이름 / 회사명'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: phone,
                    decoration: InputDecoration(
                      labelText: _l('전화번호'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: invoice,
                    decoration: InputDecoration(
                      labelText: _l('송장번호'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notes,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: _l('비고'),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_l('취소')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(_l('수정 후 정상화')),
              ),
            ],
          ),
        ) ??
        false;

    if (save) {
      try {
        await UnknownRecipientService.instance.resolveAutoUnmatched(
          queueId: (row['queue_id'] as num).toInt(),
          consigneeName: name.text,
          consigneePhone: phone.text,
          invoiceNumber: invoice.text,
          notes: notes.text,
        );
        if (mounted) {
          _message('수취인 데이터를 정상화했습니다. 영수번호와 구획도 다시 자동 계산됩니다.');
          await _load();
        }
      } catch (error) {
        _message('수취인 데이터 정상화 실패: $error');
      }
    }

    name.dispose();
    phone.dispose();
    invoice.dispose();
    notes.dispose();
  }

  Future<void> _keepAutoUnmatched(Map<String, dynamic> row) async {
    try {
      await UnknownRecipientService.instance.keepAutoUnmatched(
        (row['queue_id'] as num).toInt(),
      );
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      _message('수취인 불명 상태로 확인 완료했습니다. 화물은 XX / 구획 F로 유지됩니다.');
      await _load();
    } catch (error) {
      _message('처리 실패: $error');
    }
  }

  Future<void> _reviewIncomplete(
    Map<String, dynamic> row, {
    required bool lock,
  }) async {
    final invoice = TextEditingController(
      text: '${row['invoice_number'] ?? ''}',
    );
    final name = TextEditingController(text: '${row['consignee_name'] ?? ''}');
    final phone = TextEditingController(
      text: '${row['consignee_phone'] ?? ''}',
    );
    final receipt = TextEditingController(
      text: '${row['receipt_number'] ?? ''}',
    );
    final notes = TextEditingController(text: '${row['notes'] ?? ''}');
    String? receiptWarning;

    final save =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(_l(lock ? '확인 완료 / 데이터 잠금' : '불확실 데이터 확인 / 수정')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: invoice,
                      decoration: InputDecoration(
                        labelText: _l('송장번호'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: name,
                      decoration: InputDecoration(
                        labelText: _l('수취인 이름 / 회사명'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: phone,
                      decoration: InputDecoration(
                        labelText: _l('전화번호 (없으면 비워도 됨)'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: receipt,
                      decoration: InputDecoration(
                        labelText: _l('영수번호'),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) {
                        if (receiptWarning != null) {
                          setDialogState(() => receiptWarning = null);
                        }
                      },
                    ),
                    if (receiptWarning != null) ...[
                      const SizedBox(height: 5),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          receiptWarning!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.orange,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    TextField(
                      controller: notes,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: _l('비고'),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(_l('취소')),
                ),
                FilledButton(
                  onPressed: () async {
                    final check = await UnknownRecipientService.instance
                        .checkReceiptNumber(
                          shipmentId:
                              '${row['shipment_id'] ?? row['id'] ?? ''}',
                          receiptNumber: receipt.text,
                        );
                    if (!context.mounted) return;
                    if (check['duplicate'] == true) {
                      final suggested = '${check['suggested_receipt'] ?? ''}'
                          .trim();
                      setDialogState(() {
                        receiptWarning = suggested.isEmpty
                            ? '이미 사용 중인 영수번호입니다.'
                            : '이미 사용 중인 영수번호입니다. 추천: $suggested';
                      });
                      if (suggested.isNotEmpty) {
                        receipt.text = suggested;
                        receipt.selection = TextSelection.fromPosition(
                          TextPosition(offset: receipt.text.length),
                        );
                      }
                      return; // 추천만 기입. 자동 저장/확정 금지.
                    }
                    if (context.mounted) {
                      Navigator.pop(dialogContext, true);
                    }
                  },
                  child: Text(_l(lock ? '확정 및 잠금' : '수정 저장')),
                ),
              ],
            ),
          ),
        ) ??
        false;

    if (save) {
      try {
        final reviewedShipmentId = '${row['shipment_id'] ?? row['id'] ?? ''}';
        await UnknownRecipientService.instance.reviewIncomplete(
          shipmentId: reviewedShipmentId,
          invoiceNumber: invoice.text,
          consigneeName: name.text,
          consigneePhone: phone.text,
          receiptNumber: receipt.text,
          notes: notes.text,
          lock: lock,
        );
        if (row['manual_uncertain'] == true) {
          await ShipmentService.instance.setManualUncertain(
            reviewedShipmentId,
            false,
          );
        }
        if (mounted) {
          _message(lock ? '불확실 데이터를 확인 완료하고 잠금했습니다.' : '불확실 데이터를 수정했습니다.');
          await _load();
        }
      } catch (error) {
        _message('불확실 데이터 처리 실패: $error');
      }
    }

    await Future<void>.delayed(const Duration(milliseconds: 350));
    invoice.dispose();
    name.dispose();
    phone.dispose();
    receipt.dispose();
    notes.dispose();
  }

  Widget _incompleteCard(Map<String, dynamic> row) {
    return Card(
      color: const Color(0xFFFFFBF2),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _selectionCheckbox(ApprovalKind.incomplete, row),
                Expanded(
                  child: Text(
                    '${row['box_number'] ?? ''} · ${row['invoice_number'] ?? ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OutlinedButton(
                      onPressed: () => _reviewIncomplete(row, lock: false),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      child: Text(
                        _l('확인/수정'),
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: () => _reviewIncomplete(row, lock: true),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      icon: const Icon(Icons.lock_outline, size: 14),
                      label: Text(
                        _l('확정/잠금'),
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Text(
              _l('${row['route'] ?? ''} · ${row['shipment_year'] ?? ''}년 · '
              '${row['voyage'] ?? ''}항차'),
            ),
            const SizedBox(height: 6),
            Text(_l('수취인/회사명: ${row['consignee_name'] ?? ''}')),
            Text(_l('전화번호: ${row['consignee_phone'] ?? '(없음)'}')),
            Text(
              _l('영수번호: ${row['receipt_number'] ?? '-'} · '
              '구획: ${row['unloading_zone'] ?? '-'}'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                '${row['uncertainty_reason'] ?? row['reason'] ?? '수취인 정보 확인 필요'}',
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Widget _autoUnmatchedCard(Map<String, dynamic> row) {
    return Card(
      color: const Color(0xFFFFF6F6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _selectionCheckbox(ApprovalKind.autoUnmatched, row),
                Expanded(
                  child: Text(
                    '${row['box_number'] ?? ''} · ${row['invoice_number'] ?? ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              _l('${row['route'] ?? ''} · ${row['shipment_year'] ?? ''}년 · '
              '${row['voyage'] ?? ''}항차'),
            ),
            const SizedBox(height: 6),
            Text(_l('현재 수취인/회사명: ${row['consignee_name'] ?? ''}')),
            Text(_l('현재 전화번호: ${row['consignee_phone'] ?? ''}')),
            Text(
              _l('임시 영수번호: ${row['receipt_number'] ?? 'XX'} · '
              '구획: ${row['unloading_zone'] ?? 'F'}'),
              style: const TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (row['data_locked'] == true)
              Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  _l('데이터 수정 잠금 상태'),
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: () => _keepAutoUnmatched(row),
                  child: Text(_l('불명 유지')),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  onPressed: () => _resolveAutoUnmatched(row),
                  child: Text(_l('확인 / 수정')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _reviewUnknownClaim(
    Map<String, dynamic> claim,
    String action,
  ) async {
    final id = (claim['claim_id'] as num).toInt();
    final approve = action == 'approve';

    if (approve) {
      final ok =
          await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(_l('수취인 불명 화물 확인 승인')),
              content: Text(
                _l('이 요청을 승인하면:\n'
                '이름: 수취인 불명 / ${claim['claimant_name'] ?? ''}\n'
                '연락처: ${claim['claimant_phone'] ?? ''}\n'
                '영수번호: 해당 항차 마지막 영수번호 다음 번호\n\n'
                '으로 반영됩니다.'
                '${claim['data_locked'] == true ? '\n\n데이터 잠금은 승인 후에도 유지됩니다.' : ''}'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(_l('취소')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(_l('확인 및 승인')),
                ),
              ],
            ),
          ) ??
          false;
      if (!ok) return;
    }

    try {
      await UnknownRecipientService.instance.reviewClaim(
        claimId: id,
        action: action,
      );
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      _message(
        approve ? '수취인 불명 화물을 본인 화물로 확인 승인했습니다.' : '수취인 불명 화물 확인 요청을 거절했습니다.',
      );
      await _load();
    } catch (error) {
      _message('수취인 불명 화물 요청 처리 실패: $error');
    }
  }

  Future<void> _reviewInvoiceCorrection(
    Map<String, dynamic> request,
    String action,
  ) async {
    final approve = action == 'approve';
    if (approve) {
      final ok =
          await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(_l('송장 뒷자리 화물 정보 정정 승인')),
              content: Text(
                _l('요청 회원의 정보로 화물 수취인을 변경합니다.\n\n'
                '이름: ${request['claimant_name'] ?? ''}\n'
                '연락처: ${request['claimant_phone'] ?? ''}\n'
                '송장번호: ${request['invoice_number'] ?? ''}\n\n'
                '실물 송장 및 회원 정보를 확인한 후 승인해 주세요.'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(_l('취소')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(_l('확인 후 승인')),
                ),
              ],
            ),
          ) ??
          false;
      if (!ok) return;
    }

    try {
      await UnknownRecipientService.instance.reviewInvoiceCorrection(
        requestId: (request['request_id'] as num).toInt(),
        action: action,
      );
      if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
      _message(approve ? '화물 수취인 정보를 정정했습니다.' : '정정 요청을 거절했습니다.');
      await _load();
    } catch (error) {
      _message('송장 뒷자리 정정 요청 처리 실패: $error');
    }
  }

  void _message(String message) {
    if (!mounted || (_automaticLoad && !canApplyAutoRefresh)) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_l(message))));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_processing,
    child: Scaffold(
      appBar: AppBar(
        bottom: ManagementFieldSearch(language: widget.language, filter: _fieldFilter, fields: const {'consignee_name':'수령인','consignee_phone':'연락처','receipt_number':'명세서 번호','box_number':'박스 번호','invoice_number':'송장번호','status':'상태','request_source':'요청 경로','created_at':'요청일'}, onChanged: () => setState(() { _selected.clear(); _batchDrafts.clear(); })),
        title: Text(_l(_processing ? '일괄 처리 중 $_progress' : '화물 내용 변경 승인 관리')),
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.white,
      ),
      backgroundColor: AppColors.background,
      body: AbsorbPointer(
        absorbing: _processing,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_processing) ...[
                      const LinearProgressIndicator(),
                      Text(_l('일괄 처리 중 $_progress')),
                    ],
                    if (_incomplete.isNotEmpty) ...[
                      Text(
                        _l('불확실 / 확인 필요 데이터'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _l('이름은 확인되지만 연락처가 없는 화물입니다. 일반 영수번호/구획으로 정리되며, 확인 후 잠금하면 이 목록에서 완료 처리됩니다.'),
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      _selectionToolbar(ApprovalKind.incomplete),
                      ..._incomplete.where(_fieldFilter.matches).map(_incompleteCard),
                      const SizedBox(height: 14),
                      const Divider(),
                      const SizedBox(height: 8),
                    ],
                    if (_autoUnmatched.isNotEmpty) ...[
                      Text(
                        _l('신규 업로드 · 수취인 불명 자동분류'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.redAccent,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _l('수취인 이름이 없거나 명시적으로 수취인 불명으로 표시된 화물입니다. 확인 전에는 임시 영수번호 XX / 구획 F로 유지됩니다.'),
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      _selectionToolbar(ApprovalKind.autoUnmatched),
                      ..._autoUnmatched.where(_fieldFilter.matches).map(_autoUnmatchedCard),
                      const SizedBox(height: 14),
                      const Divider(),
                      const SizedBox(height: 8),
                    ],
                    if (_unknownClaims.isNotEmpty) ...[
                      Text(
                        _l('수취인 불명 화물 확인 요청'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _selectionToolbar(ApprovalKind.unknownClaims),
                      ..._unknownClaims.where(_fieldFilter.matches).map(_unknownClaimCard),
                      const SizedBox(height: 14),
                      const Divider(),
                      const SizedBox(height: 8),
                    ],
                    if (_invoiceCorrections.isNotEmpty) ...[
                      Text(
                        _l('송장 뒷자리 일치 · 회원 화물 정정 요청'),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _l('수취인 오류로 일반 조회가 안 된 화물입니다. 송장 뒷자리와 회원 본인 정보를 확인한 후 처리하세요.'),
                        style: TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      _selectionToolbar(ApprovalKind.invoiceClaims),
                      ..._invoiceCorrections.where(_fieldFilter.matches).map(_invoiceCorrectionCard),
                      const SizedBox(height: 14),
                      const Divider(),
                      const SizedBox(height: 8),
                    ],
                    if (_requests.isEmpty &&
                        _unknownClaims.isEmpty &&
                        _invoiceCorrections.isEmpty &&
                        _autoUnmatched.isEmpty &&
                        _incomplete.isEmpty)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Text(_l('대기 중인 화물 내용 변경 승인 요청이 없습니다.')),
                        ),
                      ),
                    if (_requests.isNotEmpty) ...[
                      _selectionToolbar(ApprovalKind.changes),
                      ..._requests.where(_fieldFilter.matches).map(_requestCard),
                    ],
                  ],
                ),
              ),
      ),
    ),
  );

  Widget _unknownClaimCard(Map<String, dynamic> claim) {
    return Card(
      color: const Color(0xFFFFFBF2),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _selectionCheckbox(ApprovalKind.unknownClaims, claim),
                Icon(Icons.help_outline, color: Colors.orange),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _l('수취인 불명 · 본인 화물 확인 요청'),
                    style: TextStyle(
                      color: Colors.orange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${claim['box_number'] ?? ''} · ${claim['invoice_number'] ?? ''}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            Text(
              _l('${claim['route'] ?? ''} · ${claim['shipment_year'] ?? ''}년 · '
              '${claim['voyage'] ?? ''}항차'),
            ),
            const SizedBox(height: 6),
            Text(_l('현재 이름: ${claim['current_unknown_name'] ?? ''}')),
            Text(_l('현재 연락처: ${claim['current_unknown_phone'] ?? ''}')),
            const Divider(height: 20),
            Text(
              _l('요청 회원: ${claim['claimant_name'] ?? ''} '
              '(${claim['requester_email'] ?? ''})'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(_l('요청 연락처: ${claim['claimant_phone'] ?? ''}')),
            if ('${claim['note'] ?? ''}'.trim().isNotEmpty)
              Text(_l('확인 참고 내용: ${claim['note']}')),
            if (claim['data_locked'] == true) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.lock, size: 16, color: Colors.redAccent),
                  SizedBox(width: 5),
                  Text(
                    _l('🔒 현재 잠금 상태'),
                    style: TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => _reviewUnknownClaim(claim, 'reject'),
                  child: Text(_l('거절')),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  onPressed: () => _reviewUnknownClaim(claim, 'approve'),
                  child: Text(_l('본인 화물 확인 승인')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _invoiceCorrectionCard(Map<String, dynamic> request) {
    return Card(
      color: const Color(0xFFF2F7FF),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _selectionCheckbox(ApprovalKind.invoiceClaims, request),
                Icon(Icons.verified_user_outlined, color: AppColors.primary),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _l('수취인 정보 오류 정정 요청'),
                    style: TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${request['box_number'] ?? ''} · ${request['invoice_number'] ?? ''}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            Text(
              _l('${request['route'] ?? ''} · ${request['shipment_year'] ?? ''}년 · '
              '${request['voyage'] ?? ''}항차'),
            ),
            const SizedBox(height: 6),
            Text(_l('현재 수취인: ${request['current_name'] ?? ''}')),
            Text(_l('현재 연락처: ${request['current_phone'] ?? ''}')),
            const Divider(height: 20),
            Text(
              '${_l('수취인')}: ${request['claimant_name'] ?? ''}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(_l('요청 연락처: ${request['claimant_phone'] ?? ''}')),
            Text('${widget.language == AppLanguage.english ? 'Submitted by' : widget.language == AppLanguage.lao ? 'ບັນຊີຜູ້ຍື່ນຄຳຂໍ' : '요청 계정'}: ${request['requester_email'] ?? ''}'),
            if ('${request['note'] ?? ''}'.trim().isNotEmpty)
              Text(_l('확인 메모: ${request['note']}')),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => _reviewInvoiceCorrection(request, 'reject'),
                  child: Text(_l('거절')),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  onPressed: () => _reviewInvoiceCorrection(request, 'approve'),
                  child: Text(_l('확인 후 정정 승인')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _requestCard(Map<String, dynamic> r) {
    final id = (r['request_id'] as num).toInt();
    final editing = _editing.contains(id);
    final requested = Map<String, dynamic>.from(
      r['requested_changes'] ?? const {},
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _selectionCheckbox(ApprovalKind.changes, r),
                Expanded(
                  child: Text(
                    '${r['box_number'] ?? ''} · ${r['invoice_number'] ?? ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                if (r['data_locked'] == true)
                  Container(
                    margin: const EdgeInsets.only(left: 4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFE5E5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.redAccent),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock, size: 13, color: Colors.redAccent),
                        SizedBox(width: 3),
                        Text(
                          _l('잠금'),
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.redAccent,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            Text(
              _l('${r['route'] ?? ''} · ${r['shipment_year'] ?? ''}년 · '
              '${r['voyage'] ?? ''}항차\n'
              '요청인: ${r['requester_name'] ?? ''} '
              '(${r['requester_email'] ?? ''})'),
            ),

            const SizedBox(height: 8),
            Text(_l('요청 내용'), style: TextStyle(fontWeight: FontWeight.bold)),
            Text(_changesText(requested, r)),
            if (editing) ...[
              const Divider(height: 22),
              Text(
                _l('관리자 수정'),
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ..._editorFields(r),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => setState(() => _editing.remove(id)),
                      child: Text(_l('취소')),
                    ),
                    FilledButton(
                      onPressed: () => _review(r, 'modified_approve'),
                      child: Text(_l('수정 후 승인')),
                    ),
                  ],
                ),
              ),
            ] else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () {
                      _editControllersFor(r);
                      setState(() => _editing.add(id));
                    },
                    child: Text(_l('수정')),
                  ),
                  TextButton(
                    onPressed: () => _review(r, 'reject'),
                    child: Text(_l('거절')),
                  ),
                  FilledButton(
                    onPressed: () => _review(r, 'approve'),
                    child: Text(_l('승인')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _editorFields(Map<String, dynamic> r) {
    final c = _editControllersFor(r);

    Widget field(
      String key,
      String label, {
      bool number = false,
      int maxLines = 1,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: c[key],
        maxLines: maxLines,
        keyboardType: number
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: _l(label),
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );

    return [
      field('box_number', '화물번호'),
      field('invoice_number', '송장번호'),
      field('sender_name', '발신인'),
      field('consignee_name', '이름/라오스 수령인'),
      field('consignee_phone', '연락처'),
      field('contents', '내용물'),
      Row(
        children: [
          Expanded(child: field('package_type', '포장형태')),
          const SizedBox(width: 8),
          Expanded(child: field('quantity', '수량', number: true)),
        ],
      ),
      field('notes', '기타 내용', maxLines: 2),
      Row(
        children: [
          Expanded(child: field('weight_kg', '무게(kg)', number: true)),
          const SizedBox(width: 8),
          Expanded(child: field('length_cm', '가로(cm)', number: true)),
        ],
      ),
      Row(
        children: [
          Expanded(child: field('width_cm', '세로(cm)', number: true)),
          const SizedBox(width: 8),
          Expanded(child: field('height_cm', '높이(cm)', number: true)),
        ],
      ),
      MeasurementWarning(weight:c['weight_kg']!, length:c['length_cm']!, width:c['width_cm']!, height:c['height_cm']!, language:AppLanguage.korean),
      Row(
        children: [
          Expanded(child: field('receipt_number', '영수번호')),
          const SizedBox(width: 8),
          Expanded(child: field('unloading_zone', '구획')),
        ],
      ),
      field('received_at', '접수일 (YYYY-MM-DD)'),
    ];
  }

  String _changesText(
    Map<String, dynamic> changes,
    Map<String, dynamic> current,
  ) {
    if (changes.isEmpty) return '변경 내용 없음';
    final labels = {
      'receipt_review_override': ['확인 표시색', 'Review color', 'ສີກວດສອບ'][widget.language.index],
      'receipt_review_suggested': ['추천 확인 필요', 'Suggestion pending', 'ລໍຖ້າກວດຄຳແນະນຳ'][widget.language.index],
      'box_number': '화물번호',
      '_excel_action': 'Excel 화물 처리',
      'consignee_name': '이름/수령인',
      'consignee_phone': '연락처',
      'sender_name': '발신인',
      'contents': '내용물',
      'package_type': '포장형태',
      'quantity': '수량',
      'notes': '기타 내용',
      'invoice_number': '송장번호',
      'weight_kg': '무게',
      'length_cm': '가로',
      'width_cm': '세로',
      'height_cm': '높이',
      'receipt_number': '영수번호',
      'unloading_zone': '구획',
      'received_at': '접수일',
    };

    String clean(dynamic value) {
      final text = '${value ?? ''}'.trim();
      if (text.isEmpty) return '-';
      final parsed = DateTime.tryParse(text);
      if (parsed != null) {
        final local = parsed.toLocal();
        String two(int v) => v.toString().padLeft(2, '0');
        return '${local.year}-${two(local.month)}-${two(local.day)} '
            '${two(local.hour)}:${two(local.minute)}';
      }
      return text;
    }

    return changes.entries
        .map((e) {
          final label = labels[e.key] ?? e.key;
          if (e.key == 'received_at') {
            return '$label: ${clean(e.value)}';
          }
          final before = clean(current[e.key]);
          final after = clean(e.value);
          return '$label: $before → $after';
        })
        .join('\n');
  }
}
