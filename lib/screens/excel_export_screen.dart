import '../core/shipment_period_labels.dart';
import '../core/operational_localizations.dart';
import '../core/app_language.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../core/route_catalog.dart';
import '../services/excel_bulk_management_service.dart';
import '../services/excel_export_service.dart';
import '../services/auth_service.dart';
import '../models/app_user.dart';
import '../services/excel_import_queue_service.dart';
import '../services/receipt_settlement_service.dart';
import '../services/settlement_snapshot_service.dart';
import '../services/supabase_service.dart';
import 'excel_statement_controls_screen.dart';
import 'excel_base_review_actions.dart';

class ExcelExportScreen extends StatefulWidget {
  const ExcelExportScreen({super.key, this.language = AppLanguage.korean});

  final AppLanguage language;
  @override
  State<ExcelExportScreen> createState() => _ExcelExportScreenState();
}

class _ExcelExportScreenState extends State<ExcelExportScreen> {
  String _l(String value) => OperationalLocalizations.text(widget.language, value);
  String _routeText(String value) => RouteCatalog.localizedLabel(value, widget.language);

  bool get _canDownloadFull => ExcelExportService.instance.canDownloadFull;
  bool get _canImport => AuthService.instance.currentUser?.role == UserRole.admin;

  final _queue = ExcelImportQueueService.instance;

  bool _loading = true;
  bool _exporting = false;
  bool _recalculating = false;
  double _recalcProgress = 0;
  String _recalcText = '';
  String _message = '';

  List<ExcelExportBatch> _batches = const [];
  List<ExcelExportBatch> _bases = const [];
  String? _route;
  int? _year;
  String? _voyage;
  bool _searched = false;
  int _completedUploads = 0;

  List<String> get _routes =>
      _batches.map((e) => e.routeLabel).toSet().toList()..sort();

  List<int> get _years {
    final values = _batches
        .where((e) => e.routeLabel == _route)
        .map((e) => e.year)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    return values;
  }

  List<String> get _voyages {
    final values = _batches
        .where((e) => e.routeLabel == _route && e.year == _year)
        .map((e) => e.voyage)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    return values;
  }

  ExcelExportBatch? get _selected {
    if (!_searched || _route == null || _year == null || _voyage == null) return null;
    for (final b in _batches) {
      if (b.routeLabel == _route &&
          b.year == _year &&
          b.voyage == _voyage) {
        return b;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _queue.addListener(_queueRefresh);
    _load();
  }

  @override
  void dispose() {
    _queue.removeListener(_queueRefresh);
    super.dispose();
  }

  void _queueRefresh() {
    if (!mounted) return;
    final completed = _queue.jobs.where((job) => job.status == ExcelImportJobStatus.completed).length;
    if (completed > _completedUploads) {
      _completedUploads = completed;
      _load();
    } else {
      _completedUploads = completed;
      setState(() {});
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _searched = false;
      _message = '';
    });
    try {
      final batches = await ExcelExportService.instance.listBatches();
      final bases = _canDownloadFull ? await ExcelExportService.instance.listBaseTemplates() : const <ExcelExportBatch>[];
      if (!mounted) return;
      setState(() {
        _batches = _canDownloadFull ? batches : batches.where((b) => int.tryParse(b.voyage) != 0).toList();
        _bases = bases;
        _route = null;
        _year = null;
        _voyage = null;
        _message = _batches.isEmpty
            ? '실제 화물 데이터가 등록된 운송 경로/년도/항차가 없습니다.'
            : _canDownloadFull ? '등록된 운송 경로·년도·항차를 선택하고 검색해 주세요. BASE는 바로 다운로드할 수 있습니다.' : '';
      });
    } catch (e) {
      if (mounted) setState(() => _message = '목록 불러오기 실패: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _upload() async {
    if (!_canImport) return;
    try {
      final accepted = await _queue.pickAndEnqueueOne();
      if (!mounted) return;
      setState(() {
        _message = accepted
            ? '업로드 접수 완료. BASE는 아래 상세 보기에서 확인하고 반영해 주세요.'
            : '파일 선택 취소 또는 파일명 확인 필요.';
      });
    } catch (e) {
      if (mounted) setState(() => _message = '업로드 접수 실패: $e');
    }
  }

  Future<void> _recalculate() async {
    if (!_canDownloadFull) return;
    final selected = _selected;
    if (selected == null || _recalculating) return;

    setState(() {
      _recalculating = true;
      _recalcProgress = 0.10;
      _recalcText = '10% · 선택 항차 확인';
      _message = '';
    });

    try {
      setState(() {
        _recalcProgress = 0.20;
        _recalcText = '20% · 영수번호 / Zone / 고객 규칙 재연산';
      });

      await SupabaseService.client.rpc(
        'admin_finalize_excel_batch_rules_fast',
        params: {
          'p_route': selected.routeLabel,
          'p_year': selected.year,
          'p_voyage': selected.voyage,
          'p_resequence': true,
        },
      );

      if (!mounted) return;
      setState(() {
        _recalcProgress = 0.72;
        _recalcText = '72% · 최신 화물 데이터 다시 읽는 중';
      });

      final rows = await ExcelBulkManagementService.instance.listRows(
        route: selected.routeLabel,
        year: selected.year,
        voyage: selected.voyage,
      );

      if (!mounted) return;
      setState(() {
        _recalcProgress = 0.84;
        _recalcText = '84% · 할인 / 운임 재계산';
      });

      final settlement =
          await ReceiptSettlementService.instance.calculate(rows);

      if (!mounted) return;
      setState(() {
        _recalcProgress = 0.94;
        _recalcText = '94% · 정산 snapshot 갱신';
      });

      await SettlementSnapshotService.instance.save(
        routeKey: RouteCatalog.keyFor(selected.routeLabel),
        routeLabel: selected.routeLabel,
        year: selected.year,
        voyage: selected.voyage,
        settlement: settlement,
      );

      if (!mounted) return;
      setState(() {
        _recalcProgress = 1;
        _recalcText = '100% · 완료';
        _message =
            '${_routeText(selected.routeLabel)} · ${selected.year}년 · ${selected.voyage}항차 재연산 및 Update 완료';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recalcProgress = 1;
        _recalcText = '실패';
        _message = '재연산 및 Update 실패: $e';
      });
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  String _downloadText(String ko, String en, String lo) => switch (widget.language) { AppLanguage.korean => ko, AppLanguage.english => en, AppLanguage.lao => lo };

  Future<void> _export({ExcelExportBatch? base, bool cargoOnly = false}) async {
    final selected = base ?? _selected;
    if (selected == null || _exporting) return;
    setState(() {
      _exporting = true;
      _message = cargoOnly ? _downloadText( '입고 내역을 만드는 중입니다...', 'Preparing cargo list...', 'ກຳລັງສ້າງລາຍການຮັບສິນຄ້າ...') : '원본 Excel 모양을 유지하면서 최신 자료를 반영 중입니다...';
    });
    try {
      final result = await ExcelExportService.instance.exportAndSave(selected, cargoOnly: cargoOnly, language: widget.language.code);
      if (!mounted) return;
      setState(() {
        _message = result.saved
            ? '${result.message}\n파일: ${result.fileName}'
                '${result.savedLocation.isEmpty ? '' : '\n저장 위치: ${result.savedLocation}'}'
            : result.message;
      });
    } catch (e) {
      if (mounted) setState(() => _message = '다운로드 실패: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _pickBase() async {
    if (!_canDownloadFull) return;
    final selected = await showModalBottomSheet<ExcelExportBatch>(context: context, builder: (context) => SafeArea(child: ListView(shrinkWrap: true, children: [
      ListTile(title: Text(_l('최신 BASE Excel 다운로드'))),
      for (final base in _bases) ListTile(title: Text(_routeText(base.routeLabel)), onTap: () => Navigator.pop(context, base)),
    ])));
    if (selected != null && mounted) await _export(base: selected);
  }

  Color _jobColor(ExcelImportJobStatus status) {
    switch (status) {
      case ExcelImportJobStatus.completed:
        return Colors.green;
      case ExcelImportJobStatus.warning:
      case ExcelImportJobStatus.review:
        return Colors.orange;
      case ExcelImportJobStatus.failed:
        return Colors.redAccent;
      case ExcelImportJobStatus.processing:
        return AppColors.primary;
      case ExcelImportJobStatus.queued:
        return Colors.blueGrey;
    }
  }

  String _jobText(ExcelImportJobStatus status) {
    switch (status) {
      case ExcelImportJobStatus.completed:
        return '완료';
      case ExcelImportJobStatus.warning:
        return '완료 · 확인 필요';
      case ExcelImportJobStatus.review:
        return '확인 대기';
      case ExcelImportJobStatus.failed:
        return '실패';
      case ExcelImportJobStatus.processing:
        return '작업 중';
      case ExcelImportJobStatus.queued:
        return '대기';
    }
  }

  Widget _jobCard(ExcelImportJob job) => Card(
        margin: const EdgeInsets.only(top: 8),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      job.fileName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    _jobText(job.status),
                    style: TextStyle(
                      color: _jobColor(job.status),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: job.progress),
              const SizedBox(height: 5),
              Text(
                job.message,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              ExcelBaseReviewActions(job: job, language: widget.language),
            ],
          ),
        ),
      );

  InputDecoration _dec(String label) => InputDecoration(
        labelText: _l(label),
        border: const OutlineInputBorder(),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_l('화물 데이타 엑셀 파일 관리')),
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.white,
        ),
        backgroundColor: AppColors.background,
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              _l('관리자·직원·협력/파트너사 전용'),
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 12),

            // 업로드는 항차 선택과 완전히 독립.
            if (_canImport) FilledButton.icon(
              onPressed: _recalculating ? null : _upload,
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(_l('Excel 파일 업로드')),
            ),

            if (_canDownloadFull) OutlinedButton(onPressed: _bases.isEmpty || _exporting || _recalculating ? null : _pickBase, child: Text(_l('최신 BASE Excel 다운로드 · 고객 ID / 배송 정보'))),

            if (_canImport && _queue.jobs.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _l('업로드 진행 현황'),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
              ..._queue.jobs.take(3).map(_jobCard),
              ..._queue.jobs.skip(3).where((job) => job.preview != null).map(_jobCard),
            ],

            const Divider(height: 32),

            Text(
              _l('항차 Excel 검색'),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              _canDownloadFull ? _l('실제 등록된 항차만 검색할 수 있습니다. 검색 후 재연산·다운로드 버튼이 표시됩니다.') : _downloadText('항차를 선택하면 입고 내역만 Excel로 내려받을 수 있습니다.', 'Select a voyage to download the cargo list.', 'ເລືອກຖ້ຽວເພື່ອດາວໂຫຼດລາຍການສິນຄ້າ.'),
              style: TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),

            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_batches.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                key: ValueKey('route-$_route'),
                initialValue: _route,
                isExpanded: true,
                decoration: _dec('운송 경로'),
                items: _routes
                    .map((v) => DropdownMenuItem(value: v, child: Text(_routeText(v))))
                    .toList(),
                onChanged: _exporting || _recalculating
                    ? null
                    : (v) => setState(() {
                          _searched = false;
                          _route = v;
                          _year = null;
                          _voyage = null;
                        }),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('year-$_route'),
                      initialValue: _year,
                      decoration: _dec('년도'),
                      items: _years
                          .map((v) => DropdownMenuItem(value: v, child: Text(ShipmentPeriodLabels.year(v, widget.language))))
                          .toList(),
                      onChanged: _route == null || _exporting || _recalculating
                          ? null
                          : (v) => setState(() {
                                _searched = false;
                                _year = v;
                                _voyage = null;
                              }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('voyage-$_route-$_year'),
                      initialValue: _voyage,
                      decoration: _dec('항차'),
                      items: _voyages
                          .map((v) => DropdownMenuItem(
                                value: v,
                                child: Text(ShipmentPeriodLabels.voyage(v, widget.language)),
                              ))
                          .toList(),
                      onChanged: _year == null || _exporting || _recalculating
                          ? null
                          : (v) => setState(() { _searched = false; _voyage = v; }),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 12),

            FilledButton.icon(
              onPressed: _voyage == null || _loading || _exporting || _recalculating
                  ? null : () => setState(() { _searched = true; _message = ''; }),
              icon: const Icon(Icons.search),
              label: Text(_l('항차 검색')),
            ),
            if (_selected != null) ...[
            Text(_selected!.displayLabel),
            OutlinedButton(
              onPressed: _selected == null || _recalculating || _exporting ? null : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ExcelStatementControlsScreen(language: widget.language, batch: _selected!))),
              child: Text(_l('배송 매칭 확인 · 명세서 번호 잠금 / 수동 지정')),
            ),
            if (_canDownloadFull) OutlinedButton.icon(
              onPressed: _selected == null || _recalculating || _exporting
                  ? null
                  : _recalculate,
              icon: const Icon(Icons.sync),
              label: Text(_l('선택 항차 재연산 및 Update')),
            ),

            if (_recalculating || _recalcText.isNotEmpty) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: _recalcProgress <= 0 ? null : _recalcProgress,
              ),
              const SizedBox(height: 5),
              Text(
                _l(_recalcText),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],

            const SizedBox(height: 10),

            OutlinedButton.icon(
              key: const ValueKey('cargo-list-download'),
              onPressed: _selected == null || _exporting || _recalculating
                  ? null : () => _export(cargoOnly: true),
              icon: const Icon(Icons.download_outlined),
              label: Text(_downloadText( '입고 내역만 Excel', 'Cargo list only · Excel', 'Excel · ລາຍການຮັບສິນຄ້າ')),
            ),
            const SizedBox(height: 8),
            if (_canDownloadFull) FilledButton.icon(
              onPressed: _selected == null || _exporting || _recalculating
                  ? null
                  : () => _export(),
              icon: const Icon(Icons.download_outlined),
              label: Text(
                _l(_exporting
                    ? 'Excel 생성 중...'
                    : 'Excel 다운로드 및 저장 위치 선택'),
              ),
            ),

            ],
            const SizedBox(height: 18),
            Text(
              _l(_message),
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ],
        ),
      );
}
