import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../models/app_user.dart';
import 'auth_service.dart';
import 'excel_base_preview.dart';
import 'excel_customer_review.dart';
import 'excel_file_metadata.dart';
import 'excel_import_service.dart';
import 'global_notice_service.dart';

enum ExcelImportJobStatus {
  queued,
  processing,
  review,
  completed,
  warning,
  failed,
}

class ExcelImportJob {
  ExcelImportJob({
    required this.id,
    required this.fileName,
    required this.bytes,
    required this.routeLabel,
    required this.year,
    required this.voyage,
  });

  final String id;
  final String fileName;
  final Uint8List bytes;
  final String routeLabel;
  final int year;
  final String voyage;
  final _ownerId = AuthService.instance.currentUser?.id;
  ExcelBasePreview? preview;
  ExcelCustomerReview? customerReview;
  ExcelCustomerApproval? _customerApproval;
  final _ownerRole = AuthService.instance.currentUser?.role;

  bool get visible {
    final current = AuthService.instance.currentUser;
    return _ownerId == current?.id &&
        (preview == null || current?.role == UserRole.admin) &&
        (customerReview == null ||
            (current?.role == _ownerRole &&
                (_ownerRole == UserRole.admin || _ownerRole == UserRole.staff)));
  }

  ExcelImportJobStatus status = ExcelImportJobStatus.queued;
  double progress = 0.08;
  String message = '접수 완료 · 처리 대기';
}

class ExcelImportQueueService extends ChangeNotifier {
  ExcelImportQueueService._();
  static final ExcelImportQueueService instance = ExcelImportQueueService._();

  final List<ExcelImportJob> _jobs = <ExcelImportJob>[];
  bool _draining = false;

  List<ExcelImportJob> get jobs => List.unmodifiable(_jobs.where((job) => job.visible));
  bool get isProcessing => _draining;
  int get pendingCount => _jobs.where((job) =>
      job.status == ExcelImportJobStatus.queued ||
      job.status == ExcelImportJobStatus.processing).length;

  Future<bool> pickAndEnqueueOne() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ExcelFileMetadataParser.supportedExtensions,
    );
    if (picked == null) return false;

    final meta = ExcelFileMetadataParser.tryParse(picked.name);
    if (meta == null) {
      _jobs.insert(
        0,
        ExcelImportJob(
          id: '${DateTime.now().microsecondsSinceEpoch}-${picked.name}',
          fileName: picked.name,
          bytes: Uint8List(0),
          routeLabel: '-',
          year: 0,
          voyage: '-',
        )
          ..status = ExcelImportJobStatus.failed
          ..progress = 1
          ..message =
              '파일명 확인 필요 · 경로(LKS/KR_LA_SEA), 연도(2026), '
              '항차(V08/08항차)가 들어가야 합니다. 설명 문구는 자유롭게 추가할 수 있습니다.',
      );
      notifyListeners();
      return false;
    }

    final bytes = await picked.readAsBytes();
    final job = ExcelImportJob(
      id: '${DateTime.now().microsecondsSinceEpoch}-${picked.name}',
      fileName: picked.name,
      bytes: bytes,
      routeLabel: meta.routeLabel,
      year: meta.year,
      voyage: meta.voyage,
    );
    _jobs.insert(0, job);
    notifyListeners();

    if (!_draining) unawaited(_drain());
    return true;
  }

  void resolveReview(ExcelImportJob job, ExcelBasePreview preview, {required bool apply}) {
    if (!job.visible || job.status != ExcelImportJobStatus.review ||
        job.preview != preview || preview.errors.isNotEmpty) return;
    if (apply) {
      job.status = ExcelImportJobStatus.queued;
      job.message = '반영 전 재검사 대기';
      if (!_draining) unawaited(_drain());
    } else {
      _jobs.remove(job);
    }
    notifyListeners();
  }

  void resolveCustomers(ExcelImportJob job, ExcelCustomerReview review,
      ExcelCustomerApproval? approval) {
    if (!job.visible || !_jobs.contains(job) || job.status != ExcelImportJobStatus.review ||
        job.customerReview != review) return;
    if (approval == null) {
      _jobs.remove(job);
      job.customerReview = null;
    } else {
      job._customerApproval = approval;
      job.status = ExcelImportJobStatus.queued;
      job.message = '고객 정보 재확인 대기';
      if (!_draining) unawaited(_drain());
    }
    notifyListeners();
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    notifyListeners();

    try {
      while (true) {
        ExcelImportJob? next;
        for (final job in _jobs.reversed) {
          if (job.status == ExcelImportJobStatus.queued) {
            next = job;
            break;
          }
        }
        if (next == null) break;

        next.status = ExcelImportJobStatus.processing;
        next.progress = 0.12;
        next.message = '12% · Excel 구조 확인 중';
        notifyListeners();

        try {
          if (!next.visible) throw StateError('계정이 변경되었습니다. 다시 접수해 주세요.');
          final result = await ExcelImportService.instance.importBytes(
            next.bytes,
            fileName: next.fileName,
            approvedPreview: next.preview,
            approvedCustomers: next._customerApproval,
            onProgress: (progress, message) {
              next!.progress = progress;
              next.message = '${(progress * 100).round()}% · $message';
              notifyListeners();
            },
          );
          next.progress = 1;
          next._customerApproval = null;
          next.customerReview = result.customerReview;
          if (next.customerReview != null) {
            next.status = ExcelImportJobStatus.review;
            next.message = result.message;
            GlobalNoticeService.instance.show(
              '${next.routeLabel} · ${next.voyage}항차 · 고객 확인 대기',
            );
            notifyListeners();
            continue;
          }
          final preview = result.basePreview;
          if (preview != null) {
            next.preview = preview;
            next.status = preview.errors.isEmpty
                ? ExcelImportJobStatus.review
                : ExcelImportJobStatus.failed;
            next.message = result.message;
            GlobalNoticeService.instance.show(
              '${next.routeLabel} · BASE ${preview.errors.isEmpty ? '확인 대기' : '오류 확인 필요'}',
              error: preview.errors.isNotEmpty,
            );
            notifyListeners();
            continue;
          }
          next.status = result.customerRulesWaitingForPhone > 0 ||
                  result.changeRequests > 0 ||
                  result.alreadyPending > 0 ||
                  result.protectedRows > 0
              ? ExcelImportJobStatus.warning
              : ExcelImportJobStatus.completed;
          next.message = next.voyage == '00' ? result.message :
              '작업 완료 · 신규 ${result.inserted}건 · 수정 요청 ${result.updatedRows}건 · 삭제 요청 ${result.removedRows}건 · 복원 요청 ${result.restoredRows}건'
              '${result.changeRequests > 0 ? ' · 변경 승인 요청 ${result.changeRequests}건' : ''}'
              ' · 동일 ${result.unchanged}건 저장 생략'
              '${result.alreadyPending > 0 ? ' · 기존 요청 ${result.alreadyPending}건 유지' : ''}'
              '${result.protectedRows > 0 ? ' · 삭제 보호 ${result.protectedRows}건' : ''}'
              ' · 비화물 ${result.skipped}건'
              '${result.customerRulesWaitingForPhone > 0 ? ' · 할인 전화번호 대기 ${result.customerRulesWaitingForPhone}건' : ''}';
          GlobalNoticeService.instance.show(
            '업로드 완료 · ${next.routeLabel} · ${next.year}년 · ${next.voyage}항차'
            '${next.status == ExcelImportJobStatus.warning ? ' · 확인 필요' : ''}',
          );
        } catch (error) {
          next.progress = 1;
          next.status = ExcelImportJobStatus.failed;
          next.preview = null;
          next.customerReview = null;
          next._customerApproval = null;
          next.message = error is PostgrestException && next.voyage == '00'
              ? 'BASE 반영 실패 · ${error.message}\n최신 BASE를 확인한 뒤 다시 접수해 주세요.'
              : '처리 실패: $error';
          GlobalNoticeService.instance.show(
            '업로드 실패 · ${next.routeLabel} · ${next.year}년 · ${next.voyage}항차', error: true);
        }

        notifyListeners();
      }
    } finally {
      _draining = false;
      notifyListeners();
    }
  }

  void clearFinished() {
    _jobs.removeWhere((job) =>
        job.status == ExcelImportJobStatus.completed ||
        job.status == ExcelImportJobStatus.warning ||
        job.status == ExcelImportJobStatus.failed);
    notifyListeners();
  }

}
