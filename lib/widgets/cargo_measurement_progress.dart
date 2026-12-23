import 'package:flutter/material.dart';
import '../core/app_colors.dart';
import '../core/app_language.dart';
import '../core/measurement_input.dart';
import 'measurement_warning.dart';

/// The submitted search results are the source of truth. Editing a dialog
/// cannot change these counts until its saved rows are read back.
class CargoMeasurementProgress extends StatelessWidget {
  const CargoMeasurementProgress({
    super.key,
    required this.rows,
    required this.selectedIds,
    required this.language,
    this.pendingOnly = false,
    this.onToggle,
  });

  final List<Map<String, dynamic>> rows;
  final Set<String> selectedIds;
  final AppLanguage language;
  final bool pendingOnly;
  final VoidCallback? onToggle;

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

  static bool isPending(Map<String, dynamic> row) =>
      _quantity(row) > 0 && _missing(row).isNotEmpty;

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

  Widget _pendingButton(int pending) {
    final (showAll, showPending) = switch (language) {
      AppLanguage.korean => ('전체 보기', '미완료 화물만 보기'),
      AppLanguage.english => ('Show all', 'Show incomplete shipments only'),
      AppLanguage.lao => ('ເບິ່ງທັງໝົດ', 'ເບິ່ງສະເພາະລາຍການທີ່ຍັງບໍ່ຄົບ'),
    };
    final label = '${_pending(language)} $pending';
    return Tooltip(
      message: pendingOnly ? showAll : showPending,
      child: Semantics(
        toggled: pendingOnly,
        child: TextButton(
          onPressed: onToggle,
          style: TextButton.styleFrom(
            backgroundColor: pendingOnly ? AppColors.primary : const Color(0xFFFFF0DC),
            foregroundColor: pendingOnly ? Colors.white : const Color(0xFF8F4000),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          child: Text(pendingOnly ? '$label · $showAll' : label),
        ),
      ),
    );
  }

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
          if (pending > 0 || pendingOnly) _pendingButton(pending),
          if (boxes.total > 0 && pending == 0) _tag(done, done: true),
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

/// Return only a confirmed server row. Drafts stay in the same dialog on failure.
class CargoMeasurementEditor extends StatefulWidget {
  const CargoMeasurementEditor({
    super.key,
    required this.item,
    required this.language,
    required this.label,
    required this.save,
  });

  final Map<String, dynamic> item;
  final AppLanguage language;
  final String Function(String) label;
  final Future<Map<String, dynamic>> Function(
    Map<String, dynamic> item, Map<String, dynamic> changes,
  ) save;

  @override
  State<CargoMeasurementEditor> createState() => _CargoMeasurementEditorState();
}

class _CargoMeasurementEditorState extends State<CargoMeasurementEditor> {
  late final _fields = {
    for (final key in MeasurementInput.fields)
      key: TextEditingController(text: '${widget.item[key] ?? ''}'),
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final raw = _fields.map((key, controller) =>
        MapEntry(key, controller.text.replaceAll(',', '').trim()));
    if (!MeasurementInput.validEdit(raw, widget.item)) {
      setState(() => _error = MeasurementInput.message(widget.language));
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final changes = raw.map<String, dynamic>((key, value) =>
          MapEntry(key, value.isEmpty ? null : num.parse(value)));
      final saved = await widget.save(widget.item, changes);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (error) {
      if (!mounted) return;
      final conflict = error is StateError && error.message == 'MEASUREMENT_CONFLICT';
      setState(() {
        _saving = false;
        _error = conflict ? switch (widget.language) {
          AppLanguage.korean => '화물 정보가 변경되어 저장하지 못했습니다. 입력값을 따로 보관한 후 다시 검색해 주세요.',
          AppLanguage.english => 'Cargo details changed. Copy your entries and search again before saving.',
          AppLanguage.lao => 'ຂໍ້ມູນສິນຄ້າປ່ຽນແປງ. ກະລຸນາສຳເນົາຂໍ້ມູນທີ່ປ້ອນແລ້ວຄົ້ນຫາໃໝ່.',
        } : widget.label('중량 / 크기 편집 실패');
      });
    }
  }

  Widget _field(String key, String label) => TextField(
    controller: _fields[key],
    readOnly: _saving,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(
      labelText: widget.label(label),
      border: const OutlineInputBorder(),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope<Map<String, dynamic>>(
    canPop: !_saving,
    child: AlertDialog(
      title: Text("${widget.item['box_number'] ?? ''} · ${widget.label('중량 / 크기 편집')}"),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeasurementWarning(
              weight: _fields['weight_kg']!, length: _fields['length_cm']!,
              width: _fields['width_cm']!, height: _fields['height_cm']!,
              language: widget.language,
            ),
            _field('weight_kg', '중량 (kg)'),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _field('length_cm', '가로 (cm)')),
              const SizedBox(width: 8),
              Expanded(child: _field('width_cm', '세로 (cm)')),
            ]),
            const SizedBox(height: 8),
            _field('height_cm', '높이 (cm)'),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(widget.label('취소')),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(widget.label('저장')),
        ),
      ],
    ),
  );
}
