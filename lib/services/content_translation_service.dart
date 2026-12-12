import 'package:supabase_flutter/supabase_flutter.dart';

/// Repairs missing translations after the editor has saved the source row.
class ContentTranslationService {
  static const _fields = {
    'shipping_schedules': ['route', 'origin', 'destination', 'status', 'detail'],
    'notices': ['title', 'content'],
  };
  static final _active = <(String, String, String)>{};
  static bool _scanning = false;
  static DateTime? _lastScan;
  static String? _lastOwner;

  static Future<void> fillMissing(
    SupabaseClient client, String table, Map<String, dynamic> row,
  ) async {
    final id = row['id'];
    final revision = row['updated_at']?.toString();
    if (id == null || revision == null || row['deleted_at'] != null ||
        (row['deletion_status'] ?? 'active') != 'active') return;

    final key = (table, id.toString(), revision);
    if (!_active.add(key)) return;
    final owner = client.auth.currentUser?.id;
    try {
      final generated = <String, String>{};
      for (final suffix in const ['en', 'lo']) {
        final pending = [
          for (final field in _fields[table]!)
            if ('${row[field] ?? ''}'.trim().isNotEmpty &&
                '${row['${field}_$suffix'] ?? ''}'.trim().isEmpty) field,
        ];
        if (pending.isEmpty) continue;
        try {
          final response = await client.functions.invoke('ai-assistant', body: {
            'mode': 'translate',
            'allow_deferred': false,
            'target_language': suffix,
            'texts': [for (final field in pending) row[field]],
            'text_fields': pending,
          }).timeout(const Duration(seconds: 110));
          final body = response.data;
          if (response.status != 200 || body is! Map || body['deferred'] == true) continue;
          final values = body['translations'];
          if (values is! List || values.length != pending.length ||
              values.any((v) => v is! String || v.trim().isEmpty)) continue;
          for (var i = 0; i < pending.length; i++) {
            generated['${pending[i]}_$suffix'] = (values[i] as String).trim();
          }
        } catch (_) {
          // Keep missing fields empty for the next manager session.
        }
      }
      if (generated.isEmpty || client.auth.currentUser?.id != owner) return;
      await client.from(table).update({
        ...generated,
        'auto_content_translations': generated,
      }).eq('id', id).eq('updated_at', revision);
    } catch (_) {
      // Permissions, network errors and stale edits must never block the editor.
    } finally {
      _active.remove(key);
    }
  }

  static Future<void> retryMissing(SupabaseClient client) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null || _scanning) return;
    final now = DateTime.now();
    if (owner == _lastOwner && _lastScan != null &&
        now.difference(_lastScan!) < const Duration(minutes: 5)) return;
    _lastOwner = owner;
    _lastScan = now;
    _scanning = true;
    try {
      for (final entry in _fields.entries) {
        final columns = [
          'id', 'updated_at', ...entry.value,
          for (final field in entry.value) ...['${field}_en', '${field}_lo'],
        ];
        final rows = await client.from(entry.key).select(columns.join(','))
            .eq('deletion_status', 'active').isFilter('deleted_at', null);
        for (final row in rows) {
          if (client.auth.currentUser?.id != owner) return;
          await fillMissing(client, entry.key, row);
        }
      }
    } catch (_) {
      // A later manager visit retries the scan.
    } finally {
      _scanning = false;
    }
  }
}
