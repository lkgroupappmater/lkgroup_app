import 'excel_workbook_appearance.dart';
import '../core/customer_discounts.dart';
import '../models/app_user.dart';
import 'auth_service.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions, PostgrestException;
import '../core/route_catalog.dart';
import 'excel_base_preview.dart';
import 'excel_customer_review.dart';
import 'excel_file_metadata.dart';
import 'excel_upload_transport.dart';
import 'automation_workbook_rules.dart';
import 'shipment_service.dart';
import 'supabase_service.dart';
import '../config/supabase_config.dart';

class ExcelImportResult {
  const ExcelImportResult({
    required this.inserted,
    required this.skipped,
    required this.customerRules,
    this.changeRequests = 0,
    this.unchanged = 0,
    this.alreadyPending = 0,
    this.protectedRows = 0,
    this.updatedRows = 0,
    this.removedRows = 0,
    this.restoredRows = 0,
    this.customerRulesWaitingForPhone = 0,
    this.basePreview,
    this.customerReview,
    this.message = '',
  });

  final int inserted;
  // Box No.가 없어서 화물로 처리하지 않은 요약/합계/안내 등의 비화물 행.
  final int skipped;
  // 이름+전화번호가 모두 있어 실제 적용 가능한 고객 할인규칙.
  final int customerRules;
  // 기존 화물은 즉시 덮어쓰지 않고 변경 승인 요청으로 분리합니다.
  final int changeRequests;
  final int unchanged;
  final int alreadyPending;
  final int protectedRows;
  final int updatedRows;
  final int removedRows;
  final int restoredRows;
  // 이름/할인율은 있으나 전화번호가 없어 안전상 적용 대기 중인 규칙.
  final int customerRulesWaitingForPhone;
  final ExcelBasePreview? basePreview;
  final ExcelCustomerReview? customerReview;
  final String message;
}

class _DeliveryRowStyle {
  const _DeliveryRowStyle({
    this.greenColumns = const <int>{},
    this.yellowColumns = const <int>{},
    this.orangeColumns = const <int>{},
  });

  final Set<int> greenColumns;
  final Set<int> yellowColumns;
  final Set<int> orangeColumns;

  bool get isCity => greenColumns.isNotEmpty;

  int priorityFor(int? companyColumn, int? destinationColumn) {
    bool has(Set<int> columns) {
      if (companyColumn != null && columns.contains(companyColumn)) return true;
      if (destinationColumn != null && columns.contains(destinationColumn)) return true;
      return companyColumn == null && destinationColumn == null && columns.isNotEmpty;
    }

    // BASE 업무 우선순위: 노란색 > 주황색 > 흰색(기본).
    if (has(yellowColumns)) return 3;
    if (has(orangeColumns)) return 2;
    return 1;
  }

  bool preferredFor(int? companyColumn, int? destinationColumn) =>
      priorityFor(companyColumn, destinationColumn) == 3;
}

class ExcelImportService {
  ExcelImportService._();
  static final ExcelImportService instance = ExcelImportService._();

  Future<ExcelImportResult> pickAndImport() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ExcelFileMetadataParser.supportedExtensions,
    );
    if (picked == null) {
      return const ExcelImportResult(
        inserted: 0,
        skipped: 0,
        customerRules: 0,
        message: '파일을 선택하지 않았습니다.',
      );
    }
    final bytes = await picked.readAsBytes();
    return importBytes(bytes, fileName: picked.name);
  }

  /// BASE writes always use the original approval token. The server checks the
  /// complete payload and current DB state inside the transaction. A stale
  /// review returns to the queue without retrying the write.
  static Future<ExcelBasePreview?> previewOrApplyBase({
    required String routeKey,
    required int year,
    required String fileName,
    required Map<String, dynamic> rules,
    ExcelBasePreview? approvedPreview,
  }) async {
    final params = <String, dynamic>{'p_route_key': routeKey, 'p_rules': rules};
    Future<ExcelBasePreview> inspect() async {
      try {
        final data = await SupabaseService.client.rpc('admin_preview_excel_base_rules',
            params: params);
        return ExcelBasePreview.parse(data);
      } on PostgrestException catch (error) {
        throw StateError(error.code == '42501'
            ? 'BASE 검사 권한을 확인해 주세요.'
            : '서버에서 BASE를 검사할 수 없습니다. 다시 확인해 주세요.');
      }
    }

    if (approvedPreview == null || approvedPreview.errors.isNotEmpty) return inspect();
    try {
      await SupabaseService.client.rpc('admin_apply_excel_base_rules', params: {
        ...params,
        'p_year': year,
        'p_file_name': fileName,
        'p_preview_token': approvedPreview.previewToken,
      });
    } on PostgrestException catch (error) {
      final refreshed = await inspect();
      if (error.message.contains('BASE_PREVIEW_STALE') ||
          !refreshed.approvedBy(approvedPreview)) return refreshed;
      rethrow;
    }
    return null;
  }

  Future<ExcelImportResult> importBytes(
    Uint8List bytes, {
    required String fileName,
    ExcelBasePreview? approvedPreview,
    ExcelCustomerApproval? approvedCustomers,
    void Function(double progress, String message)? onProgress,
  }) async {
    onProgress?.call(0.12, 'Excel 구조 확인 중');
    final workbook = _readRawWorkbook(bytes);
    onProgress?.call(0.25, '화물 행 분석 중');
    final meta = ExcelFileMetadataParser.tryParse(fileName);
    if (meta == null) {
      throw StateError(
        '파일명에 운송 경로(LKS/KR_LA_SEA), 연도(2026), '
        '항차(V01/01항차)를 넣어 주세요. 앞뒤 설명 문구는 자유롭게 사용할 수 있습니다.',
      );
    }

    final routeKey = meta.routeKey;
    final routeLabel = RouteCatalog.labelForKey(routeKey);
    final year = meta.year;
    final voyage = meta.voyage;
    final isBaseUpdate = voyage == '00';
    final policyRules = <String, dynamic>{'appearance': ExcelWorkbookAppearance.read(bytes)};

    // V00 is NEVER a real shipment voyage.
    // It is a route-wide BASE/policy workbook. Even if a template happens to
    // contain reserved cargo numbers/formulas, V00 must not upsert shipments.
    if (isBaseUpdate) {
      final owner = AuthService.instance.currentUser;
      if (!SupabaseConfig.isConfigured || owner?.role != UserRole.admin) {
        throw StateError('BASE 확인 및 반영은 로그인한 총괄 관리자만 가능합니다.');
      }
      onProgress?.call(0.30, 'V00 BASE 확인 · 실제 화물 데이터는 변경하지 않습니다');
      final legacyLocations = <int, Map<String, dynamic>>{};
      await _importLocalDeliveryProfiles(bytes, workbook, routeKey: routeKey,
          policyRules: policyRules, legacyLocations: legacyLocations);

      onProgress?.call(0.45, '시내·지방배송 BASE 읽기 완료 · 할인 고객 확인 중');
      final customerRuleResult =
          await _importCustomerDiscountRules(workbook, routeKey: routeKey,
              policyRules: policyRules, includeLocations: true);
      await _importStatementShareRules(workbook, routeKey: routeKey,
          policyRules: policyRules, includeLocations: true);

      final deliveryRows = (policyRules['deliveries'] as List?)?.cast<Map<String, dynamic>>() ??
          const <Map<String, dynamic>>[];
      final previewRules = {
        ...policyRules,
        // Send identical source coordinates on both preview and apply.
        if (legacyLocations.isNotEmpty)
          'deliveries': [
            for (final row in deliveryRows)
              {...row, ...?legacyLocations[row['source_no']]},
          ],
      };

      ExcelImportResult review(ExcelBasePreview preview) => ExcelImportResult(
          inserted: 0, skipped: 0, customerRules: 0, basePreview: preview,
          message: preview.errors.isNotEmpty
              ? '반영 중단 · 오류 위치를 확인하고 수정 후 다시 업로드해 주세요.'
              : approvedPreview == null
                  ? '반영 전 · 변경 내용을 확인해 주세요.'
                  : '검사 결과가 달라졌습니다. 변경 내용을 다시 확인해 주세요.');

      // The queue reuses the same file bytes on confirmation. No customer
      // registration, template update or other write precedes approval.
      onProgress?.call(0.55, 'BASE 중복 및 변경 내용 확인 중');
      if (SupabaseService.client.auth.currentUser?.id != owner!.id) {
        throw StateError('로그인 계정이 변경되었습니다. 파일을 다시 선택해 주세요.');
      }
      final preview = await previewOrApplyBase(
        routeKey: routeKey, year: year, fileName: fileName,
        rules: previewRules, approvedPreview: approvedPreview,
      );
      if (preview != null) return review(preview);
      final customers = <Map<String, dynamic>>[
        if (legacyLocations.isEmpty)
          for (final row in deliveryRows)
            if ('${row['destination_address'] ?? ''}'.trim().isNotEmpty)
              {'name': row['customer_name'], 'phone': row['phone_display'] ?? row['phone']},
        for (final row in workbook['물품 입고 내역']?.skip(5) ?? <List<String>>[])
          if (row.length > 5 && row[4].trim().isNotEmpty)
            {'name': row[4], 'phone': row[5]},
      ];
      if (customers.isNotEmpty) {
        await SupabaseService.client.rpc('admin_register_excel_customers', params: {'p_rows': customers});
      }
      await _importIdentityControls(workbook, routeKey, routeLabel, year, voyage);
      if (SupabaseConfig.isConfigured) {
        await _saveWorkbookTemplate(bytes: bytes, fileName: fileName,
          routeKey: routeKey, routeLabel: routeLabel, year: year, voyage: voyage);
      }

      onProgress?.call(1.0, 'V00 BASE Update 완료');
      return ExcelImportResult(
        inserted: 0,
        skipped: 0,
        customerRules: customerRuleResult.applied,
        customerRulesWaitingForPhone:
            customerRuleResult.waitingForPhone,
        message:
            'V00 BASE Update 완료: 실제 화물은 추가/삭제/덮어쓰기 하지 않고, '
            '$routeLabel 경로의 기준 원본·할인·선공유 규칙을 갱신했습니다. '
            '같은 고객의 지방·시내배송과 Remark는 해당 항목을 사용하는 경로에 함께 반영됩니다. '
            '항차별 예외는 유지됩니다.',
      );
    }

    final rows = <Map<String, dynamic>>[];
    final boxRows = <String, List<int>>{};
    var skipped = 0;

    final cargoRows = workbook['물품 입고 내역'];
    if (cargoRows == null || _findHeaderRow(cargoRows) < 0) {
      throw const FormatException('물품 입고 내역 시트와 화물번호 헤더를 확인해 주세요. 반영하지 않았습니다.');
    }
    if (cargoRows != null) {
      final headerIndex = _findHeaderRow(cargoRows);
      if (headerIndex >= 0) {
        final headers =
            cargoRows[headerIndex].map(_normalise).toList(growable: false);
        if (!['box_number', 'invoice_number', 'consignee_name', 'consignee_phone', 'quantity'].every(headers.contains)) {
          throw const FormatException('화물번호·송장번호·이름·전화번호·수량 열이 필요합니다.');
        }

        for (var index = headerIndex + 1; index < cargoRows.length; index++) {
          final row = cargoRows[index];
          final location = '물품 입고 내역 ${index + 1}행';
          final map = <String, dynamic>{};
          for (var i = 0; i < headers.length && i < row.length; i++) {
            if (headers[i].isNotEmpty) map[headers[i]] = row[i].trim();
          }

          final box = '${map['box_number'] ?? ''}'.trim();
          if (box.isEmpty) {
            if (['invoice_number','consignee_name','consignee_phone'].any((key) => '${map[key] ?? ''}'.trim().isNotEmpty) &&
                !RegExp(r'합계|총계|total', caseSensitive: false).hasMatch(row.join(' '))) {
              throw FormatException('$location · 화물번호를 입력해 주세요.');
            }
            if (row.any((cell) => cell.trim().isNotEmpty)) skipped++;
            continue;
          }

          // A lookup warning is not a final bill number or a populated row.
          if (RegExp(r'^(?:[A-Z]+\s+\d{4,5}\s+\(임시\)|ID\s*확인\s*필요)$')
              .hasMatch('${map['receipt_number'] ?? ''}'.trim())) {
            map.remove('receipt_number');
          }

          // 미사용 예약행(S001 등)만 있는 빈 행은 업로드하지 않습니다.
          final hasBusinessData = [
            map['invoice_number'],
            map['sender_name'],
            map['consignee_name'],
            map['consignee_phone'],
            map['contents'],
            map['receipt_number'],
            map['weight_kg'],
          ].any((v) => '${v ?? ''}'.trim().isNotEmpty);
          if (!hasBusinessData) continue;
          // Older templates have neither header. A blank in the new color
          // column explicitly restores automatic highlighting.
          if (headers.contains('receipt_review_override')) {
            final color = '${map['receipt_review_override'] ?? ''}'.trim();
            if (!const {'', '자동', '표시 없음', '노랑', '주황', '초록', '파랑', '보라'}.contains(color)) {
              throw FormatException('$location · $box · 확인 표시색 목록에서 색을 선택해 주세요.');
            }
            map['receipt_review_override'] = color.isEmpty || color == '자동' ? null : color;
          }
          final suggested = '${map.remove('receipt_review_suggested') ?? ''}'.toUpperCase();
          if (suggested.isNotEmpty && suggested != '#LK_UNCALCULATED!') {
            if (!const {'1', '0', 'TRUE', 'FALSE'}.contains(suggested)) {
              throw FormatException('$location · $box · 추천 확인 필요 값을 다시 계산해 주세요.');
            }
            map['receipt_review_suggested'] = suggested == '1' || suggested == 'TRUE';
          }
          for (final field in ['box_number','invoice_number','sender_name','consignee_name','consignee_phone','contents','package_type','quantity','weight_kg','length_cm','width_cm','height_cm','received_at']) {
            if (RegExp(r'^#(?:REF!|VALUE!|DIV/0!|N/A|NAME\?|NUM!|NULL!|LK_UNCALCULATED!)$').hasMatch('${map[field] ?? ''}')) {
              final label = cargoRows[headerIndex][headers.indexOf(field)];
              throw FormatException('$location · $box · $label 값이 ${map[field]}입니다. Excel에서 수식을 확인한 뒤 다시 계산해 주세요.');
            }
          }
          for (final field in ['quantity','weight_kg','length_cm','width_cm','height_cm']) {
            final raw = '${map[field] ?? ''}'.trim().replaceAll(',', '');
            final number = num.tryParse(raw);
            if (raw.isNotEmpty && (number == null || !number.isFinite || number < 0 ||
                (field == 'quantity' && (number < 1 || number > 999999 || number != number.truncate())))) {
              final label = cargoRows[headerIndex][headers.indexOf(field)];
              final expected = field == 'quantity' ? '1~999999 사이의 정수' : '0 이상의 숫자';
              throw FormatException('$location · $box · $label 값 “$raw”을 $expected로 수정해 주세요.');
            }
            map[field] = raw;
          }

          // Excel 날짜 셀은 OOXML에서 2026-07-14 같은 문자열이 아니라
          // 46217 같은 serial number로 저장될 수 있습니다.
          // DB received_at은 date이므로 업로드 전에 ISO 날짜로 정규화합니다.
          final receivedAtRaw = '${map['received_at'] ?? ''}'.trim();
          if (receivedAtRaw.isNotEmpty) {
            map['received_at'] = _normaliseExcelDateValue(receivedAtRaw);
          }

          (boxRows[box.toLowerCase()] ??= <int>[]).add(index + 1);
          rows.add({
            ...map,
            'route': routeLabel,
            'shipment_year': year,
            'voyage': voyage,
            'import_key': '$routeLabel|$year|$voyage|$box',
            if (_unknownPrefixZone(map['consignee_name']))
              'unloading_zone': 'F'
            else if (routeKey == 'kr_la_air' &&
                '${map['unloading_zone'] ?? ''}'.trim().isEmpty)
              'unloading_zone': '102',
          });
        }
      }
    }


    // Never silently drop duplicates from an authoritative voyage snapshot.
    final duplicates = boxRows.entries.where((e) => e.value.length > 1);
    if (duplicates.isNotEmpty) {
      final locations = duplicates.map((e) =>
          '${e.key.toUpperCase()} · ${e.value.join(', ')}행').join('\n');
      throw FormatException('물품 입고 내역 · 중복 화물번호를 수정해 주세요.\n$locations');
    }
    final uniqueRows = rows;
    if (uniqueRows.isEmpty) throw const FormatException('화물 행이 없는 파일은 동기화할 수 없습니다.');
    // The review precedes both administrator registration and the first staff
    // chunk. Nothing is uploaded if the comparison fails or awaits a decision.
    final owner = AuthService.instance.currentUser;
    if (SupabaseConfig.isConfigured && owner?.role != UserRole.partner) {
      void checkOwner() {
        final current = AuthService.instance.currentUser;
        if (owner == null || (owner.role != UserRole.admin && owner.role != UserRole.staff) ||
            current?.id != owner.id || current?.role != owner.role ||
            SupabaseService.client.auth.currentUser?.id != owner.id) {
          throw StateError('업로드 계정 또는 권한이 변경됐습니다. 다시 접수해 주세요.');
        }
      }
      onProgress?.call(0.34, '신규 고객 등록 전 기존 고객 확인 중');
      final review = await ExcelCustomerReview.check(
        uniqueRows,
        approved: approvedCustomers,
        lookup: (contacts) async {
          checkOwner();
          final result = await SupabaseService.client.rpc(
            'review_excel_customers', params: {'p_rows': contacts});
          checkOwner();
          return result;
        },
      );
      checkOwner();
      if (review != null) {
        return ExcelImportResult(
          inserted: 0, skipped: skipped, customerRules: 0, customerReview: review,
          message: approvedCustomers == null
              ? '고객 ${review.groups.length}건 확인 대기 · 아직 저장하지 않았습니다.'
              : '추천 정보가 변경됐습니다. 다시 확인해 주세요.',
        );
      }
    } else if (approvedCustomers != null) {
      throw StateError('고객 확인을 계속할 수 없습니다. 다시 접수해 주세요.');
    }
    final synchronize = owner?.role == UserRole.admin;
    if (synchronize) {
      await SupabaseService.client.rpc('admin_register_excel_customers', params: {
        'p_rows': uniqueRows.map((row) => {
          'name': row['consignee_name'], 'phone': row['consignee_phone'],
        }).toList(growable: false),
      });
    }


    // Voyage policies are isolated from BASE defaults and other voyages.
    onProgress?.call(0.45, '항차 화물 비교 및 변경 승인 요청 등록 중');
    final importSummary = synchronize
        ? await ShipmentService.instance.synchronizeExcelRows(uniqueRows)
        : await ShipmentService.instance.importDifferencesFromRows(uniqueRows);
    await _importLocalDeliveryProfiles(bytes, workbook, routeKey: routeKey, policyRules: policyRules);
    onProgress?.call(0.72, '화물 비교 완료 · 고객 규칙 확인 중');
    final customerRuleResult =
        await _importCustomerDiscountRules(workbook, routeKey: routeKey, policyRules: policyRules);
    await _importStatementShareRules(workbook, routeKey: routeKey, policyRules: policyRules);
    await _saveWorkbookPolicy(routeKey, year, voyage, fileName, policyRules);

    if (SupabaseConfig.isConfigured && uniqueRows.isNotEmpty) {
      onProgress?.call(0.82, '승인된 명세서 번호 유지 · 고객 규칙 확인 중');
      await SupabaseService.client.rpc('admin_finalize_excel_batch_rules_fast', params: {
        'p_route': routeLabel, 'p_year': year, 'p_voyage': voyage, 'p_resequence': false,
      });
    }

    await _importIdentityControls(workbook, routeKey, routeLabel, year, voyage);
    if (SupabaseConfig.isConfigured && voyage != '00') {
      final fees = prepaidDeliveryCosts(workbook);
      if (fees.isNotEmpty) {
        await SupabaseService.client.rpc('import_excel_prepaid_delivery_costs', params: {
          'p_route_key': routeKey, 'p_year': year, 'p_voyage': voyage, 'p_rows': fees,
        });
      }
    }
    onProgress?.call(0.86, '최종 규칙 반영 완료 · 원본 Excel 보관 중');

    if (SupabaseConfig.isConfigured) {
      await _saveWorkbookTemplate(
        bytes: bytes,
        fileName: fileName,
        routeKey: routeKey,
        routeLabel: routeLabel,
        year: year,
        voyage: voyage,
      );
    }

    onProgress?.call(0.96, '최종 정리 중');

    final noCargoSheet =
        rows.isEmpty && !workbook.keys.any((name) => name.trim() == '물품 입고 내역');

    return ExcelImportResult(
      inserted: importSummary.newRows,
      skipped: skipped,
      customerRules: customerRuleResult.applied,
      changeRequests: importSummary.changeRequests,
      unchanged: importSummary.unchanged,
      alreadyPending: importSummary.alreadyPending,
      protectedRows: importSummary.protectedRows,
      updatedRows: importSummary.updatedRows,
      removedRows: importSummary.removedRows,
      restoredRows: importSummary.restoredRows,
      customerRulesWaitingForPhone: customerRuleResult.waitingForPhone,
      message: noCargoSheet
          ? '원본 Excel 템플릿은 안전하게 저장했습니다. 현재 1차 자동 화물 동기화는 "물품 입고 내역" 시트가 있는 파일부터 지원합니다.'
          : synchronize ? '신규 화물을 추가하고 수정·삭제·복원은 변경·정정 승인에 등록했습니다. 명세서 번호를 포함한 기존 화물은 승인 후 반영됩니다.' : '신규 화물 추가 및 기존 화물 변경 승인 요청을 반영했습니다.',
    );
  }

  static List<Map<String, dynamic>> prepaidDeliveryCosts(Map<String, List<List<String>>> book) {
    final rows = book['기타 비용 추가 입력'] ?? book['배송비 입력'] ?? const <List<String>>[];
    final fees = <Map<String, dynamic>>[];
    for (final row in rows) {
      String cell(int col) => col < row.length ? row[col].trim() : '';
      final receipt = cell(0), raw = cell(3);
      if (receipt.isEmpty || raw.isEmpty) continue;
      var type = cell(13);
      if (type != 'province' && type != 'city') {
        final note = cell(1).toLowerCase().replaceAll(RegExp(r'[\s_\-()（）:：]+'), '');
        final name = cell(2).replaceAll(RegExp(r'\s'), '');
        if (!RegExp(r'선결제|선결재|선불|prepaid|payinadvance').hasMatch(note)) continue;
        if (RegExp(r'^지방배송(비용|비|운임)?$').hasMatch(name)) {
          type = 'province';
        } else if (RegExp(r'^시내배송(비용|비|운임)?$').hasMatch(name)) {
          type = 'city';
        } else {
          continue;
        }
      }
      final amount = double.tryParse(raw);
      if (amount == null || !amount.isFinite || amount < 0) {
        throw FormatException('배송비 금액을 확인해 주세요. $receipt');
      }
      fees.add({'receipt_number': receipt, 'delivery_type': type,
        'cost_name': cell(2).isNotEmpty ? cell(2) : (type == 'province' ? '지방배송' : '시내배송'),
        'amount_usd': amount, 'discount_applies': cell(4) == '적용',
        'source_updated_at': cell(14).isEmpty ? null : cell(14)});
    }
    return fees;
  }

  Map<String, List<List<String>>> _readRawWorkbook(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes, verify: false);
    final files = <String, List<int>>{};
    for (final file in archive.files) {
      if (file.isFile) {
        files[file.name] = List<int>.from(file.content as List<int>);
      }
    }

    final workbookBytes = files['xl/workbook.xml'];
    final relsBytes = files['xl/_rels/workbook.xml.rels'];
    if (workbookBytes == null || relsBytes == null) {
      throw const FormatException('Excel workbook 구조를 찾지 못했습니다.');
    }

    final workbookXml = utf8.decode(workbookBytes, allowMalformed: true);
    final relsXml = utf8.decode(relsBytes, allowMalformed: true);
    final sharedStrings = _readSharedStrings(files['xl/sharedStrings.xml']);

    final relationships = <String, String>{};
    final relPattern = RegExp(
      r'<Relationship\b[^>]*\bId="([^"]+)"[^>]*\bTarget="([^"]+)"[^>]*/?>',
      caseSensitive: false,
    );
    for (final match in relPattern.allMatches(relsXml)) {
      relationships[match.group(1)!] = match.group(2)!;
    }

    final result = <String, List<List<String>>>{};
    final sheetPattern = RegExp(
      r'<sheet\b[^>]*\bname="([^"]+)"[^>]*\br:id="([^"]+)"[^>]*/?>',
      caseSensitive: false,
    );

    for (final match in sheetPattern.allMatches(workbookXml)) {
      final name = _xmlDecode(match.group(1) ?? '').trim();
      final relId = match.group(2) ?? '';
      final rawTarget = relationships[relId];
      if (rawTarget == null || rawTarget.isEmpty) continue;

      var target = rawTarget.replaceAll(r'\', '/');
      while (target.startsWith('../')) {
        target = target.substring(3);
      }
      if (target.startsWith('/')) target = target.substring(1);
      final path = target.startsWith('xl/') ? target : 'xl/$target';
      final sheetBytes = files[path];
      if (sheetBytes == null) continue;

      result[name] = _readWorksheetRows(
        utf8.decode(sheetBytes, allowMalformed: true),
        sharedStrings,
        strictCargo: name == '물품 입고 내역',
      );
    }

    return result;
  }

  List<String> _readSharedStrings(List<int>? bytes) {
    if (bytes == null) return const [];
    final xml = utf8.decode(bytes, allowMalformed: true);
    final values = <String>[];

    final siPattern = RegExp(
      r'<si\b[^>]*>([\s\S]*?)</si>',
      caseSensitive: false,
    );
    final textPattern = RegExp(
      r'<t(?:\s[^>]*)?>([\s\S]*?)</t>',
      caseSensitive: false,
    );

    for (final si in siPattern.allMatches(xml)) {
      final body = si.group(1) ?? '';
      final text = textPattern
          .allMatches(body)
          .map((match) => _xmlDecode(match.group(1) ?? ''))
          .join();
      values.add(text);
    }
    return values;
  }

  List<List<String>> _readWorksheetRows(
    String xml,
    List<String> sharedStrings, {
    bool strictCargo = false,
  }) {
    final rows = <List<String>>[];
    final rowPattern = RegExp(
      r'<row\b[^>]*?(?:/>|>([\s\S]*?)</row>)',
      caseSensitive: false,
    );
    // 중요: self-closing 빈 셀(<c .../>)이 다음 일반 셀(<c ...>...</c>)을
    // 삼키지 않도록 하나의 패턴으로 처리합니다.
    // 예: <c r="D6" .../><c r="E6" ...><v>...</v></c>
    // 기존 정규식은 D6부터 E6의 </c>까지 한 셀로 오인할 수 있었습니다.
    final cellPattern = RegExp(
      r'<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)',
      caseSensitive: false,
    );

    for (final rowMatch in rowPattern.allMatches(xml)) {
      final rowXml = rowMatch.group(1) ?? '';
      final values = <String>[];

      for (final cellMatch in cellPattern.allMatches(rowXml)) {
        final attrs = cellMatch.group(1) ?? '';
        final body = cellMatch.group(2) ?? '';
        final ref = RegExp(r'\br="([A-Z]+)\d+"', caseSensitive: false)
            .firstMatch(attrs)
            ?.group(1)
            ?.toUpperCase();
        if (ref == null) continue;

        final columnIndex = _columnIndex(ref);
        while (values.length <= columnIndex) {
          values.add('');
        }

        final type = RegExp(r'\bt="([^"]+)"', caseSensitive: false)
                .firstMatch(attrs)
                ?.group(1) ??
            '';
        String value;

        if (type == 'inlineStr') {
          final texts = RegExp(
            r'<t(?:\s[^>]*)?>([\s\S]*?)</t>',
            caseSensitive: false,
          ).allMatches(body);
          value =
              texts.map((m) => _xmlDecode(m.group(1) ?? '')).join();
        } else {
          final raw = RegExp(
                r'<v>([\s\S]*?)</v>',
                caseSensitive: false,
              ).firstMatch(body)?.group(1) ??
              '';
          if (strictCargo && RegExp(r'<f(?:\s|>|/)').hasMatch(body) && raw.isEmpty && type != 'str') {
            value = '#LK_UNCALCULATED!';
          } else if (type == 's') {
            final index = int.tryParse(raw.trim());
            value = index != null &&
                    index >= 0 &&
                    index < sharedStrings.length
                ? sharedStrings[index]
                : '';
          } else if (type == 'str') {
            value = _xmlDecode(raw);
          } else {
            value = raw.trim();
          }
        }

        values[columnIndex] = value;
      }
      final physicalRow = int.tryParse(RegExp(r'^<row\b[^>]*\br="(\d+)"')
          .firstMatch(rowMatch.group(0) ?? '')?.group(1) ?? '') ?? rows.length + 1;
      if (physicalRow < 1 || physicalRow > 1048576) {
        throw const FormatException('Excel 행 번호가 허용 범위를 벗어났습니다.');
      }
      while (rows.length < physicalRow - 1) { rows.add(<String>[]); }
      rows.add(values);
    }

    return rows;
  }

  int _columnIndex(String letters) {
    var result = 0;
    for (final unit in letters.codeUnits) {
      result = result * 26 + (unit - 64);
    }
    return result - 1;
  }

  String _xmlDecode(String value) {
    return value
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }

  Future<void> _importIdentityControls(Map<String, List<List<String>>> workbook, String routeKey, String routeLabel, int year, String voyage) async {
    if (!SupabaseConfig.isConfigured || AuthService.instance.currentUser?.role != UserRole.admin) return;
    String cell(List<String> row, int column) => column < row.length ? row[column].trim() : '';
    final controls = <Map<String, dynamic>>[];
    final confirmationOrders = <Map<String, dynamic>>[];
    for (final row in workbook['명세서 번호 관리'] ?? <List<String>>[]) {
      if (!RegExp(r'^(ID\|\d+\|[01]|UNKNOWN|LEGACY\|.+)$').hasMatch(cell(row, 0)) || cell(row, 10).isEmpty) continue;
      final baseline = jsonDecode(cell(row, 10)) as Map<String, dynamic>;
      final manual = cell(row, 4);
      final locked = cell(row, 5) == '잠금';
      final fixed = cell(row, 6);
      final confirmationOrder = cell(row, 13);
      if (confirmationOrder.isNotEmpty && int.tryParse(confirmationOrder) != (baseline['recovered_order'] ?? 0)) {
        final order = int.tryParse(confirmationOrder);
        if (order == null || order < 1 || order > 999999999) throw const FormatException('확인 순서는 양의 정수로 입력하세요.');
        confirmationOrders.add({'key': cell(row, 0), 'order': order, 'baseline_order': baseline['recovered_order']});
      }
      if (manual != '${baseline['manual'] ?? ''}' || locked != (baseline['locked'] == true) || fixed != '${baseline['fixed'] ?? ''}') {
        controls.add({'key': cell(row, 0), 'manual': manual, 'locked': locked, 'fixed': fixed, 'baseline': baseline});
      }
    }
    if (controls.isNotEmpty && voyage != '00') await SupabaseService.client.rpc('admin_import_excel_statement_controls', params: {'p_route': routeLabel, 'p_year': year, 'p_voyage': voyage, 'p_controls': controls});
    if (confirmationOrders.isNotEmpty && voyage != '00') await SupabaseService.client.rpc('admin_import_recipient_confirmation_order', params: {'p_route': routeLabel, 'p_year': year, 'p_voyage': voyage, 'p_items': confirmationOrders});
    final sheet = workbook['배송 매칭 확인'] ?? <List<String>>[];
    final profiles = {for (final row in sheet) if (int.tryParse(cell(row, 9)) != null) int.parse(cell(row, 9)): row};
    for (final row in sheet) {
      if (cell(row, 5).isEmpty || cell(row, 0) == '매칭 Key' || !cell(row, 0).contains('|p')) continue;
      final id = int.tryParse(cell(row, 5));
      final profile = profiles[id];
      if (id == null || profile == null || !cell(row, 8).contains('|$id|')) throw const FormatException('배송 매칭 확인: 후보 목록의 배송 번호를 선택하세요.');
      await SupabaseService.client.rpc('admin_review_excel_delivery_match_scoped', params: {'p_route_key': routeKey, 'p_year': year, 'p_voyage': voyage, 'p_name': cell(row, 6), 'p_phone': cell(row, 7), 'p_profile_id': id, 'p_fingerprint': cell(profile, 17), 'p_approved': true});
    }
  }

  Future<void> _saveWorkbookTemplate({
    required Uint8List bytes,
    required String fileName,
    required String routeKey,
    required String routeLabel,
    required int year,
    required String voyage,
  }) async {
    final path = excelSourceObjectPath(routeKey, year, voyage, fileName);
    final storage = SupabaseService.client.storage.from('shipment-excel-templates');
    final isMacroEnabled = fileName.toLowerCase().endsWith('.xlsm');

    await retryExcelSourceUpload(() => storage.uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(
        upsert: true,
        contentType: isMacroEnabled
            ? 'application/vnd.ms-excel.sheet.macroEnabled.12'
            : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
    ));

    if (voyage == '00') {
      await SupabaseService.client.from('shipment_excel_base_templates').upsert({
        'route_key': routeKey, 'route_label': routeLabel, 'file_name': fileName,
        'storage_path': path, 'active': true, 'prefer_for_export': true,
        'source_sha256': null, 'policy_summary': <String, dynamic>{},
        'updated_by': SupabaseService.client.auth.currentUser?.id,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'route_key');
      await _syncQuoteWorkbook(routeKey);
      return;
    }

    await SupabaseService.client.from('shipment_excel_templates').upsert({
      'route_key': routeKey,
      'route_label': routeLabel,
      'shipment_year': year,
      'voyage': voyage,
      'file_name': fileName,
      'storage_path': path,
      'uploaded_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'route_key,shipment_year,voyage');
  }

  Future<void> _saveWorkbookPolicy(String routeKey, int year, String voyage, String fileName, Map<String, dynamic> rules) async {
    if (!SupabaseConfig.isConfigured) return;
    await SupabaseService.client.rpc('import_excel_workbook_policy', params: {
      'p_route_key': routeKey, 'p_year': year, 'p_voyage': voyage,
      'p_file_name': fileName, 'p_rules': rules,
    });
  }

  Future<void> _syncQuoteWorkbook(String routeKey) async {
    final response = await SupabaseService.client.functions.invoke(
      'sync-excel-quote-context', body: {'route_key': routeKey});
    if (response.status >= 400) throw StateError('가견적 안내 동기화 실패: ${response.data}');
  }

  static bool _unknownPrefixZone(dynamic name) => RegExp(r'^수취인불명([/／]|$)').hasMatch('$name'.replaceAll(RegExp(r'[\s　]'), ''));

  void _applyCalculatedZones(
    List<Map<String, dynamic>> rows, {
    required String routeKey,
  }) {
    final receiptCounts = <String, int>{};
    for (final row in rows) {
      final receipt = '${row['receipt_number'] ?? ''}'.trim();
      if (receipt.isEmpty) continue;
      final quantity = int.tryParse('${row['quantity'] ?? ''}') ?? 1;
      receiptCounts[receipt] = (receiptCounts[receipt] ?? 0) + (quantity < 1 ? 1 : quantity);
    }

    for (final row in rows) {
      if (_unknownPrefixZone(row['consignee_name'])) {
        row['unloading_zone'] = 'F';
        continue;
      }
      final current = '${row['unloading_zone'] ?? ''}'.trim();
      final usableCurrent = current.isNotEmpty && !current.startsWith('=');
      if (usableCurrent) continue;

      if (routeKey == 'kr_la_air') {
        row['unloading_zone'] = '102';
        continue;
      }

      final receipt = '${row['receipt_number'] ?? ''}'.trim();
      if (receipt.isEmpty) {
        row['unloading_zone'] = '';
        continue;
      }
      final count = receiptCounts[receipt] ?? 1;
      row['unloading_zone'] = count >= 20
          ? 'F'
          : count >= 10
              ? 'C'
              : count >= 5
                  ? 'B'
                  : 'A';
    }
  }

  Future<int> _importLocalDeliveryProfiles(
    Uint8List bytes,
    Map<String, List<List<String>>> workbook, {
    required String routeKey,
    required Map<String, dynamic> policyRules,
    Map<int, Map<String, dynamic>>? legacyLocations,
  }) async {
    if (!SupabaseConfig.isConfigured) return 0;

    // Patch166: 새 BASE Excel은 지방배송/시내배송을 위·아래 별도 구간으로
    // 나누고 C열 Pay in advance를 명시합니다. 이제 색상/문구 추정보다
    // "구간 + Pay in advance"를 우선 source of truth로 사용합니다.
    final splitStyles = <String, Map<int, _DeliveryRowStyle>>{};
    final splitRules = AutomationWorkbookRules.deliveries(workbook, routeKey,
      forBase: legacyLocations != null,
      colorPriority: (name, row) => (splitStyles[name] ??= _readLocalDeliveryStyles(bytes, name))[row]?.priorityFor(5, 6) ?? 1);
    if (splitRules != null) {
      policyRules['delivery_sections'] = [
        for (final name in workbook.keys)
          if (AutomationWorkbookRules.key(name) == '지방배송') 'province'
          else if (AutomationWorkbookRules.key(name) == '시내배송') 'city',
      ];
      policyRules['deliveries'] = splitRules;
      return splitRules.length;
    }

    String? sheetName;
    List<List<String>>? sheet;
    for (final entry in workbook.entries) {
      final normalized = entry.key
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[\s,·ㆍ._-]+'), '');
      if (normalized == '시내지방배송' ||
          normalized == 'localdelivery' ||
          normalized == 'cityprovincedelivery') {
        sheetName = entry.key;
        sheet = entry.value;
        break;
      }
    }
    if (sheetName == null || sheet == null || sheet.isEmpty) return 0;

    final styles = _readLocalDeliveryStyles(bytes, sheetName);

    String keyOf(String value) => value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s·ㆍ._/()\-]+'), '');

    bool hasPrepaidMarker(String value) {
      final key = keyOf(value);
      return key.contains('선결제') ||
          key.contains('선결재') ||
          key.contains('payinadvance') ||
          key.contains('prepaid');
    }

    Map<String, int> columnsFor(List<String> row) {
      final found = <String, int>{};
      for (var c = 0; c < row.length; c++) {
        final key = keyOf(row[c]);
        if (key.isEmpty) continue;
        if (!found.containsKey('source_no') &&
            (key == 'no' || key == '번호' || key == '순번' || key == '순서')) {
          found['source_no'] = c;
        } else if (!found.containsKey('pay_in_advance') &&
            (key == 'payinadvance' || key == '선결제' || key == '선결재')) {
          found['pay_in_advance'] = c;
        } else if (!found.containsKey('phone') &&
            (key.contains('전화') || key.contains('연락처') || key == 'tel' ||
                key == 'phone' || key == 'phonenumber' || key == 'mobile')) {
          found['phone'] = c;
        } else if (!found.containsKey('local_company') &&
            (key.contains('배송업체') || key.contains('배송회사') ||
                key.contains('운송회사') || key == 'localcompany' ||
                key == 'deliverycompany' || key == 'transportcompany')) {
          found['local_company'] = c;
        } else if (!found.containsKey('destination') &&
            (key.contains('목적지') || key.contains('배송지') || key.contains('주소') ||
                key == 'destinationaddress' || key == 'destination' || key == 'address')) {
          found['destination'] = c;
        } else if (!found.containsKey('paid_by') &&
            (key == 'paidby' || key == 'payment' || key.contains('결제') ||
                key.contains('지불'))) {
          found['paid_by'] = c;
        } else if (!found.containsKey('notes') &&
            (key == '비고' || key == 'remark' || key == 'remarks' ||
                key == 'note' || key == 'notes')) {
          found['notes'] = c;
        } else if (!found.containsKey('alternate_name') &&
            (key == 'receiver' || key.contains('수령인') || key.contains('수신인') ||
                key.contains('영문') || key.contains('englishname') ||
                key.contains('alternatename'))) {
          found['alternate_name'] = c;
        } else if (!found.containsKey('customer_name') &&
            (key == 'name' || key == '이름' || key == '성명' || key == '고객명' ||
                key == 'customername')) {
          found['customer_name'] = c;
        } else if (!found.containsKey('customer_company') &&
            (key == '회사명' || key == '상호' || key == '업체명' ||
                key == 'companyname' || key == 'customercompany')) {
          found['customer_company'] = c;
        }
      }
      return found;
    }

    String compactRow(List<String> row) => keyOf(row.join(' '));
    String? sectionType(List<String> row) {
      final key = compactRow(row);
      if (key.contains('지방배송고객list') || key.contains('지방배송고객목록') ||
          key.contains('provincedeliverycustomerlist')) {
        return 'province';
      }
      if (key.contains('시내배송고객list') || key.contains('시내배송고객목록') ||
          key.contains('citydeliverycustomerlist')) {
        return 'city';
      }
      return null;
    }

    final sections = <({int headerRow, int endRow, String? type, Map<String, int> columns})>[];
    String? pendingType;
    for (var r = 0; r < sheet.length; r++) {
      final marker = sectionType(sheet[r]);
      if (marker != null) {
        pendingType = marker;
        continue;
      }
      final columns = columnsFor(sheet[r]);
      final looksLikeHeader = columns.containsKey('source_no') &&
          columns.containsKey('customer_name') &&
          columns.containsKey('phone');
      if (!looksLikeHeader) continue;
      final startRow = r;
      var endRow = sheet.length;
      for (var rr = r + 1; rr < sheet.length; rr++) {
        if (sectionType(sheet[rr]) != null) {
          endRow = rr;
          break;
        }
      }
      sections.add((
        headerRow: startRow,
        endRow: endRow,
        type: pendingType,
        columns: columns,
      ));
      pendingType = null;
    }

    // 구형 BASE Excel 호환: 별도 지방/시내 구간명이 없던 파일도 기존처럼 읽습니다.
    if (sections.isEmpty) {
      final header = _findLocalDeliveryHeader(sheet);
      sections.add((
        headerRow: header.row,
        endRow: sheet.length,
        type: null,
        columns: header.columns,
      ));
    }

    String valueAt(List<String> row, int? index) {
      if (index == null || index < 0 || index >= row.length) return '';
      return row[index].trim();
    }

    final bySourceNo = <String, Map<String, dynamic>>{};

    for (final section in sections) {
      int? col(String key) => section.columns[key];

      int? parseSourceNo(List<String> row) {
        final raw = valueAt(row, col('source_no'));
        if (raw.isEmpty) return null;
        return int.tryParse(raw.replaceAll(RegExp(r'[^0-9]'), ''));
      }

      final blocks = <({int sourceNo, List<int> rowIndexes})>[];
      int? activeSourceNo;
      List<int> activeRows = <int>[];

      void flushBlock() {
        if (activeSourceNo == null || activeRows.isEmpty) return;
        blocks.add((
          sourceNo: activeSourceNo!,
          rowIndexes: List<int>.from(activeRows),
        ));
        activeRows = <int>[];
      }

      for (var rr = section.headerRow + 1; rr < section.endRow; rr++) {
        final row = sheet![rr];
        if (sectionType(row) != null) break;

        final parsedSource = parseSourceNo(row);
        if (parsedSource != null) {
          if (activeSourceNo != null && parsedSource != activeSourceNo) {
            flushBlock();
          }
          activeSourceNo = parsedSource;
        }

        if (activeSourceNo == null) continue;
        if (row.every((cell) => cell.trim().isEmpty)) continue;
        activeRows.add(rr);
      }
      flushBlock();

      for (final block in blocks) {
        final sourceNo = block.sourceNo;
        final profileSourceNo =
            section.type == 'city' ? 10000 + sourceNo : sourceNo;
        final profileKey = '$profileSourceNo';

        String firstNonEmpty(String key) {
          for (final rr in block.rowIndexes) {
            final value = valueAt(sheet![rr], col(key));
            if (value.isNotEmpty) return value;
          }
          return '';
        }

        final customerName = firstNonEmpty('customer_name');
        final alternateName = firstNonEmpty('alternate_name');
        final companyName = firstNonEmpty('customer_company');
        final phoneDisplay = firstNonEmpty('phone');
        final normalizedPhone = _digits(phoneDisplay);

        if (customerName.isEmpty &&
            alternateName.isEmpty &&
            companyName.isEmpty) {
          continue;
        }

        final blockPayAdvance = firstNonEmpty('pay_in_advance');
        final isCityBySection = section.type == 'city';
        // Keep the numbered BASE row when the entire address block was cleared.
        final keepEmptyBaseRow =
            legacyLocations != null &&
            customerName.isNotEmpty &&
            firstNonEmpty('local_company').isEmpty &&
            firstNonEmpty('destination').isEmpty;

        final candidates =
            <({
              int rowIndex,
              String localCompany,
              String destination,
              String rawPaidBy,
              String notes,
              bool isCity,
              int priority,
            })>[];

        for (final rr in block.rowIndexes) {
          final row = sheet![rr];
          final localCompany = valueAt(row, col('local_company'));
          final destination = valueAt(row, col('destination'));
          final rawPaidBy = valueAt(row, col('paid_by'));
          final notes = valueAt(row, col('notes'));

          if (localCompany.isEmpty &&
              destination.isEmpty &&
              !(keepEmptyBaseRow && rr == block.rowIndexes.first)) {
            continue;
          }

          final rowStyle = styles[rr] ?? const _DeliveryRowStyle();
          final rowText = row.join(' ').toLowerCase();
          final isCity = isCityBySection ||
              (section.type == null &&
                  (rowStyle.isCity ||
                      rowText.contains('시내배송') ||
                      rowText.contains('시내 배송') ||
                      rowText.contains('city')));

          final priority = rowStyle.priorityFor(
            col('local_company') ?? (row.length > 5 ? 5 : null),
            col('destination') ?? (row.length > 6 ? 6 : null),
          );

          candidates.add((
            rowIndex: rr,
            localCompany: localCompany,
            destination: destination,
            rawPaidBy: rawPaidBy,
            notes: notes,
            isCity: isCity,
            priority: priority,
          ));
        }

        if (candidates.isEmpty) continue;

        final provinceCandidates =
            candidates.where((c) => !c.isCity).toList(growable: false);
        final cityCandidates =
            candidates.where((c) => c.isCity).toList(growable: false);

        late final ({
          int rowIndex,
          String localCompany,
          String destination,
          String rawPaidBy,
          String notes,
          bool isCity,
          int priority,
        }) chosen;

        if (isCityBySection) {
          chosen = cityCandidates.isNotEmpty
              ? cityCandidates.first
              : candidates.first;
        } else {
          final pool =
              provinceCandidates.isNotEmpty ? provinceCandidates : candidates;

          final withDestination =
              pool.where((c) => c.destination.trim().isNotEmpty).toList();

          if (withDestination.isNotEmpty) {
            withDestination.sort((a, b) {
              final priorityCompare = b.priority.compareTo(a.priority);
              if (priorityCompare != 0) return priorityCompare;
              return a.rowIndex.compareTo(b.rowIndex);
            });
            chosen = withDestination.first;
          } else {
            chosen = pool.first;
          }
        }

        final chosenRow = sheet![chosen.rowIndex];
        final chosenPayAdvance = valueAt(chosenRow, col('pay_in_advance'));
        final fallbackText = [
          blockPayAdvance,
          chosenPayAdvance,
          chosen.destination,
          chosen.rawPaidBy,
          chosen.notes,
        ].join(' ');

        final prepaid = hasPrepaidMarker(blockPayAdvance) ||
            hasPrepaidMarker(fallbackText);
        final paidBy = prepaid ? '선결제' : chosen.rawPaidBy;
        final preferred = chosen.priority == 3;

        legacyLocations?[profileSourceNo] = {
          'source_sheet': sheetName,
          'source_row': block.rowIndexes.first + 1,
          'selected_row': chosen.rowIndex + 1,
          'original_source_no': sourceNo,
        };
        bySourceNo[profileKey] = <String, dynamic>{
          'route_key': routeKey,
          'source_no': profileSourceNo,
          'customer_name': customerName,
          'alternate_name': alternateName,
          'company_name': companyName,
          'phone': normalizedPhone,
          'phone_display': phoneDisplay,
          'delivery_type': chosen.isCity ? 'city' : 'province',
          'local_company': chosen.localCompany,
          'destination_address': chosen.destination,
          'paid_by': paidBy,
          'notes': chosen.notes,
          'preferred': preferred,
          'active': (normalizedPhone.isNotEmpty ||
                  customerName.isNotEmpty ||
                  alternateName.isNotEmpty ||
                  companyName.isNotEmpty) &&
              (chosen.localCompany.isNotEmpty ||
                  chosen.destination.isNotEmpty),
        };
      }
    }

    if (bySourceNo.isEmpty) return 0;

    final sectionTypes = sections.map((s) => s.type).whereType<String>().toSet();
    policyRules['delivery_sections'] = sections.any((s) => s.type == null) ? ['province', 'city'] : sectionTypes.toList();
    policyRules['deliveries'] = bySourceNo.values.toList(growable: false);

    // Patch167: do not run a global shipment refresh here.
    // importBytes() runs one batch-scoped finalizer after shipment upsert.
    return bySourceNo.length;
  }

  ({int row, Map<String, int> columns}) _findLocalDeliveryHeader(
    List<List<String>> sheet,
  ) {
    var bestRow = -1;
    var bestScore = -1;
    Map<String, int> best = const <String, int>{};

    String keyOf(String value) => value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s·ㆍ._/()-]+'), '');

    for (var r = 0; r < sheet.length && r < 20; r++) {
      final found = <String, int>{};
      final row = sheet[r];
      for (var c = 0; c < row.length; c++) {
        final key = keyOf(row[c]);
        if (key.isEmpty) continue;

        if (!found.containsKey('source_no') &&
            (key == 'no' ||
                key == '번호' ||
                key == '순번' ||
                key == '순서')) {
          found['source_no'] = c;
          continue;
        }
        if (!found.containsKey('phone') &&
            (key.contains('전화') ||
                key.contains('연락처') ||
                key == 'phone' ||
                key == 'phonenumber' ||
                key == 'tel' ||
                key == 'mobile')) {
          found['phone'] = c;
          continue;
        }
        if (!found.containsKey('local_company') &&
            (key.contains('배송업체') ||
                key.contains('배송회사') ||
                key.contains('운송회사') ||
                key.contains('택배') ||
                key == 'localcompany' ||
                key == 'deliverycompany' ||
                key == 'transportcompany')) {
          found['local_company'] = c;
          continue;
        }
        if (!found.containsKey('destination') &&
            (key.contains('목적지') ||
                key.contains('배송지') ||
                key.contains('주소') ||
                key.contains('지점') ||
                key == 'destination' ||
                key == 'address')) {
          found['destination'] = c;
          continue;
        }
        if (!found.containsKey('paid_by') &&
            (key.contains('선불') ||
                key.contains('착불') ||
                key.contains('결제') ||
                key.contains('지불') ||
                key == 'paidby' ||
                key == 'payment')) {
          found['paid_by'] = c;
          continue;
        }
        if (!found.containsKey('notes') &&
            (key == '비고' ||
                key == 'remark' ||
                key == 'remarks' ||
                key == 'note' ||
                key == 'notes')) {
          found['notes'] = c;
          continue;
        }
        if (!found.containsKey('alternate_name') &&
            (key.contains('영문') ||
                key.contains('englishname') ||
                key.contains('alternatename') ||
                key.contains('라오스명') ||
                key.contains('laoname'))) {
          found['alternate_name'] = c;
          continue;
        }
        if (!found.containsKey('customer_company') &&
            !key.contains('배송') &&
            !key.contains('운송') &&
            !key.contains('택배') &&
            (key == '회사명' ||
                key == '상호' ||
                key == '업체명' ||
                key == 'companyname' ||
                key == 'customercompany')) {
          found['customer_company'] = c;
          continue;
        }
        if (!found.containsKey('customer_name') &&
            !key.contains('영문') &&
            !key.contains('english') &&
            !key.contains('라오') &&
            (key == '이름' ||
                key == '성명' ||
                key == '고객명' ||
                key == '수령인' ||
                key == '수신인' ||
                key == 'name' ||
                key == 'customername')) {
          found['customer_name'] = c;
        }
      }

      final score = found.length;
      if (score > bestScore) {
        bestRow = r;
        bestScore = score;
        best = found;
      }
    }

    if (bestRow >= 0 && bestScore >= 3) {
      return (row: bestRow, columns: best);
    }

    // Known BASE sheet fallback.
    return (
      row: 0,
      columns: <String, int>{
        'source_no': 0,
        'customer_name': 1,
        'alternate_name': 2,
        'phone': 3,
        'local_company': 4,
        'destination': 5,
        'paid_by': 6,
        'notes': 7,
      },
    );
  }

  Map<int, _DeliveryRowStyle> _readLocalDeliveryStyles(
    Uint8List bytes,
    String sheetName,
  ) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: false);
      final files = <String, List<int>>{};
      for (final file in archive.files) {
        if (file.isFile) {
          files[file.name] = List<int>.from(file.content as List<int>);
        }
      }

      final workbookBytes = files['xl/workbook.xml'];
      final relsBytes = files['xl/_rels/workbook.xml.rels'];
      final stylesBytes = files['xl/styles.xml'];
      if (workbookBytes == null ||
          relsBytes == null ||
          stylesBytes == null) {
        return const <int, _DeliveryRowStyle>{};
      }

      final workbookXml = utf8.decode(workbookBytes, allowMalformed: true);
      final relsXml = utf8.decode(relsBytes, allowMalformed: true);
      final stylesXml = utf8.decode(stylesBytes, allowMalformed: true);

      final relationships = <String, String>{};
      final relPattern = RegExp(
        r'<Relationship\b[^>]*\bId="([^"]+)"[^>]*\bTarget="([^"]+)"[^>]*/?>',
        caseSensitive: false,
      );
      for (final match in relPattern.allMatches(relsXml)) {
        relationships[match.group(1)!] = match.group(2)!;
      }

      String? relId;
      final sheetPattern = RegExp(
        r'<sheet\b[^>]*\bname="([^"]+)"[^>]*\br:id="([^"]+)"[^>]*/?>',
        caseSensitive: false,
      );
      for (final match in sheetPattern.allMatches(workbookXml)) {
        if (_xmlDecode(match.group(1) ?? '') == sheetName) {
          relId = match.group(2);
          break;
        }
      }
      if (relId == null) return const <int, _DeliveryRowStyle>{};

      var target = relationships[relId] ?? '';
      target = target.replaceAll(r'\', '/');
      while (target.startsWith('../')) {
        target = target.substring(3);
      }
      if (target.startsWith('/')) target = target.substring(1);
      final sheetPath = target.startsWith('xl/') ? target : 'xl/$target';
      final sheetBytes = files[sheetPath];
      if (sheetBytes == null) return const <int, _DeliveryRowStyle>{};

      final fillColors = <String?>[];
      final fillsBody = RegExp(
        r'<fills\b[^>]*>([\s\S]*?)</fills>',
        caseSensitive: false,
      ).firstMatch(stylesXml)?.group(1);
      if (fillsBody != null) {
        final fillPattern = RegExp(
          r'<fill\b[^>]*>([\s\S]*?)</fill>',
          caseSensitive: false,
        );
        for (final fill in fillPattern.allMatches(fillsBody)) {
          final body = fill.group(1) ?? '';
          final rgb = RegExp(
                r'<fgColor\b[^>]*\brgb="([0-9A-Fa-f]{6,8})"',
                caseSensitive: false,
              ).firstMatch(body)?.group(1) ??
              RegExp(
                r'<bgColor\b[^>]*\brgb="([0-9A-Fa-f]{6,8})"',
                caseSensitive: false,
              ).firstMatch(body)?.group(1);
          fillColors.add(rgb?.toUpperCase());
        }
      }

      final styleFillIds = <int>[];
      final cellXfsBody = RegExp(
        r'<cellXfs\b[^>]*>([\s\S]*?)</cellXfs>',
        caseSensitive: false,
      ).firstMatch(stylesXml)?.group(1);
      if (cellXfsBody != null) {
        final xfPattern = RegExp(
          r'<xf\b([^>]*)/?>',
          caseSensitive: false,
        );
        for (final xf in xfPattern.allMatches(cellXfsBody)) {
          final attrs = xf.group(1) ?? '';
          final fillId = int.tryParse(
                RegExp(
                      r'\bfillId="(\d+)"',
                      caseSensitive: false,
                    ).firstMatch(attrs)?.group(1) ??
                    '',
              ) ??
              0;
          styleFillIds.add(fillId);
        }
      }

      final sheetXml = utf8.decode(sheetBytes, allowMalformed: true);
      final result = <int, _DeliveryRowStyle>{};
      final rowPattern = RegExp(
        r'<row\b[^>]*?(?:/>|>([\s\S]*?)</row>)',
        caseSensitive: false,
      );
      final cellPattern = RegExp(
        r'<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)',
        caseSensitive: false,
      );

      var rowOrdinal = 0;
      for (final rowMatch in rowPattern.allMatches(sheetXml)) {
        rowOrdinal = (int.tryParse(RegExp(r'^<row\b[^>]*\br="(\d+)"')
            .firstMatch(rowMatch.group(0) ?? '')?.group(1) ?? '') ?? rowOrdinal + 1) - 1;
        final green = <int>{};
        final yellow = <int>{};
        final orange = <int>{};
        final rowXml = rowMatch.group(1) ?? '';

        for (final cellMatch in cellPattern.allMatches(rowXml)) {
          final attrs = cellMatch.group(1) ?? '';
          final styleIndex = int.tryParse(
            RegExp(
                  r'\bs="(\d+)"',
                  caseSensitive: false,
                ).firstMatch(attrs)?.group(1) ??
                '',
          );
          if (styleIndex == null ||
              styleIndex < 0 ||
              styleIndex >= styleFillIds.length) {
            continue;
          }

          final fillId = styleFillIds[styleIndex];
          if (fillId < 0 || fillId >= fillColors.length) continue;
          final rgb = fillColors[fillId];
          if (rgb == null || rgb.isEmpty) continue;

          final ref = RegExp(
            r'\br="([A-Z]+)\d+"',
            caseSensitive: false,
          ).firstMatch(attrs)?.group(1)?.toUpperCase();
          if (ref == null) continue;
          final column = _columnIndex(ref);
          final rgb6 = rgb.length >= 6
              ? rgb.substring(rgb.length - 6).toUpperCase()
              : rgb.toUpperCase();

          if (rgb6 == '92D050') green.add(column);

          // BASE 파일에서 사용된 원색/연한색 모두 허용.
          // 정확히 알려진 색 + RGB 범위 판정으로 약간 다른 색조도 인식합니다.
          final rgbValue = int.tryParse(rgb6, radix: 16);
          final r = rgbValue == null ? 0 : (rgbValue >> 16) & 0xFF;
          final g = rgbValue == null ? 0 : (rgbValue >> 8) & 0xFF;
          final b = rgbValue == null ? 0 : rgbValue & 0xFF;

          final looksYellow =
              const {'FFFF00', 'FFD966', 'FFF2CC', 'FFE699'}
                  .contains(rgb6) ||
              (r >= 225 && g >= 190 && b <= 170);

          final looksOrange =
              const {
                'FFC000',
                'F4B183',
                'F8CBAD',
                'FCE4D6',
                'ED7D31',
                'F4B084',
              }.contains(rgb6) ||
              (r >= 220 && g >= 105 && g < 205 && b <= 175);

          if (looksYellow) {
            yellow.add(column);
          } else if (looksOrange) {
            orange.add(column);
          }
        }

        if (green.isNotEmpty || yellow.isNotEmpty || orange.isNotEmpty) {
          result[rowOrdinal] = _DeliveryRowStyle(
            greenColumns: Set<int>.unmodifiable(green),
            yellowColumns: Set<int>.unmodifiable(yellow),
            orangeColumns: Set<int>.unmodifiable(orange),
          );
        }
        rowOrdinal++;
      }

      return result;
    } catch (_) {
      // Style parsing failure must never block cargo import.
      return const <int, _DeliveryRowStyle>{};
    }
  }

  Future<({int applied, int waitingForPhone})> _importCustomerDiscountRules(
    Map<String, List<List<String>>> workbook, {
    required String routeKey,
    required Map<String, dynamic> policyRules,
    bool includeLocations = false,
  }) async {
    if (!SupabaseConfig.isConfigured) {
      return (applied: 0, waitingForPhone: 0);
    }
    final fixedZones = AutomationWorkbookRules.zones(workbook, includeLocations: includeLocations);
    if (fixedZones != null) {
      policyRules['zones'] = fixedZones;
    }
    final sheet = workbook['Row data'];
    if (sheet == null || sheet.isEmpty) {
      return (applied: 0, waitingForPhone: 0);
    }

    policyRules['discounts'] = <Map<String, dynamic>>[];
    final rules = <Map<String, dynamic>>[];
    var applied = 0;
    var waitingForPhone = 0;

    for (var r = 0; r < sheet.length; r++) {
      final row = sheet[r];
      for (var c = 0; c < row.length; c++) {
        final value = row[c].trim();
        if (!_isCustomerNameHeader(value)) continue;

        // 각 할인 목록은 "이름 ... 할인율" 구조입니다.
        // 전화번호/연락처 열은 차후 추가되더라도 같은 목록 안에서 자동 인식합니다.
        var discountOffset = -1;
        var phoneOffset = -1;
        var companyOffset = -1;
        for (var offset = 1; offset <= 6 && c + offset < row.length; offset++) {
          final header = row[c + offset].trim();
          if (discountOffset < 0 && _isDiscountHeader(header)) {
            discountOffset = offset;
          }
          if (companyOffset < 0 && const ['회사','회사명','소속','상호','업체명','company','companyname','customercompany'].contains(header.toLowerCase().replaceAll(RegExp(r'[\s._-]'), ''))) {
            companyOffset = offset;
          }
          if (phoneOffset < 0 && _isPhoneHeader(header)) {
            phoneOffset = offset;
          }
        }
        if (discountOffset < 0) continue;

        for (var rr = r + 1; rr < sheet.length; rr++) {
          final dataRow = sheet[rr];
          if (c >= dataRow.length) break;

          final name = dataRow[c].trim();
          if (name.isEmpty) break;

          final discountCell = c + discountOffset < dataRow.length
              ? dataRow[c + discountOffset].trim()
              : '';
          final discount = _toPercent(discountCell);
          if (discount == null) continue;

          final groupName = _discountGroupNameForSheet(
            sheet,
            headerRow: r,
            customerColumn: c,
          );

          final phone = phoneOffset >= 0 && c + phoneOffset < dataRow.length
              ? dataRow[c + phoneOffset].trim()
              : '';
          final normalizedPhone = _digits(phone);
          final ready = normalizedPhone.isNotEmpty;

          rules.add({
            'customer_name': name,
            'phone': normalizedPhone,
            'phone_display': phone,
            'company_name': companyOffset >= 0 && c + companyOffset < dataRow.length ? dataRow[c + companyOffset].trim() : '',
            'route_key': routeKey,
            'discount_percent': discount,
            'excel_source_row': rr + 1,
            if (includeLocations) 'source_sheet': 'Row data',
            if (groupName.isNotEmpty) 'group_name': groupName,
            if (groupName.isNotEmpty) 'source_detail': 'BASE Excel · $groupName',
            // 동명이인/오적용 방지: 전화번호가 없는 규칙은 저장하되 적용하지 않습니다.
            'active': ready,
          });

          if (ready) {
            applied++;
          } else {
            waitingForPhone++;
          }
        }
      }
    }

    if (rules.isEmpty) {
      return (applied: 0, waitingForPhone: 0);
    }

    final uniqueRules = CustomerDiscounts.mergeImportRules(rules);

    // Shared transactional importer preserves any discount category absent
    // from this workbook and validates the saved ordinary/special split.
    policyRules['discounts'] = uniqueRules;

    return (applied: applied, waitingForPhone: waitingForPhone);
  }

  String _discountGroupNameForSheet(
    List<List<String>> sheet, {
    required int headerRow,
    required int customerColumn,
  }) {
    String clean(String raw) {
      var text = raw.trim();
      text = text
          .replaceAll(RegExp(r'customer\s*list', caseSensitive: false), '')
          .replaceAll(RegExp(r'discount\s*list', caseSensitive: false), '')
          .replaceAll(RegExp(r'customer\s*discount', caseSensitive: false), '')
          .replaceAll('고객 리스트', '')
          .replaceAll('고객리스트', '')
          .replaceAll('할인 고객 리스트', '')
          .replaceAll('할인고객리스트', '')
          .replaceAll('할인 고객', '')
          .replaceAll('할인고객', '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      return text;
    }

    bool isGeneric(String raw) {
      final key = raw
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[\s_./()-]+'), '');
      const generic = <String>{
        '할인',
        '할인율',
        '할인금액',
        '할인액',
        'discount',
        'discountrate',
        'discountamount',
        'name',
        'customer',
        'customername',
        'phone',
        'tel',
        '연락처',
        '전화번호',
        '이름',
        '성명',
        '고객명',
      };
      return generic.contains(key);
    }

    bool looksLikeGroup(String raw) {
      final v = raw.trim().toLowerCase();
      if (v.isEmpty || isGeneric(v)) return false;
      if (_isCustomerNameHeader(v) ||
          _isDiscountHeader(v) ||
          _isPhoneHeader(v)) {
        return false;
      }
      return v.contains('라선협') ||
          v.contains('지상사') ||
          v.contains('협의회') ||
          v.contains('회원사') ||
          v.contains('법인장') ||
          v.contains('지인') ||
          v.contains('아파트') ||
          v.contains('기업') ||
          v.contains('특별') ||
          v.contains('파트너') ||
          v.contains('협력사') ||
          v.contains('할인');
    }

    // Discount tables are side-by-side in Row data.
    // Search only the current table's local band so a neighboring
    // discount title can never be selected.
    final minRow = headerRow - 12 < 0 ? 0 : headerRow - 12;
    final startCol = customerColumn - 1 < 0 ? 0 : customerColumn - 1;

    for (var rr = headerRow; rr >= minRow; rr--) {
      final row = sheet[rr];
      if (row.isEmpty) continue;
      final endCol = customerColumn + 6 < row.length
          ? customerColumn + 6
          : row.length - 1;

      for (var cc = startCol; cc <= endCol; cc++) {
        final raw = row[cc].trim();
        if (!looksLikeGroup(raw)) continue;
        final cleaned = clean(raw);
        if (cleaned.isNotEmpty && !isGeneric(cleaned)) {
          return cleaned;
        }
      }
    }

    return '';
  }

  Future<int> _importStatementShareRules(
    Map<String, List<List<String>>> workbook, {
    required String routeKey,
    required Map<String, dynamic> policyRules,
    bool includeLocations = false,
  }) async {
    if (!SupabaseConfig.isConfigured) return 0;

    final splitRules = AutomationWorkbookRules.shares(workbook, includeLocations: includeLocations);
    if (splitRules != null) {
      policyRules['shares'] = splitRules;
      return splitRules.length;
    }

    List<List<String>>? sheet;
    String? shareSheet;
    for (final entry in workbook.entries) {
      final key = entry.key
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[\\s,·ㆍ._-]+'), '');
      if (key == '시내지방배송' ||
          key == 'localdelivery' ||
          key == 'cityprovincedelivery') {
        sheet = entry.value;
        shareSheet = entry.key;
        break;
      }
    }
    if (sheet == null || sheet.isEmpty) return 0;

    String keyOf(String value) => value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\\s,·ㆍ._/()\\-]+'), '');

    int markerRow = -1;
    for (var r = 0; r < sheet.length; r++) {
      final joined = keyOf(sheet[r].join(' '));
      if (joined.contains('명세서선공유고객') ||
          joined.contains('명세서선공개고객') ||
          joined.contains('statementsharecustomer')) {
        markerRow = r;
        break;
      }
    }
    if (markerRow < 0) return 0;

    int? nameCol;
    int? phoneCol;
    int? contentCol;
    int headerRow = -1;

    for (var r = markerRow + 1; r < sheet.length && r <= markerRow + 8; r++) {
      final row = sheet[r];
      int? n;
      int? p;
      int? c;
      for (var col = 0; col < row.length; col++) {
        final key = keyOf(row[col]);
        if (key.isEmpty) continue;
        if (n == null &&
            (key == 'name' ||
                key == '이름' ||
                key == '성명' ||
                key == '고객명' ||
                key == 'customername')) {
          n = col;
        } else if (p == null &&
            (key == 'tel' ||
                key == 'phone' ||
                key == '전화번호' ||
                key == '연락처' ||
                key == 'mobile')) {
          p = col;
        } else if (c == null &&
            (key == 'content' ||
                key == '내용' ||
                key == 'remark' ||
                key == 'remarks' ||
                key == '비고' ||
                key == '메모')) {
          c = col;
        }
      }
      if (n != null && p != null) {
        headerRow = r;
        nameCol = n;
        phoneCol = p;
        contentCol = c;
        break;
      }
    }

    if (headerRow < 0 || nameCol == null || phoneCol == null) return 0;

    String at(List<String> row, int? col) =>
        col == null || col < 0 || col >= row.length ? '' : row[col].trim();

    final rows = <Map<String, dynamic>>[];
    var blankStreak = 0;
    var sourceNo = 0;

    for (var r = headerRow + 1; r < sheet.length; r++) {
      final row = sheet[r];
      final name = at(row, nameCol);
      final phoneDisplay = at(row, phoneCol);
      final content = at(row, contentCol);

      if (name.isEmpty && phoneDisplay.isEmpty && content.isEmpty) {
        blankStreak++;
        if (blankStreak >= 3) break;
        continue;
      }
      blankStreak = 0;

      final joined = keyOf(row.join(' '));
      if (joined.contains('지방배송고객list') ||
          joined.contains('시내배송고객list')) {
        break;
      }

      final phone = _digits(phoneDisplay);
      if (name.isEmpty || phone.isEmpty) continue;

      sourceNo++;
      rows.add({
        'route_key': routeKey,
        'source_no': sourceNo,
        if (includeLocations) 'source_sheet': shareSheet,
        if (includeLocations) 'source_row': r + 1,
        'customer_name': name,
        'phone': phone,
        'phone_display': phoneDisplay,
        'content': content.isEmpty ? '카톡 명세서 선공유' : content,
        'active': true,
        if (!includeLocations) 'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    }

    policyRules['shares'] = rows;
    return rows.length;
  }

  static String _normaliseExcelDateValue(String value) {
    final text = value.trim();
    if (text.isEmpty) return '';

    // 이미 ISO/일반 날짜 문자열이면 그대로 둡니다.
    if (DateTime.tryParse(text) != null) return text;

    // Excel 1900 date system serial.
    // 25569 == 1970-01-01. 소수부가 있으면 시간까지 보존합니다.
    final serial = double.tryParse(text);
    if (serial != null && serial >= 30000 && serial <= 70000) {
      final milliseconds =
          ((serial - 25569) * Duration.millisecondsPerDay).round();
      final date = DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      );
      return date.toIso8601String();
    }

    // 날짜로 해석할 수 없는 값은 그대로 반환하여 기존 동작을 보존합니다.
    return text;
  }
  static bool _isCustomerNameHeader(String value) {
    final key = value.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
    return key == '이름' ||
        key == '성명' ||
        key == '고객명' ||
        key == '수령인' ||
        key == 'name' ||
        key == 'customername';
  }

  static bool _isDiscountHeader(String value) {
    final key = value.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
    return key == '할인율' ||
        key == '할인' ||
        key == 'discountrate' ||
        key == 'discount';
  }

  static bool _isPhoneHeader(String value) {
    final key = value.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
    return key == '전화번호' ||
        key == '연락처' ||
        key == '휴대폰' ||
        key == '휴대전화' ||
        key == 'phone' ||
        key == 'phonenumber' ||
        key == 'tel' ||
        key == 'mobile';
  }

  static String _digits(String value) =>
      value.replaceAll(RegExp(r'[^0-9]'), '');

  static int _findHeaderRow(List<List<String>> rows) {
    for (var r = 0; r < rows.length && r < 20; r++) {
      final values = rows[r].map(_normalise).toList();
      if (values.contains('box_number') &&
          (values.contains('consignee_name') ||
              values.contains('invoice_number'))) {
        return r;
      }
    }
    return -1;
  }

  static double? _toPercent(String value) {
    final cleaned = value.replaceAll('%', '').trim();
    final parsed = double.tryParse(cleaned);
    if (parsed == null) return null;
    return value.contains('%') || parsed > 1 ? parsed / 100 : parsed;
  }

  static String _normalise(String value) {
    final key = value.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    const aliases = {
      'no.': 'box_number',
      'no': 'box_number',
      'box_no.': 'box_number',
      'box_no': 'box_number',
      '박스번호': 'box_number',
      '화물번호': 'box_number',
      '박스_번호': 'box_number',
      '송장_번호': 'invoice_number',
      '송장번호': 'invoice_number',
      '발신인': 'sender_name',
      '특이사항': 'sender_name',
      '수신인': 'consignee_name',
      '수령인': 'consignee_name',
      '라오스_수령인': 'consignee_name',
      '전화번호': 'consignee_phone',
      '연락처': 'consignee_phone',
      '라오스_수령인_연락처': 'consignee_phone',
      '내용물': 'contents',
      '포장형태': 'package_type',
      '수량': 'quantity',
      '중량(kgs)': 'weight_kg',
      '중량(kg)': 'weight_kg',
      '중량': 'weight_kg',
      'l': 'length_cm',
      'w': 'width_cm',
      'h': 'height_cm',
      '영수_번호': 'receipt_number',
      '영수번호': 'receipt_number',
      '구획': 'unloading_zone',
      '비고': 'notes',
      'remark': 'notes',
      '접수일': 'received_at',
      '확인_표시색': 'receipt_review_override',
      '추천_확인_필요': 'receipt_review_suggested',
    };
    return aliases[key] ?? key;
  }
}


