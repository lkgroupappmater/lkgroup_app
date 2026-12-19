import '../core/shipment_period_labels.dart';
import '../core/route_catalog.dart';
import '../core/operational_localizations.dart';
import '../core/app_language.dart';
import 'package:flutter/material.dart';

import '../core/app_colors.dart';
import '../services/excel_base_preview.dart';
import '../services/excel_import_queue_service.dart';
import '../services/excel_bulk_management_service.dart';
import '../services/recalculation_job_service.dart';

class ExcelUploadScreen extends StatefulWidget {
  const ExcelUploadScreen({super.key, this.language = AppLanguage.korean});

  final AppLanguage language;
  @override
  State<ExcelUploadScreen> createState() => _ExcelUploadScreenState();
}

class _ExcelUploadScreenState extends State<ExcelUploadScreen> {
  String _l(String value) => OperationalLocalizations.text(widget.language, value);
  String _routeText(String value) => RouteCatalog.localizedLabel(value, widget.language);

  final _recalc = RecalculationJobService.instance;
  bool get _recalculating => _recalc.running;
  final _queue = ExcelImportQueueService.instance;
  List<ExcelBulkBatch> _batches = const [];
  String? _route;
  int? _year;
  String? _voyage;
  bool _loadingBatches = true;
  String _recalculateMessage = '';

  String _message =
      '파일명에 포함된 운송 경로·년도·항차를 확인해 즉시 접수합니다. '
      '접수 후에는 이 화면에서 나가 다른 업무를 해도 앱이 켜져 있는 동안 순차 처리됩니다.';

  @override
  void initState() {
    super.initState();
    _recalculateMessage = _recalc.message;
    _queue.addListener(_refresh);
    _recalc.addListener(_refresh);
    _loadBatches();
  }

  @override
  void dispose() {
    _queue.removeListener(_refresh);
    _recalc.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {
      _recalculateMessage = _recalc.message;
    });
  }


  List<String> get _routes => _batches
      .map((e) => e.route)
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  List<int> get _years {
    final values = _batches
        .where((e) => _route == null || e.route == _route)
        .map((e) => e.year)
        .where((e) => e > 0)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    return values;
  }

  List<String> get _voyages {
    final values = _batches
        .where((e) =>
            (_route == null || e.route == _route) &&
            (_year == null || e.year == _year))
        .map((e) => e.voyage)
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return values;
  }

  Future<void> _loadBatches() async {
    try {
      final batches = await ExcelBulkManagementService.instance.listBatches();
      if (!mounted) return;
      setState(() {
        _batches = batches;
        _loadingBatches = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingBatches = false;
        _recalculateMessage = '현재 데이터 목록 조회 실패: $error';
      });
    }
  }

  Future<void> _recalculateSelected() async {
    if (_route == null || _year == null || _voyage == null || _recalculating) {
      return;
    }

    await _recalc.start(
      route: _route!,
      year: _year!,
      voyage: _voyage!,
    );

    if (!mounted) return;
    setState(() {
      _recalculateMessage = _recalc.message;
    });
  }

  Future<void> _pick() async {
    try {
      final accepted = await _queue.pickAndEnqueueOne();
      if (!mounted) return;
      setState(() {
        _message = accepted
            ? '파일 접수 완료. BASE는 아래 작업 현황에서 상세 내용을 확인하고 반영해 주세요.'
            : '파일을 선택하지 않았거나 기본 파일명 검사를 통과하지 못했습니다.';
      });
    } catch (error) {
      if (mounted) setState(() => _message = '파일 접수 실패: $error');
    }
  }

  Color _statusColor(ExcelImportJobStatus status) {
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

  String _statusText(ExcelImportJobStatus status) {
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

  Future<void> _reviewBase(ExcelImportJob job, ExcelBasePreview preview) async {
    final pending = job.status == ExcelImportJobStatus.review;
    final lines = [...preview.errors, ...preview.warnings, ...preview.changes];
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .84,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('BASE · ${preview.summary}', style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(job.fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
              const Divider(),
              Expanded(
                child: lines.isEmpty
                    ? const Text('비교한 규칙에 변경이 없습니다. 반영하면 BASE 원본이 갱신됩니다.')
                    : ListView.separated(
                        itemCount: lines.length,
                        separatorBuilder: (_, __) => const Divider(),
                        itemBuilder: (_, i) {
                          final error = i < preview.errors.length;
                          final warning = !error && i < preview.errors.length + preview.warnings.length;
                          final tag = error ? '오류' : warning ? '확인' : '변경';
                          return SelectableText('[$tag] ${lines[i]}',
                              style: TextStyle(color: error ? Colors.red.shade800
                                  : warning ? Colors.orange.shade900 : null));
                        },
                      ),
              ),
              if (pending) ...[
                if (preview.deletions > 0)
                  Text('삭제 ${preview.deletions}건이 포함됩니다. 누락된 행과 빈 배송지를 확인해 주세요.',
                      style: TextStyle(color: Colors.red.shade800, fontWeight: FontWeight.bold)),
                const Text('배송과 Remark는 같은 항목을 쓰는 다른 경로에도 반영됩니다.'),
              ],
              OverflowBar(children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('닫기'),
                ),
                if (pending)
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(preview.deletions > 0 ? '삭제 포함 BASE 반영' : '확인 후 BASE 반영'),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (mounted && apply == true) _queue.resolveReview(job, preview, apply: true);
  }

  Widget _jobCard(ExcelImportJob job) {
    final color = _statusColor(job.status);
    final preview = job.preview;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    job.fileName,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _l(job.status == ExcelImportJobStatus.processing
                      ? '% 진행중'
                      : _statusText(job.status)),
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              '${_routeText(job.routeLabel)} · '
              '${job.year == 0 ? '-' : '${job.year}년'} · '
              '${job.voyage == '-' ? '-' : ShipmentPeriodLabels.voyage(job.voyage, widget.language)}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: job.progress,
              minHeight: 8,
            ),
            const SizedBox(height: 7),
            SelectableText(
              job.message,
              style: TextStyle(
                fontSize: 12,
                color: job.status == ExcelImportJobStatus.failed
                    ? Colors.redAccent
                    : AppColors.textSecondary,
              ),
            ),
            if (preview != null && job.status != ExcelImportJobStatus.processing &&
                job.status != ExcelImportJobStatus.queued) ...[
              if (preview.errors.isNotEmpty)
                SelectableText(preview.errors.first, style: TextStyle(color: Colors.red.shade800)),
              TextButton.icon(
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: () => _reviewBase(job, preview),
                label: Text('${preview.summary} · 상세 보기'),
              ),
              if (job.status == ExcelImportJobStatus.review)
                TextButton(
                  onPressed: () => _queue.resolveReview(job, preview, apply: false),
                  child: const Text('반영 대기 취소'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_l('화물 데이타 엑셀 업로드 및 Update')),
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.white,
        ),
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: ListView(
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
              const SizedBox(height: 10),
              Text(
                _l('기초 접수 검사: XLSX/XLSM · 운송 경로 · 년도 · 항차\n'
                '예: KR_LA_SEA_2026_V08_SHIPMENTS.xlsx\n'
                '또는: 2026년 LKS 08항차 최종본.xlsm\n'
                '경로·년도·항차만 포함하면 앞뒤 파일명은 자유롭게 사용할 수 있습니다.\n\n'
                '총괄 관리자 업로드는 해당 항차의 전체 Excel을 기준으로 수정·삭제·복원 요청을 변경·정정 승인에 등록합니다. '
                '명세서 번호를 포함한 기존 화물의 모든 변경은 승인 후 반영됩니다. 삭제 승인 후 30일 동안 복구할 수 있습니다.\n'
                '직원·협력사 업로드는 기존 변경 승인 절차를 따릅니다.'),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.add_to_queue),
                label: Text(_l('Excel 파일 추가 / 업로드 접수')),
              ),
              const SizedBox(height: 10),
              Text(
                _l(_message),
                style: const TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),
              const Divider(height: 34),
              Text(
                _l('현재 데이터 재연산 및 Update'),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                _l('직접 데이터 수정 또는 고객/배송/할인 규칙 변경 후 반영이 의심될 때 '
                '선택 항차의 영수번호·구획·자동 특이사항·할인/정산을 다시 계산합니다.'),
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              if (_loadingBatches)
                const LinearProgressIndicator()
              else ...[
                DropdownButtonFormField<String>(
                  value: _route,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: _l('운송 경로'),
                    border: OutlineInputBorder(),
                  ),
                  items: _routes
                      .map((e) => DropdownMenuItem(value: e, child: Text(_routeText(e))))
                      .toList(),
                  onChanged: _recalculating
                      ? null
                      : (value) {
                          setState(() {
                            _route = value;
                            _year = null;
                            _voyage = null;
                          });
                        },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: _year,
                  decoration: InputDecoration(
                    labelText: _l('년도'),
                    border: OutlineInputBorder(),
                  ),
                  items: _years
                      .map((e) =>
                          DropdownMenuItem(value: e, child: Text(ShipmentPeriodLabels.year(e, widget.language))))
                      .toList(),
                  onChanged: _route == null || _recalculating
                      ? null
                      : (value) {
                          setState(() {
                            _year = value;
                            _voyage = null;
                          });
                        },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _voyage,
                  decoration: InputDecoration(
                    labelText: _l('항차'),
                    border: OutlineInputBorder(),
                  ),
                  items: _voyages
                      .map((e) => DropdownMenuItem(
                            value: e,
                            child: Text(ShipmentPeriodLabels.voyage(e, widget.language)),
                          ))
                      .toList(),
                  onChanged: _year == null || _recalculating
                      ? null
                      : (value) => setState(() => _voyage = value),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _route == null ||
                          _year == null ||
                          _voyage == null ||
                          _recalculating
                      ? null
                      : _recalculateSelected,
                  icon: _recalculating
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: Text(_l('재연산 및 Update')),
                ),
              ],
              if ((_recalculateMessage.isNotEmpty || RecalculationJobService.instance.message.isNotEmpty)) ...[
                const SizedBox(height: 8),
                Text(
                  _l(_recalculateMessage),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              if (_queue.jobs.isNotEmpty) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _l('업로드 / 처리 작업 현황'),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    if (!_queue.isProcessing && _queue.pendingCount == 0)
                      TextButton(
                        onPressed: _queue.clearFinished,
                        child: Text(_l('완료 목록 지우기')),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ..._queue.jobs.map(_jobCard),
              ],
            ],
          ),
        ),
      );
}
