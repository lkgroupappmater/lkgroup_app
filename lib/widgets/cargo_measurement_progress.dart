import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/app_language.dart';
import '../core/measurement_input.dart';

/// The submitted search results are the source of truth. Editing a dialog
/// cannot change these counts until its saved rows are read back.
class CargoMeasurementProgress extends StatelessWidget {
  const CargoMeasurementProgress({
    super.key,
    required this.rows,
    required this.selectedIds,
    required this.language,
  });

  final List<Map<String, dynamic>> rows;
  final Set<String> selectedIds;
  final AppLanguage language;

  static int _quantity(Map<String, dynamic> row) {
    final raw = row['quantity'];
    if (MeasurementInput.blank(raw)) return 1;
    final n = raw is num ? raw : num.tryParse('$raw'.trim());
    return n != null && n.isFinite && n > 0 && n == n.truncate()
        ? n.toInt()
        : 0;
  }

  // Zero is valid to save but still requires a measurement for this tally.
  static Iterable<String> _missing(Map<String, dynamic> row) =>
      MeasurementInput.fields.where((key) {
        final raw = row[key];
        final n = raw is num ? raw : num.tryParse('$raw'.replaceAll(',', '').trim());
        return n == null || !n.isFinite || n <= 0;
      });

  static ({int selected, int complete, int total}) count(
    Iterable<Map<String, dynamic>> rows,
    Set<String> selectedIds,
  ) {
    var selected = 0, complete = 0, total = 0;
    for (final row in rows) {
      final quantity = _quantity(row);
      total += quantity;
      if (selectedIds.contains('${row['id']}')) selected += quantity;
      if (_missing(row).isEmpty) complete += quantity;
    }
    return (selected: selected, complete: complete, total: total);
  }

  static String _pending(AppLanguage language) => switch (language) {
    AppLanguage.korean => '미완료',
    AppLanguage.english => 'Incomplete',
    AppLanguage.lao => 'ຍັງບໍ່ຄົບ',
  };

  static Widget _tag(String text, {bool done = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: done ? const Color(0xFFE0F6EC) : const Color(0xFFFFF0DC),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(text, style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: done ? const Color(0xFF126144) : const Color(0xFF8F4000),
    )),
  );

  static Widget? marker(Map<String, dynamic> row, AppLanguage language) {
    if (_quantity(row) == 0) return null;
    final keys = _missing(row).toList();
    if (keys.isEmpty) return null;
    final labels = switch (language) {
      AppLanguage.korean => const ['중량', '길이', '너비', '높이'],
      AppLanguage.english => const ['Weight', 'Length', 'Width', 'Height'],
      AppLanguage.lao => const ['ນ້ຳໜັກ', 'ຍາວ', 'ກວ້າງ', 'ສູງ'],
    };
    return Tooltip(
      message: keys.map((key) => labels[MeasurementInput.fields.indexOf(key)]).join(' · '),
      child: _tag(_pending(language)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boxes = count(rows, selectedIds);
    final pending = boxes.total - boxes.complete;
    final (title, selected, complete, found, done) = switch (language) {
      AppLanguage.korean => ('중량·크기', '선택', '입력 완료', '검색 ${boxes.total}박스', '모두 완료'),
      AppLanguage.english => ('Weight & size', 'Selected', 'Complete',
          '${boxes.total} ${boxes.total == 1 ? 'box' : 'boxes'} found', 'All complete'),
      AppLanguage.lao => ('ນ້ຳໜັກ ແລະ ຂະໜາດ', 'ເລືອກ', 'ປ້ອນແລ້ວ',
          'ພົບ ${boxes.total} ກ່ອງ', 'ຄົບແລ້ວ'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(title, style: const TextStyle(
            fontWeight: FontWeight.bold, color: AppColors.primary,
          )),
          if (pending > 0) _tag('${_pending(language)} $pending')
          else if (boxes.total > 0) _tag(done, done: true),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 14, runSpacing: 4, children: [
          for (final text in ['$selected ${boxes.selected}', '$complete ${boxes.complete}', found])
            Text(text, style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary,
            )),
        ]),
      ]),
    );
  }
}
