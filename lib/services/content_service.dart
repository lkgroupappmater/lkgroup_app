import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../core/app_language.dart';
import 'content_translation_service.dart';
import '../core/route_catalog.dart';

class ContentService {
  ContentService._();

  static SupabaseClient? get _client =>
      SupabaseConfig.isConfigured ? Supabase.instance.client : null;

  static String companyArticleDate(Map<String, dynamic> row) =>
      '${row['event_date'] ?? row['original_published_at'] ?? row['published_at'] ?? ''}'.split('T').first;

  static int compareCompanyArticles(Map<String, dynamic> a, Map<String, dynamic> b) {
    final date = companyArticleDate(b).compareTo(companyArticleDate(a));
    return date != 0 ? date : '${a['id']}'.compareTo('${b['id']}');
  }

  static Future<List<Map<String,dynamic>>> fetchCompanyArticles({AppLanguage language=AppLanguage.korean}) async {
    final client=_client; if(client==null)return [];
    final rows=await client.from('website_articles').select()
        .eq('status','published').eq('verified',true)
        .lte('published_at',DateTime.now().toUtc().toIso8601String())
        .order('published_at',ascending:false).limit(500);
    final articles = List<Map<String,dynamic>>.from(rows)..sort(compareCompanyArticles);
    return _localizedRows(articles,language,const ['title','summary','body']);
  }

  static Future<List<Map<String, dynamic>>> fetchSchedules({
    bool includePendingDeletion = false,
    AppLanguage language = AppLanguage.korean,
  }) async {
    final client = _client;
    if (client == null) return <Map<String, dynamic>>[];

    var query = client.from('shipping_schedules').select();
    if (!includePendingDeletion) {
      query = query
          .isFilter('deleted_at', null)
          .eq('deletion_status', 'active')
          .eq('is_visible', true);
    }

    final rows = await query;
    var result = List<Map<String, dynamic>>.from(rows);

    // 홈용 조회에서는 DB/RLS 상태와 무관하게 앱에서도 한 번 더
    // active + 미삭제 자료만 통과시킵니다.
    if (!includePendingDeletion) {
      result = result.where((row) {
        final deletionStatus =
            '${row['deletion_status'] ?? 'active'}'.trim().toLowerCase();
        final deletedAt = row['deleted_at'];
        return row['is_visible'] != false && deletionStatus == 'active' &&
            (deletedAt == null || '$deletedAt'.trim().isEmpty);
      }).toList();
    }

    result.sort((a, b) {
      final left = (a['departure_date'] ??
              a['booking_close_date'] ??
              a['closing_date'] ??
              '')
          .toString();
      final right = (b['departure_date'] ??
              b['booking_close_date'] ??
              b['closing_date'] ??
              '')
          .toString();
      return left.compareTo(right);
    });

    return _localizedRows(
      result.map((row) => <String, dynamic>{...row, 'tracking_route': row['route'], 'tracking_status': row['status']}).toList(),
      language,
      const <String>['route', 'origin', 'destination', 'status', 'detail'],
    );
  }

  static Future<List<Map<String, dynamic>>> fetchNotices({
    bool includePendingDeletion = false,
    AppLanguage language = AppLanguage.korean,
  }) async {
    final client = _client;
    if (client == null) return <Map<String, dynamic>>[];

    var query = client.from('notices').select();
    if (!includePendingDeletion) {
      query = query
          .isFilter('deleted_at', null)
          .eq('deletion_status', 'active')
          .lte('published_at', DateTime.now().toUtc().toIso8601String());
    }

    final rows = await query
        .order('is_pinned', ascending: false)
        .order('published_at', ascending: false);

    var result = List<Map<String, dynamic>>.from(rows);

    if (!includePendingDeletion) {
      result = result.where((row) {
        final deletionStatus =
            '${row['deletion_status'] ?? 'active'}'.trim().toLowerCase();
        final deletedAt = row['deleted_at'];
        return deletionStatus == 'active' &&
            (deletedAt == null || '$deletedAt'.trim().isEmpty);
      }).toList();
    }

    return _localizedRows(
      result,
      language,
      const <String>['title', 'content'],
    );
  }

  static Future<Map<String, dynamic>> createSchedule(
      Map<String, dynamic> data) async {
    final client = _requireClient();
    final row = await client
        .from('shipping_schedules')
        .insert({
          ...data,
          'deletion_status': 'active',
          'deleted_at': null,
          'purge_after': null,
        })
        .select()
        .single();
    unawaited(ContentTranslationService.fillMissing(client, 'shipping_schedules', row));
    return Map<String, dynamic>.from(row);
  }

  static Future<Map<String, dynamic>> updateSchedule(
    String id,
    Map<String, dynamic> data, {String? expectedUpdatedAt}
  ) async {
    final client = _requireClient();
    var query = client.from('shipping_schedules').update({...data, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);
    if (expectedUpdatedAt != null && expectedUpdatedAt.isNotEmpty) query = query.eq('updated_at', expectedUpdatedAt);
    final row = await query.select().maybeSingle();
    if (row == null) throw StateError('다른 곳에서 변경된 자료입니다. 입력 내용을 보관하고 다시 열어 주세요. / This item changed elsewhere. Keep your input and reopen it.');
    unawaited(ContentTranslationService.fillMissing(client, 'shipping_schedules', row));
    return Map<String, dynamic>.from(row);
  }

  static Future<void> requestScheduleDeletion(String id) async {
    final client = _requireClient();
    final now = DateTime.now().toUtc();
    await client.from('shipping_schedules').update({
      'deleted_at': now.toIso8601String(),
      'purge_after': now.add(const Duration(days: 30)).toIso8601String(),
      'deletion_status': 'pending',
    }).eq('id', id);
  }

  static Future<void> restoreSchedule(String id) async {
    final client = _requireClient();
    await client.from('shipping_schedules').update({
      'deleted_at': null,
      'purge_after': null,
      'deletion_status': 'active',
    }).eq('id', id);
  }

  static Future<void> hardDeleteSchedule(String id) async {
    final client = _requireClient();
    await client.from('shipping_schedules').delete().eq('id', id);
  }

  static Future<Map<String, dynamic>> createNotice(
      Map<String, dynamic> data) async {
    final client = _requireClient();
    final row = await client
        .from('notices')
        .insert({
          ...data,
          'deletion_status': 'active',
          'deleted_at': null,
          'purge_after': null,
        })
        .select()
        .single();
    unawaited(ContentTranslationService.fillMissing(client, 'notices', row));
    return Map<String, dynamic>.from(row);
  }

  static Future<Map<String, dynamic>> updateNotice(
    String id,
    Map<String, dynamic> data, {String? expectedUpdatedAt}
  ) async {
    final client = _requireClient();
    var query = client.from('notices').update({...data, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);
    if (expectedUpdatedAt != null && expectedUpdatedAt.isNotEmpty) query = query.eq('updated_at', expectedUpdatedAt);
    final row = await query.select().maybeSingle();
    if (row == null) throw StateError('다른 곳에서 변경된 자료입니다. 입력 내용을 보관하고 다시 열어 주세요. / This item changed elsewhere. Keep your input and reopen it.');
    unawaited(ContentTranslationService.fillMissing(client, 'notices', row));
    return Map<String, dynamic>.from(row);
  }

  static Future<void> requestNoticeDeletion(String id) async {
    final client = _requireClient();
    final now = DateTime.now().toUtc();
    await client.from('notices').update({
      'deleted_at': now.toIso8601String(),
      'purge_after': now.add(const Duration(days: 30)).toIso8601String(),
      'deletion_status': 'pending',
    }).eq('id', id);
  }

  static Future<void> restoreNotice(String id) async {
    final client = _requireClient();
    await client.from('notices').update({
      'deleted_at': null,
      'purge_after': null,
      'deletion_status': 'active',
    }).eq('id', id);
  }

  static Future<void> hardDeleteNotice(String id) async {
    final client = _requireClient();
    await client.from('notices').delete().eq('id', id);
  }

  static Future<void> retryMissingTranslations() async {
    final client = _client;
    if (client != null) await ContentTranslationService.retryMissing(client);
  }

  static SupabaseClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw StateError('Supabase가 초기화되지 않았습니다.');
    }
    return client;
  }

  static List<Map<String, dynamic>> _localizedRows(
    List<Map<String, dynamic>> rows,
    AppLanguage language,
    List<String> fields,
  ) {
    if (language == AppLanguage.korean) return rows;
    final suffix = language == AppLanguage.lao ? 'lo' : 'en';
    return [
      for (final row in rows)
        <String, dynamic>{
          ...row,
          for (final field in fields)
            field: _localizedField(row, field, suffix, language),
        },
    ];
  }

  static dynamic _localizedField(
    Map<String, dynamic> row,
    String field,
    String suffix,
    AppLanguage language,
  ) {
    final source = '${row[field] ?? ''}'.trim();
    final translated = '${row['${field}_$suffix'] ?? ''}'.trim();
    if (translated.isEmpty) {
      return field == 'route'
          ? RouteCatalog.localizedLabel(source, language)
          : row[field];
    }

    // A malformed batch translation previously joined notice/schedule body
    // text into a short title or route. Never render that as a home-card label.
    if ((field == 'title' || field == 'route') &&
        (translated.contains('\n') ||
            translated.length > source.length * 8 + 80)) {
      return row[field];
    }
    return row['${field}_$suffix'];
  }
}
