/// Parses the separate input sheets when present in a route workbook.
/// Formula helper columns are intentionally outside the input ranges.
class AutomationWorkbookRules {
  static String key(String value) => value.trim().toLowerCase().replaceAll(RegExp(r'[\s,·ㆍ._/()\-]+'), '');
  static String digits(String value) => value.replaceAll(RegExp(r'\D'), '');
  static String cell(List<String> row, int column) => column < row.length ? row[column].trim() : '';
  static bool selected(String value) => RegExp(r'^(사용|선택|1|true|yes|y|✓|✔)$', caseSensitive: false).hasMatch(value.trim());

  static List<Map<String, dynamic>>? deliveries(
    Map<String, List<List<String>>> workbook,
    String routeKey, {
    int Function(String sheet, int row)? colorPriority,
    bool forBase = false,
  }) {
    final sheets = workbook.entries.where((e) => ['지방배송', '시내배송'].contains(key(e.key))).toList();
    if (sheets.isEmpty) return null;
    final result = <int, Map<String, dynamic>>{};
    final baseRows = <Map<String, dynamic>>[];
    for (final sheet in sheets) {
      final city = key(sheet.key) == '시내배송';
      final header = sheet.value.indexWhere((r) => forBase
          ? ['no', '번호', '순번', '순서'].contains(key(cell(r, 0))) &&
              ['name', '이름', '성명', '고객명', 'customername'].contains(key(cell(r, 1))) &&
              ['전화번호', '연락처', '휴대폰', '휴대전화', 'phone', 'phonenumber', 'tel', 'mobile'].contains(key(cell(r, 4))) &&
              RegExp(r'배송업체|배송회사|운송회사|localcompany|deliverycompany|transportcompany').hasMatch(key(cell(r, 5))) &&
              RegExp(r'목적지|배송지|주소|destination|address').hasMatch(key(cell(r, 6)))
          : ['no', '번호'].contains(key(cell(r, 0))) && ['name', '이름', '고객명'].contains(key(cell(r, 1))));
      if (forBase && header < 0) {
        throw StateError('${sheet.key} · A열 번호, B열 고객명, E열 연락처, F열 배송업체, G열 주소의 제목과 위치를 확인해 주세요.');
      }
      if (header < 0) throw StateError('${sheet.key}: No./Name 제목 행을 확인하세요.');
      int? number;
      final block = <int>[];
      void flush() {
        if (number == null || block.isEmpty) return;
        String first(int c) => block.map((r) => cell(sheet.value[r], c)).firstWhere((v) => v.isNotEmpty, orElse: () => '');
        final name = first(1), alternate = first(3);
        if (name.isEmpty && alternate.isEmpty) { block.clear(); return; }
        final candidates = block.where((r) => cell(sheet.value[r], 5).isNotEmpty ||
            cell(sheet.value[r], 6).isNotEmpty || (forBase && selected(cell(sheet.value[r], 7)))).toList();
        // A named BASE entry with a blank address can explicitly clear a
        // stored destination. Keep its location even if F and G are both blank.
        if (forBase && candidates.isEmpty) candidates.add(block.first);
        if (candidates.isEmpty) { block.clear(); return; }
        final marked = candidates.where((r) => selected(cell(sheet.value[r], 7))).toList();
        if (marked.length > 1) {
          final cells = marked.map((r) => 'H${r + 1}').join(', ');
          throw StateError('${sheet.key} $number번 · $name · $cells\n'
              '여러 배송지를 사용으로 선택했습니다. 사용할 한 곳만 표시해 주세요.');
        }
        final destinations = candidates.where((r) => cell(sheet.value[r], 6).isNotEmpty).toList();
        destinations.sort((a, b) {
          final priority = (colorPriority?.call(sheet.key, b) ?? 1).compareTo(colorPriority?.call(sheet.key, a) ?? 1);
          return priority != 0 ? priority : a.compareTo(b);
        });
        final chosen = marked.isNotEmpty ? marked.first : city || destinations.isEmpty ? candidates.first : destinations.first;
        final row = sheet.value[chosen], phone = first(4);
        final prepaid = RegExp(r'선결제|선결재|payinadvance|prepaid').hasMatch(key('${first(2)} ${cell(row, 2)} ${cell(row, 6)}'));
        var sourceNo = city ? 10000 + number! : number!;
        if (!forBase && result.containsKey(sourceNo)) sourceNo = 100000 + (city ? 10000 : 0) + block.first + 1;
        final entry = <String, dynamic>{
          'source_no': sourceNo, 'original_source_no': number,
          'source_sheet': sheet.key, 'source_row': block.first + 1,
          if (forBase && chosen != block.first) 'selected_row': chosen + 1,
          'customer_name': name, 'alternate_name': alternate, 'company_name': '',
          'phone': digits(phone), 'phone_display': phone, 'delivery_type': city ? 'city' : 'province',
          'local_company': cell(row, 5), 'destination_address': cell(row, 6),
          'paid_by': prepaid ? '선결제' : '', 'notes': '',
          'preferred': marked.isNotEmpty || (colorPriority?.call(sheet.key, chosen) ?? 1) >= 3,
          'active': true,
        };
        // Preserve the actual No. for both sides of a BASE collision.
        if (forBase) {
          baseRows.add(entry);
        } else {
          result[sourceNo] = entry;
        }
        block.clear();
      }
      for (var i = header + 1; i < sheet.value.length; i++) {
        final row = sheet.value[i];
        if (row.take(8).every((c) => c.trim().isEmpty)) continue;
        final next = int.tryParse(digits(cell(row, 0)));
        if (forBase) {
          final name = cell(row, 1);
          if (name.isNotEmpty && next == null &&
              (block.isEmpty || name != cell(sheet.value[block.first], 1))) {
            throw StateError('${sheet.key} · A${i + 1} · $name 고객의 번호를 확인해 주세요.');
          }
          final error = row.take(8).toList().indexWhere((c) =>
              RegExp(r'^#(?:REF!|VALUE!|DIV/0!|N/A|NAME\?|NUM!|NULL!|LK_UNCALCULATED!)$').hasMatch(c.trim()));
          if (error >= 0) {
            throw StateError('${sheet.key} · ${String.fromCharCode(65 + error)}${i + 1}의 수식을 확인해 주세요.');
          }
        }
        if (next != null) { flush(); number = next; }
        if (number != null) block.add(i);
      }
      flush();
    }
    return forBase ? baseRows : result.values.toList();
  }

  static List<Map<String, dynamic>>? shares(Map<String, List<List<String>>> workbook,
      {bool includeLocations = false}) {
    // The renamed BASE sheet is authoritative; older BASE files remain valid.
    final sheets = workbook.entries.where((e) => ['remark및특이사항', '명세서선공유'].contains(key(e.key))).toList();
    sheets.sort((a, b) => (key(a.key) == 'remark및특이사항' ? 0 : 1).compareTo(key(b.key) == 'remark및특이사항' ? 0 : 1));
    if (sheets.isEmpty) return null;
    final rows = sheets.first.value;
    final header = rows.indexWhere((r) => ['name', '이름', '고객명'].contains(key(cell(r, 1))) && ['tel', 'phone', '전화번호', '연락처'].contains(key(cell(r, 2))));
    if (header < 0) throw StateError('${sheets.first.key}: Name/Tel 제목 행을 확인하세요.');
    final result = <Map<String, dynamic>>[];
    for (var i = header + 1; i < rows.length; i++) {
      final row = rows[i];
      final name = cell(row, 1), phone = cell(row, 2), content = cell(row, 3);
      if (name.isEmpty || digits(phone).isEmpty) continue;
      result.add({
        if (includeLocations) 'source_sheet': sheets.first.key,
        if (includeLocations) 'source_row': i + 1,
        'source_no': result.length + 1, 'customer_name': name, 'phone': digits(phone),
        'phone_display': phone, 'content': content.isEmpty ? '카톡 명세서 선공유' : content,
      });
    }
    return result;
  }
  static List<Map<String, dynamic>>? zones(Map<String, List<List<String>>> workbook,
      {bool includeLocations = false}) {
    final rows = workbook['고객 리스트'];
    if (rows == null) return null;
    final header = rows.indexWhere((r) => key(cell(r, 1)) == '고정분류고객' && key(cell(r, 2)) == '구획');
    if (header < 0) return null;
    final result = <Map<String, dynamic>>[];
    for (var i = header + 1; i < rows.length && i < 200; i++) {
      final name = cell(rows[i], 1), zone = cell(rows[i], 2);
      if (name.isNotEmpty && zone.isNotEmpty) {
        result.add({
          if (includeLocations) 'source_sheet': '고객 리스트',
          if (includeLocations) 'source_row': i + 1,
          'customer_name': name, 'zone': zone,
        });
      }
    }
    return result;
  }

}

