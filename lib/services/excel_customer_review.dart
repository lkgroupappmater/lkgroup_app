import 'dart:convert';

typedef ExcelContact = ({String name, String phone});
typedef ExcelCustomerLookup = Future<Object?> Function(List<Map<String, String>> contacts);

class ExcelCustomerCandidate {
  const ExcelCustomerCandidate(this.number, this.contact, this.reason, this.guarded);
  final int number;
  final ExcelContact contact;
  final String reason;
  final bool guarded;
}

class ExcelCustomerGroup {
  ExcelCustomerGroup._(this.contact, this.indices, this.boxes, this.candidates, this.guarded);
  final ExcelContact contact;
  final List<int> indices;
  final List<String> boxes;
  final List<ExcelCustomerCandidate> candidates;
  final bool guarded;

  static String? _prefix(String name) => RegExp(
    r'^\s*((?:히\s*)?수취인\s*불명|비엔티엔\s*픽업|시내\s*픽업|운임\s*따로\s*지불)\s*[/／]\s*',
  ).firstMatch(name)?.group(1)?.replaceAll(RegExp(r'\s+'), '');

  bool canEdit(ExcelContact edit) =>
      edit != contact && edit.name.isNotEmpty && edit.name.length <= 160 &&
      edit.phone.length <= 160 && _prefix(edit.name) == _prefix(contact.name) &&
      (edit.phone.isEmpty
          ? contact.phone.isEmpty
          : edit.phone.split(RegExp(r'[/,;|\r\n]')).every((token) =>
              RegExp(r'^\s*\+?[\d ().-]+\s*$').hasMatch(token) &&
              RegExp(r'\d').hasMatch(token)));

  List<Object> get _snapshot => [
    contact.name, contact.phone, indices, boxes, guarded,
    for (final c in candidates)
      [c.number, c.contact.name, c.contact.phone, c.reason, c.guarded],
  ];
}

class ExcelCustomerChoice {
  const ExcelCustomerChoice.keep() : number = null, edit = null;
  const ExcelCustomerChoice.existing(int id) : number = id, edit = null;
  const ExcelCustomerChoice.manual(ExcelContact value) : edit = value, number = null;

  final int? number;
  final ExcelContact? edit;

  ExcelContact _resolve(ExcelCustomerGroup group) {
    if (number != null) {
      return group.candidates.singleWhere((c) => c.number == number).contact;
    }
    if (edit == null) return group.contact;
    if (!group.canEdit(edit!)) throw const FormatException('수정한 고객 정보를 확인해 주세요.');
    return edit!;
  }
}

class ExcelCustomerApproval {
  const ExcelCustomerApproval._(this._snapshot, this._choices);
  final String _snapshot;
  final List<ExcelCustomerChoice> _choices;
}

/// File-local, read-only comparison. No selection is inferred. On confirmation
/// the same file is parsed again and checked against the current registry.
class ExcelCustomerReview {
  ExcelCustomerReview._(this.groups);
  final List<ExcelCustomerGroup> groups;

  String get _snapshot => jsonEncode([for (final group in groups) group._snapshot]);

  ExcelCustomerApproval approve(List<ExcelCustomerChoice> choices) {
    if (choices.length != groups.length) throw StateError('미확인 고객이 있습니다.');
    for (var i = 0; i < groups.length; i++) {
      choices[i]._resolve(groups[i]);
    }
    return ExcelCustomerApproval._(_snapshot, List.unmodifiable(choices));
  }

  static const _invalid = FormatException('고객 추천 결과를 확인할 수 없습니다. 다시 접수해 주세요.');

  static Future<ExcelCustomerReview?> check(
    List<Map<String, dynamic>> rows, {
    required ExcelCustomerLookup lookup,
    ExcelCustomerApproval? approved,
  }) async {
    final byContact = <ExcelContact, List<int>>{};
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final pair = (
        name: '${row['consignee_name'] ?? ''}'.trim(),
        phone: '${row['consignee_phone'] ?? ''}'.trim(),
      );
      (byContact[pair] ??= <int>[]).add(i);
    }
    final entries = byContact.entries.toList(growable: false);
    final groups = <ExcelCustomerGroup>[];
    for (var start = 0; start < entries.length; start += 1000) {
      final chunk = entries.sublist(start, start + 1000 < entries.length ? start + 1000 : entries.length);
      final data = await lookup([
        for (final entry in chunk) {'name': entry.key.name, 'phone': entry.key.phone},
      ]);
      if (data is! Map || data['groups'] is! List) throw _invalid;
      final seen = <int>{};
      for (final raw in data['groups'] as List) {
        if (raw is! Map || raw['indices'] is! List || raw['candidates'] is! List ||
            raw['protected'] is! bool) throw _invalid;
        // Every exact pair was already collapsed to one input before the RPC.
        final ids = raw['indices'] as List;
        if (ids.length != 1) throw _invalid;
        final index = ids.single;
        if (index is! int || index < 0 || index >= chunk.length || !seen.add(index)) {
          throw _invalid;
        }
        final entry = chunk[index];
        if (entry.key.name != raw['name'] || entry.key.phone != raw['phone']) throw _invalid;
        final candidates = <ExcelCustomerCandidate>[];
        final numbers = <int>{};
        for (final c in raw['candidates'] as List) {
          if (c is! Map || c['name'] is! String || (c['name'] as String).trim().isEmpty ||
              c['phone'] is! String || c['reason'] is! String || c['protected'] is! bool) {
            throw _invalid;
          }
          final number = c['customer_no'];
          if (number is! int || number < 1 || !numbers.add(number)) throw _invalid;
          candidates.add(ExcelCustomerCandidate(
            number, (name: c['name'] as String, phone: c['phone'] as String),
            c['reason'] as String, c['protected'] as bool,
          ));
        }
        if (candidates.isEmpty) throw _invalid;
        groups.add(ExcelCustomerGroup._(
          entry.key, List.unmodifiable(entry.value),
          [for (final i in entry.value) '${rows[i]['box_number'] ?? ''}'],
          List.unmodifiable(candidates), raw['protected'] as bool,
        ));
      }
    }
    if (groups.isEmpty) {
      if (approved != null) throw StateError('고객 정보가 변경됐습니다. 파일을 다시 접수해 주세요.');
      return null;
    }
    groups.sort((a, b) => a.indices.first.compareTo(b.indices.first));
    final review = ExcelCustomerReview._(List.unmodifiable(groups));
    if (approved == null || approved._snapshot != review._snapshot) return review;

    // Resolve all choices before touching any source row. Leave the original
    // workbook bytes, zones, receipts, quantities and non-customer fields alone.
    final resolved = [
      for (var i = 0; i < groups.length; i++) approved._choices[i]._resolve(groups[i]),
    ];
    for (var i = 0; i < groups.length; i++) {
      for (final index in groups[i].indices) {
        if (rows[index].containsKey('receipt_review_override') ||
            rows[index].containsKey('receipt_review_suggested')) {
          rows[index]['receipt_review_suggested'] = false;
        }
        if (resolved[i] == groups[i].contact) continue;
        rows[index]['consignee_name'] = resolved[i].name;
        rows[index]['consignee_phone'] = resolved[i].phone;
      }
    }
    return null;
  }
}
