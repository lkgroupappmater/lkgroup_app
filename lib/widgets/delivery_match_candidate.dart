import 'package:flutter/material.dart';

import '../core/app_language.dart';

/// Candidate details come from the scoped review RPC. Never substitute the
/// shipment's customer ID or the internal delivery profile ID here.
class DeliveryMatchCandidate extends StatelessWidget {
  const DeliveryMatchCandidate({
    super.key,
    required this.language,
    required this.candidate,
  });

  final AppLanguage language;
  final Map<String, dynamic> candidate;

  String _text(String ko, String en, String lo) => switch (language) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };

  String get _number {
    final type = switch (candidate['type']) {
      'province' => _text('지방배송', 'Provincial delivery', 'ສົ່ງຕ່າງແຂວງ'),
      'city' => _text('시내배송', 'City delivery', 'ສົ່ງໃນເມືອງ'),
      _ => _text('배송', 'Delivery', 'ການຈັດສົ່ງ'),
    };
    final number = int.tryParse('${candidate['delivery_no']}');
    if (number == null || number < 1) {
      return '$type ${_text('번호 미확인', 'No. unknown', 'ບໍ່ຮູ້ເລກທີ')}';
    }
    return '$type ${_text('${number}번', 'No. $number', 'ເລກທີ $number')}';
  }

  String get _customer {
    final label = _text('고객 ID', 'Customer ID', 'ລະຫັດລູກຄ້າ');
    final raw = candidate['customer_codes'];
    if (raw is! List) {
      return '$label ${_text('미확인', 'unknown', 'ບໍ່ຮູ້')}';
    }
    final codes = raw.whereType<String>().map((s) => s.trim())
        .where((s) => s.isNotEmpty).toSet();
    if (codes.isEmpty) {
      return '$label ${_text('미연결', 'not linked', 'ຍັງບໍ່ເຊື່ອມໂຍງ')}';
    }
    final ids = codes.join(', ');
    if (codes.length == 1) return '$label $ids';
    return '$label ${_text('확인 필요', 'needs review', 'ຕ້ອງກວດສອບ')} · $ids';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final prepaid = candidate['is_prepaid'];
    final (payment, background, foreground) = switch (prepaid) {
      true => (_text('선결제', 'Prepaid', 'ຈ່າຍລ່ວງໜ້າ'),
          const Color(0xFFFFEBC4), const Color(0xFF794000)),
      false => (_text('일반배송', 'Standard', 'ຈັດສົ່ງປົກກະຕິ'),
          const Color(0xFFE1EFFF), const Color(0xFF134B80)),
      _ => (_text('결제 구분 미확인', 'Payment unknown', 'ບໍ່ຮູ້ປະເພດການຊຳລະ'),
          colors.errorContainer, colors.onErrorContainer),
    };
    String field(String key) => candidate[key]?.toString().trim() ?? '';
    final contact = [field('phone'), field('company')]
        .where((s) => s.isNotEmpty).join(' · ');
    const bold = TextStyle(fontWeight: FontWeight.bold);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(_number, style: bold),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: background, borderRadius: BorderRadius.circular(6),
          ),
          child: Text(payment, style: bold.copyWith(color: foreground)),
        ),
      ]),
      const SizedBox(height: 4),
      Text(_customer, style: bold.copyWith(color: colors.primary)),
      if (field('name').isNotEmpty) Text(field('name'), style: bold),
      if (field('receiver').isNotEmpty)
        Text("${_text('수령인', 'Receiver', 'ຜູ້ຮັບ')} · ${field('receiver')}"),
      if (contact.isNotEmpty) Text(contact),
      if (field('address').isNotEmpty) Text(field('address')),
      if (field('reason').isNotEmpty) Text(field('reason')),
    ]);
  }
}
