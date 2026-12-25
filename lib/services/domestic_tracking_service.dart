import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

class DomesticTrackingException implements Exception {
  const DomesticTrackingException(this.code);
  final String code;
}

class DomesticTrackingService {
  static String? get currentUserId => SupabaseService.isReady ? SupabaseService.client.auth.currentUser?.id : null;
  // Only the confirmed ANS prefix is eligible for a numeric suggestion.
  static String? detectCarrier(String value) {
    final n = value.toUpperCase().replaceAll(RegExp(r'\s'), '');
    if (RegExp(r'^VTE\d{11}$').hasMatch(n)) return 'HAL';
    if (RegExp(r'^826\d{10}$').hasMatch(n)) return 'ANS';
    if (RegExp(r'^JTLA\d{12}$').hasMatch(n)) return 'JT';
    if (RegExp(r'^VT\d{3}-\d{5}-\d{5}$').hasMatch(n) ||
        RegExp(r'^VT\d{13}$').hasMatch(n)) return 'MIXAY';
    if (RegExp(r'^[A-Z]{2}\d{9}LA$').hasMatch(n)) {
      const weights = [8, 6, 4, 2, 3, 5, 9, 7];
      var sum = 0;
      for (var i = 0; i < weights.length; i++) {
        sum += int.parse(n[i + 2]) * weights[i];
      }
      final digit = 11 - sum % 11;
      final expected = digit == 10 ? 0 : digit == 11 ? 5 : digit;
      if (int.parse(n[10]) == expected) return 'LAOPOST';
    }
    return null;
  }

  static bool isAnsCandidate(String value) =>
      RegExp(r'^\d{13}$').hasMatch(value.trim());

  static const carriers = <String, String>{
    'HAL': 'HAL · Houng Aloun',
    'ANS': 'ANS · Anousith',
    'MIXAY': 'Mixay',
    'JT': 'J&T Express',
    'LAOPOST': 'Lao Post',
  };
  static const statuses = [
    'registered',
    'accepted',
    'in_transit',
    'ready_for_pickup',
    'out_for_delivery',
    'delivered',
    'returned',
    'exception',
    'unknown',
  ];
  static Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> body = const {},
  ]) async {
    if (!SupabaseService.isReady ||
        SupabaseService.client.auth.currentUser == null) {
      throw const DomesticTrackingException('LOGIN_REQUIRED');
    }
    try {
      final response = await SupabaseService.client.functions.invoke(
        'domestic-tracking',
        body: {'action': action, ...body},
      );
      final data = Map<String, dynamic>.from(response.data as Map);
      if (data['error'] != null)
        throw DomesticTrackingException('${data['error']}');
      return data;
    } on FunctionException catch (e) {
      final details = e.details;
      throw DomesticTrackingException(
        details is Map
            ? '${details['error'] ?? 'REQUEST_FAILED'}'
            : 'REQUEST_FAILED',
      );
    }
  }

  static String laoDate(dynamic value) {
    final date = DateTime.tryParse('$value')
        ?.toUtc()
        .add(const Duration(hours: 7));
    if (date == null) return '—';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
  }
}

