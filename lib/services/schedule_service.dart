import '../config/supabase_config.dart';
import '../core/cargo_tracking.dart';
import 'supabase_service.dart';

class ScheduleService {
  ScheduleService._();
  static final instance = ScheduleService._();

  Future<List<Map<String, dynamic>>> list() async {
    if (!SupabaseConfig.isConfigured) return const [];
    final rows = await SupabaseService.client.from('shipping_schedules').select().order('estimated_arrival_date');
    return List<Map<String, dynamic>>.from(rows);
  }

  static bool isLaosBound(String route) => RegExp(
    r'(?:->|→|[-_/–—])\s*(?:라오스|la(?:os?)?|ລາວ)(?![a-z])',
    caseSensitive: false,
  ).hasMatch(route);

  Future<List<Map<String, dynamic>>> withMemberVoyageDates(List<Map<String, dynamic>> rows) async {
    final trips = <(String, String, String)>{};
    for (final row in rows) {
      final route = '${row['route'] ?? ''}';
      final year = '${row['shipment_year'] ?? ''}';
      final voyage = '${row['voyage'] ?? ''}';
      if (route.isNotEmpty && year.isNotEmpty && voyage.isNotEmpty) trips.add((route, year, voyage));
    }
    final keys = trips.toList();
    final dates = <(String, String, String), Map<String, dynamic>>{};
    for (var start = 0; start < keys.length; start += 200) {
      final batch = keys.skip(start).take(200);
      try {
        final found = await SupabaseService.client.rpc('member_cargo_voyage_dates', params: {
          'p_trips': [for (final key in batch) {'route': key.$1, 'year': key.$2, 'voyage': key.$3}],
        });
        for (final date in List<Map<String, dynamic>>.from(found as List)) {
          dates[('${date['route']}', '${date['year']}', '${date['voyage']}')] = date;
        }
      } catch (_) {
        for (final key in batch.where((trip) => isLaosBound(trip.$1))) {
          dates[key] = {'unavailable': true};
        }
      }
    }
    return [
      for (final row in rows)
        {...row, 'voyage_dates': dates[('${row['route']}', '${row['shipment_year']}', '${row['voyage']}')]},
    ];
  }

  Future<Map<String, dynamic>?> findForCargo(
    Map<String, dynamic> cargo, {
    List<Map<String, dynamic>>? schedules,
  }) async {
    final rows = schedules ?? await list();
    return CargoTracking.findSchedule(cargo, rows);
  }

  Future<void> save(Map<String, dynamic> data, {int? id}) async {
    if (!SupabaseConfig.isConfigured) return;
    if (id == null) {
      await SupabaseService.client.from('shipping_schedules').insert(data);
    } else {
      await SupabaseService.client.from('shipping_schedules').update(data).eq('id', id);
    }
  }

  Future<void> delete(int id) async {
    if (!SupabaseConfig.isConfigured) return;
    await SupabaseService.client.from('shipping_schedules').delete().eq('id', id);
  }
}
