import '../services/receipt_extra_cost_service.dart';

/// Delivery fees are manually priced; a suggested row is never saved as zero.
class ReceiptDeliveryCost {
  ReceiptDeliveryCost._();

  static String name(String? type) => switch (type) {
    'province' => '지방배송',
    'city' => '시내배송',
    _ => '',
  };

  static String? prepaidType(
    Iterable<Map<String, dynamic>> rows, {
    String? profileType,
    bool profilePrepaid = false,
  }) {
    if (profileType != null) {
      return profilePrepaid && ['province', 'city'].contains(profileType)
          ? profileType
          : null;
    }
    return typesForRows(rows).firstOrNull;
  }

  static Set<String> typesForRows(Iterable<Map<String, dynamic>> rows,
      [Map<Map<String, dynamic>, String> selected = const {}]) {
    final types = <String>{};
    const names = {'province': ['지방배송', 'provincialdelivery', 'provincedelivery'],
                   'city': ['시내배송', 'citydelivery']};
    const payments = ['선결제', '선결재', '선불', 'prepaid', 'payinadvance'];
    for (final row in rows) {
      final category = selected[row];
      if (category != null) {
        if (category == 'province_prepaid') types.add('province');
        if (category == 'city_prepaid') types.add('city');
        continue;
      }
      final note = [row['special_note_auto'], row['special_note'] ?? row['notes']]
          .whereType<String>().join('|').toLowerCase()
          .replaceAll(RegExp(r'[\s_\-()（）:：]+'), '');
      for (final entry in names.entries) {
        if (entry.value.any((n) => payments.any((p) => note.contains(n + p) || note.contains(p + n)))) {
          types.add(entry.key);
        }
      }
    }
    return types;
  }

  static String? typeOf(ExtraCostItem cost) {
    if (['province', 'city'].contains(cost.deliveryType))
      return cost.deliveryType;
    final text = cost.name.toLowerCase().replaceAll(RegExp(r'\s'), '');
    if (RegExp(r'^(지방배송|provincialdelivery|provincedelivery)(비|비용|운임|fee|cost)?$')
        .hasMatch(text))
      return 'province';
    if (RegExp(r'^(시내배송|citydelivery)(비|비용|운임|fee|cost)?$').hasMatch(text))
      return 'city';
    return null;
  }

  static List<ExtraCostItem> forRows(List<ExtraCostItem> costs, Iterable<Map<String, dynamic>> rows,
      Map<Map<String, dynamic>, String> selected) =>
      typesForRows(rows, selected).fold<List<ExtraCostItem>>(costs, (result, type) => forStatement(result, type));

  static List<ExtraCostItem> forStatement(
    List<ExtraCostItem> costs,
    String? type,
  ) {
    if (type == null || costs.any((cost) => typeOf(cost) == type)) return costs;
    return [
      ...costs,
      ExtraCostItem(
        name: name(type),
        amountUsd: 0,
        deliveryType: type,
        pending: true,
      ),
    ];
  }
}
