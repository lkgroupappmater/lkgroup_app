import 'dart:convert';

import '../core/route_catalog.dart';

/// Keep the comparison in the owner's in-memory upload job only. Never put
/// server rows in notifications, exceptions or persistent queue metadata.
class ExcelBasePreview {
  ExcelBasePreview._(this.errors, this.warnings, this.changes,
      this.previewToken, this.deletions, this._snapshot);

  final List<String> errors, warnings, changes;
  final String previewToken;
  final int deletions;
  final String _snapshot;

  bool approvedBy(ExcelBasePreview? previous) =>
      errors.isEmpty && previous != null && previous.errors.isEmpty &&
      previous.previewToken == previewToken && previous._snapshot == _snapshot;

  String get summary =>
      '오류 ${errors.length}건 · 확인 ${warnings.length}건 · 변경 ${changes.length}건';

  factory ExcelBasePreview.parse(Object? result) {
    const invalid = FormatException('BASE 검사 결과를 읽을 수 없습니다. 다시 확인해 주세요.');
    if (result is! Map) throw invalid;
    final token = result['preview_token'];
    if (token is! String || token.trim().isEmpty) throw invalid;
    final snapshot = <List<String>>[];
    List<String> lines(String group) {
      final rows = result[group];
      if (rows is! List) throw invalid;
      // Ignore only a change in response order, not a different underlying
      // customer or an edited value that happens to look the same when masked.
      snapshot.add(rows.map((e) => jsonEncode(e)).toList()..sort());
      return [
        for (final row in rows)
          if (row is Map && row['code'] is String && row['section'] is String) _line(row) else throw invalid,
      ];
    }
    final errors = lines('errors');
    final warnings = lines('warnings');
    final changes = lines('changes');
    final deletions = (result['changes'] as List).where((row) =>
        row['code'] == 'removed' || row['code'] == 'cleared').length;
    return ExcelBasePreview._(errors, warnings, changes, token, deletions, jsonEncode(snapshot));
  }

  static const _titles = {
    'db_duplicate': '서버 중복 · 같은 고객으로 연결된 기존 항목을 관리 화면에서 확인해 주세요.',
    'peer_duplicate': '다른 경로 중복 · 해당 경로의 기존 고객 연결을 확인해 주세요.',
    'file_duplicate': '파일 중복 · 두 항목의 고객명과 전화번호를 대조한 뒤 수정해 주세요.',
    'number_conflict': '번호 충돌 · 최신 BASE에서 등록된 고객과 번호를 확인해 주세요.',
    'number_preserved': '등록된 번호 유지',
    'missing_address': '배송지가 비어 있어 기존 주소가 지워집니다. 주소를 확인해 주세요.',
    'invalid_delivery': '배송 구분, 고객명과 번호를 확인해 주세요.',
    'invalid_share': 'Remark의 고객명과 연락처를 확인해 주세요.',
    'invalid_discount': '할인율과 합계가 0~100%인지 확인해 주세요.',
    'invalid_zone': '고객명과 구획을 확인해 주세요.',
    'invalid_appearance': '배송 색상을 6자리 RGB 값으로 확인해 주세요.',
    'added': '추가', 'modified': '수정', 'removed': '삭제', 'cleared': '배송지 삭제',
  };
  static const _labels = {
    'deliveries': '배송', 'discounts': '할인', 'shares': 'Remark',
    'zones': '구획', 'appearance': '색상', 'province': '지방배송', 'city': '시내배송',
    'customer_name': '고객명', 'alternate_name': '수령인', 'phone': '전화번호',
    'phone_display': '전화번호', 'company_name': '회사', 'delivery_type': '배송 구분',
    'local_company': '배송업체', 'destination_address': '배송지', 'paid_by': '결제',
    'notes': '비고', 'content': '내용', 'preferred': '우선 선택', 'active': '사용',
    'discount_percent': '총할인', 'regular_discount_percent': '일반 할인',
    'special_discount_percent': '특별 할인', 'group_name': '할인 그룹', 'zone': '구획',
    'source_no': '번호', 'source_detail': '할인 출처',
    'province_prepaid': '지방 선결제', 'city_prepaid': '시내 선결제',
  };

  static String _value(String key, dynamic value) {
    if (value == null || value == '') return '빈칸';
    if (key == 'phone' || key == 'phone_display') {
      final digits = '$value'.replaceAll(RegExp(r'\D'), '');
      return digits.length <= 4 ? '****' : '****${digits.substring(digits.length - 4)}';
    }
    if (value is num && key.endsWith('_percent')) {
      return '${num.parse((value * 100).toStringAsFixed(4))}%';
    }
    if (value is bool) return value ? '예' : '아니요';
    if (key == 'delivery_type') return _labels[value] ?? '$value';
    return '$value';
  }

  static String _position(Map row, bool stored) {
    final sheet = row['source_sheet'];
    final line = row['source_row'] ?? row['excel_source_row'];
    final number = row['original_source_no'] ?? row['source_no'];
    final phone = row['phone_display'] == '' ? row['phone'] : row['phone_display'] ?? row['phone'];
    final selected = row['selected_row'];
    return [
      stored ? '서버' : '엑셀',
      if (sheet != null && sheet != '') sheet
      else if (row['delivery_type'] != null) _value('delivery_type', row['delivery_type']),
      if (line != null) '$line행',
      if (selected != null && selected != line) '선택 배송지 $selected행',
      if (number != null) 'No. $number',
      if (row['customer_name'] != null) row['customer_name'],
      if (phone != null && phone != '') _value('phone', phone),
      if (row['active'] == false) '미사용',
      if (row['delivery_type'] != null && (row['paid_by'] ?? '') == '')
        RegExp(r'\(선결[제재]\)').hasMatch('${row['customer_name'] ?? ''}') ? '선결제' : '일반',
      if (row['delivery_type'] != null && (row['destination_address'] ?? '') == '')
        '배송지 빈칸',
      for (final key in ['paid_by', 'local_company', 'destination_address', 'content'])
        if (row[key] != null && row[key] != '') row[key],
    ].join(' · ');
  }

  static String _line(Map item) {
    final code = item['code'];
    final input = item['input'];
    final matches = item['matches'];
    final fields = item['fields'];
    return [
      [
        _labels[item['section']] ?? 'BASE',
        if (item['route_key'] is String) RouteCatalog.labelForKey(item['route_key']),
        _titles[code] ?? code,
      ].join(' · '),
      if (input is Map && input.isNotEmpty)
        _position(input, input['from_db'] == true),
      if (matches is List)
        for (final row in matches.whereType<Map>()) _position(row, code != 'file_duplicate'),
      if (fields is Map)
        for (final key in fields.keys.whereType<String>())
          if (fields[key] is Map)
            '${_labels[key] ?? key} · ${_value(key, fields[key]['before'])} → ${_value(key, fields[key]['after'])}',
    ].join('\n');
  }
}
