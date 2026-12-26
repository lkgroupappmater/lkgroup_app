import 'package:flutter/material.dart';

import '../core/app_language.dart';
import 'excel_customer_review_actions.dart';
import '../services/excel_base_preview.dart';
import '../services/excel_import_queue_service.dart';

/// Both file management screens share a single approval and error display.
class ExcelBaseReviewActions extends StatelessWidget {
  const ExcelBaseReviewActions({super.key, required this.job, this.language = AppLanguage.korean});

  final AppLanguage language;

  final ExcelImportJob job;

  ExcelImportQueueService get _queue => ExcelImportQueueService.instance;

  Future<void> _reviewBase(BuildContext context, ExcelBasePreview preview) async {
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
    if (context.mounted && apply == true) _queue.resolveReview(job, preview, apply: true);
  }

  @override
  Widget build(BuildContext context) {
    final customers = job.customerReview;
    if (customers != null && job.visible && job.status == ExcelImportJobStatus.review) {
      return ExcelCustomerReviewActions(job: job, review: customers, language: language);
    }
    final preview = job.preview;
    if (preview == null || job.status == ExcelImportJobStatus.processing ||
        job.status == ExcelImportJobStatus.queued) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (preview.errors.isNotEmpty)
          SelectableText(preview.errors.first, style: TextStyle(color: Colors.red.shade800)),
        TextButton.icon(
          icon: const Icon(Icons.fact_check_outlined),
          onPressed: () => _reviewBase(context, preview),
          label: Text('${preview.summary} · 상세 보기'),
        ),
        if (job.status == ExcelImportJobStatus.review)
          TextButton(
            onPressed: () => _queue.resolveReview(job, preview, apply: false),
            child: const Text('반영 대기 취소'),
          ),
      ],
    );
  }
}
