import 'package:flutter/material.dart';

import '../core/app_language.dart';
import '../services/excel_customer_review.dart';
import '../services/excel_import_queue_service.dart';

extension _ReviewText on AppLanguage {
  String pick(String ko, String en, String lo) => switch (this) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };

  String reason(String value) => switch (value) {
    'missing_digits' => pick('번호 1~2자리 누락 의심', 'Possibly missing 1–2 digits', 'ເບີອາດຂາດ 1–2 ຕົວ'),
    'same_name' => pick('이름 일치 · 이전 번호나 현지 번호 확인', 'Same name · check old or local number', 'ຊື່ຄືກັນ · ກວດເບີເກົ່າ ຫຼື ເບີທ້ອງຖິ່ນ'),
    'same_phone' => pick('연락처 일치', 'Same phone', 'ເບີຄືກັນ'),
    'similar_name' => pick('이름 유사', 'Similar name', 'ຊື່ຄ້າຍກັນ'),
    'similar_phone' => pick('연락처 유사', 'Similar phone', 'ເບີຄ້າຍກັນ'),
    'exact' => pick('이름·연락처 일치', 'Same name and phone', 'ຊື່ ແລະ ເບີຄືກັນ'),
    _ => pick('기존 고객 확인', 'Check existing customer', 'ກວດລູກຄ້າເກົ່າ'),
  };
}

class ExcelCustomerReviewActions extends StatelessWidget {
  const ExcelCustomerReviewActions({
    super.key, required this.job, required this.review, required this.language,
  });

  final ExcelImportJob job;
  final ExcelCustomerReview review;
  final AppLanguage language;

  Future<void> _open(BuildContext context) async {
    if (!job.visible || job.customerReview != review) return;
    final approval = await showModalBottomSheet<ExcelCustomerApproval>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (_) => ExcelCustomerReviewSheet(
        fileName: job.fileName, review: review, language: language,
      ),
    );
    if (context.mounted && approval != null) {
      ExcelImportQueueService.instance.resolveCustomers(job, review, approval);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = language.pick;
    return Wrap(children: [
      TextButton.icon(
        icon: const Icon(Icons.fact_check_outlined),
        onPressed: () => _open(context),
        label: Text('${tr('고객 추천 확인', 'Review customers', 'ກວດລູກຄ້າ')} (${review.groups.length})'),
      ),
      TextButton(
        onPressed: () => ExcelImportQueueService.instance.resolveCustomers(job, review, null),
        child: Text(tr('업로드 취소', 'Cancel upload', 'ຍົກເລີກອັບໂຫຼດ')),
      ),
    ]);
  }
}

class ExcelCustomerReviewSheet extends StatefulWidget {
  const ExcelCustomerReviewSheet({
    super.key, required this.fileName, required this.review, required this.language,
  });

  final String fileName;
  final ExcelCustomerReview review;
  final AppLanguage language;

  @override
  State<ExcelCustomerReviewSheet> createState() => _ExcelCustomerReviewSheetState();
}

class _ExcelCustomerReviewSheetState extends State<ExcelCustomerReviewSheet> {
  final _choices = <int, ExcelCustomerChoice>{};

  Future<void> _edit(int index) async {
    final group = widget.review.groups[index];
    final initial = _choices[index]?.edit ?? group.contact;
    final tr = widget.language.pick;
    var name = initial.name;
    var phone = initial.phone;
    var invalid = false;
    final result = await showDialog<ExcelContact>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) => AlertDialog(
        scrollable: true,
        title: Text(tr('직접 수정', 'Edit contact', 'ແກ້ໄຂເອງ')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(
            initialValue: name, onChanged: (v) => name = v, maxLength: 160,
            decoration: InputDecoration(labelText: tr('이름', 'Name', 'ຊື່')),
          ),
          TextFormField(
            initialValue: phone, onChanged: (v) => phone = v, maxLength: 160,
            decoration: InputDecoration(labelText: tr('연락처', 'Phone', 'ເບີໂທ')),
          ),
          if (invalid) Text(tr(
            '이름이나 연락처를 수정하세요. 기존 구분 문구와 연락처는 지울 수 없습니다.',
            'Change the name or phone. Keep any original prefix and do not clear the phone.',
            'ແກ້ໄຂຊື່ ຫຼື ເບີໂທ. ຢ່າລຶບຄຳນຳໜ້າ ຫຼື ເບີໂທ.',
          ), style: TextStyle(color: Colors.red.shade800)),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('취소', 'Cancel', 'ຍົກເລີກ')),
          ),
          FilledButton(
            onPressed: () {
              final edited = (name: name.trim(), phone: phone.trim());
              if (group.canEdit(edited)) {
                Navigator.pop(context, edited);
              } else {
                update(() => invalid = true);
              }
            },
            child: Text(tr('수정값 선택', 'Use edit', 'ໃຊ້ຄ່າທີ່ແກ້ໄຂ')),
          ),
        ],
      )),
    );
    if (mounted && result != null) {
      setState(() => _choices[index] = ExcelCustomerChoice.manual(result));
    }
  }

  String _display(ExcelContact contact) => [
    contact.name.isEmpty ? '—' : contact.name,
    contact.phone.isEmpty ? '—' : contact.phone,
  ].join(' · ');

  Widget _group(int index) {
    final tr = widget.language.pick;
    final group = widget.review.groups[index];
    final selected = _choices[index];
    final current = selected?.number ?? (selected == null ? null : selected.edit != null ? -1 : 0);
    final boxes = group.boxes.take(5).join(', ') + (group.boxes.length > 5 ? '…' : '');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Excel · ${_display(group.contact)}', style: const TextStyle(fontWeight: FontWeight.bold)),
      Text('${tr('화물번호', 'Box no.', 'ເລກກ່ອງ')} (${group.boxes.length}) · $boxes'),
      if (group.guarded || group.candidates.any((c) => c.guarded))
        Text(tr(
          '지불처·동명이인·공용 번호를 확인하세요. 별도 고객이면 입력값을 유지하세요.',
          'Check the payer, namesakes and shared numbers. Keep the input for a separate customer.',
          'ກວດຜູ້ຈ່າຍ, ຊື່ຊ້ຳ ແລະ ເບີຮ່ວມ. ຖ້າແຍກລູກຄ້າ ໃຫ້ຮັກສາຄ່າເດີມ.',
        ), style: TextStyle(color: Colors.orange.shade900)),
      for (final c in group.candidates)
        RadioListTile<int>(
          contentPadding: EdgeInsets.zero,
          value: c.number, groupValue: current,
          onChanged: (_) => setState(() => _choices[index] = ExcelCustomerChoice.existing(c.number)),
          title: Text('LK ${c.number.toString().padLeft(4, '0')} · ${_display(c.contact)}'),
          subtitle: Text(widget.language.reason(c.reason)),
        ),
      RadioListTile<int>(
        contentPadding: EdgeInsets.zero, value: -1, groupValue: current,
        onChanged: (_) => _edit(index),
        title: Text(tr('직접 수정', 'Edit contact', 'ແກ້ໄຂເອງ')),
        subtitle: selected?.edit == null ? null : Text(_display(selected!.edit!)),
      ),
      RadioListTile<int>(
        contentPadding: EdgeInsets.zero, value: 0, groupValue: current,
        onChanged: (_) => setState(() => _choices[index] = const ExcelCustomerChoice.keep()),
        title: Text(tr('입력값 유지 · 신규 또는 별도 고객', 'Keep input · new or separate customer', 'ໃຊ້ຄ່າເດີມ · ລູກຄ້າໃໝ່ ຫຼື ແຍກລູກຄ້າ')),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.review.groups.length;
    final tr = widget.language.pick;
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: .84,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${tr('신규 ID 생성 전 고객 확인', 'Check before creating IDs', 'ກວດກ່ອນສ້າງ ID')} · ${_choices.length}/$count',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(tr(
              '선택은 표시된 화물에만 적용됩니다. 기존 고객 원장은 수정하지 않습니다.',
              'Choices apply only to the listed boxes. Registry contacts stay unchanged.',
              'ໃຊ້ສະເພາະກ່ອງທີ່ສະແດງ. ຂໍ້ມູນລູກຄ້າເດີມຍັງຄືເກົ່າ.',
            )),
            const Divider(),
            Expanded(child: ListView.separated(
              itemCount: count,
              itemBuilder: (_, i) => _group(i),
              separatorBuilder: (_, __) => const Divider(),
            )),
            OverflowBar(children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('닫기', 'Close', 'ປິດ')),
              ),
              FilledButton(
                onPressed: _choices.length != count ? null : () {
                  final approval = widget.review.approve([for (var i = 0; i < count; i++) _choices[i]!]);
                  Navigator.pop(context, approval);
                },
                child: Text(tr('확인 후 업로드', 'Confirm upload', 'ຢືນຢັນອັບໂຫຼດ')),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
