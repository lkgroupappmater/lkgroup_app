import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'domestic_tracking_service.dart';
import 'live_data_service.dart';
import 'supabase_service.dart';
import 'waybill_intake_service.dart';

String normalizedTracking(String number) =>
    number.toUpperCase().replaceAll(RegExp(r'\s'), '');

/// Only non-secret fields used by the tracking screen are retained here.
class CarrierCatalog {
  const CarrierCatalog._(this.all, this.active, this._patterns, this.needsReview);

  static const fallback = CarrierCatalog._(
    DomesticTrackingService.carriers,
    DomesticTrackingService.carriers,
    {},
    false,
  );

  final Map<String, String> all;
  final Map<String, String> active;
  final Map<String, List<RegExp>> _patterns;
  final bool needsReview;

  // Only literal letters, digits, hyphens and fixed digit runs are generated
  // by the server. Refuse other expressions before compiling anything.
  static final _digits = RegExp(r'\[0-9\]\{([1-9]|[1-3][0-9]|40)\}');
  static final _notLabel = RegExp(
    r'^(?:0(?:20|30)\d{7,8}|(?:00)?856(?:20|30)\d{7,8}|20\d\d-?\d\d-?\d\d|\d{1,2}-\d{1,2}-\d{4}|\d+(?:LAK|KIP|KG))$',
  );

  static bool validSample(String number) =>
      RegExp(r'^[A-Z0-9][A-Z0-9-]{5,39}$').hasMatch(number) &&
      RegExp(r'\d').hasMatch(number) && !_notLabel.hasMatch(number);

  static RegExp? _compile(String format) {
    if (format.length > 220 || !format.startsWith('^') ||
        !format.endsWith(r'$') || format.contains('#')) return null;
    final fixed = format.substring(1, format.length - 1).replaceAllMapped(
      _digits, (match) => '#' * int.parse(match[1]!),
    );
    if (!RegExp(r'^[A-Z0-9#-]{6,40}$').hasMatch(fixed) || !fixed.contains('#') ||
        (!RegExp(r'^\d{3}#{7,37}$').hasMatch(fixed) &&
            RegExp(r'[A-Z]').allMatches(fixed).length < 2)) return null;
    return RegExp('^' + fixed.replaceAll('#', '[0-9]') + r'$');
  }

  static final codeFormat = RegExp(r'^[A-Z][A-Z0-9_]{1,23}$');

  factory CarrierCatalog.fromRows(List<dynamic> rows) {
    final all = <String, String>{};
    final active = <String, String>{};
    final patterns = <String, List<RegExp>>{};
    var customized = false;
    for (final row in rows.whereType<Map>()) {
      final code = '${row['code'] ?? ''}';
      final name = '${row['name'] ?? ''}'.trim();
      if (!codeFormat.hasMatch(code) || name.isEmpty) continue;
      all[code] = name;
      if (!DomesticTrackingService.carriers.containsKey(code) ||
          row['active'] == false || row['customized'] == true) {
        customized = true;
      }
      if (row['active'] != true) continue;
      active[code] = name;
      final formats = row['patterns'];
      if (formats is List) {
        patterns[code] = formats.whereType<String>().take(20)
            .map(_compile).whereType<RegExp>().toList();
      }
    }
    if (all.isEmpty) return fallback;
    return CarrierCatalog._(
      Map.unmodifiable(all), Map.unmodifiable(active), patterns,
      customized || patterns.values.any((formats) => formats.isNotEmpty),
    );
  }

  /// Retain historical codes, including while the first catalog is loading.
  Map<String, String> choices(String selected, {bool history = false}) {
    final names = history ? all : active;
    if (selected.isEmpty || names.containsKey(selected)) return names;
    return {...names, selected: all[selected] ?? selected};
  }

  bool learned(String code, String value) {
    final number = normalizedTracking(value);
    return validSample(number) &&
        (_patterns[code]?.any((pattern) => pattern.hasMatch(number)) ?? false);
  }

  String? detect(String value) {
    final number = normalizedTracking(value);
    if (number.length < 6 || number.length > 40) return null;
    final builtIn = DomesticTrackingService.detectCarrier(number);
    final matches = <String>{
      if (builtIn != null && active.containsKey(builtIn)) builtIn,
      for (final code in _patterns.keys)
        if (learned(code, number)) code,
    };
    return matches.length == 1 ? matches.single : null;
  }

  /// Keep a mixed batch atomic. Only registrations outside the legacy
  /// intake contract need the carrier-aware commit.
  bool needsCarrierCommit(Iterable<Map<String, dynamic>> entries) {
    for (final entry in entries) {
      if (entry['is_reference_photo'] == true) continue;
      final code = entry['carrier'];
      if (code is! String || code.isEmpty) continue;
      if (!DomesticTrackingService.carriers.containsKey(code)) return true;
      if (code == 'ANS') {
        final number = normalizedTracking(entry['tracking_number'] as String? ?? '');
        if (!DomesticTrackingService.isAnsCandidate(number) && learned(code, number)) {
          return true;
        }
      }
    }
    return false;
  }

  bool accepts(String code, String number) =>
      active.containsKey(code) &&
      (code != 'ANS' ||
       DomesticTrackingService.isAnsCandidate(normalizedTracking(number)) ||
       learned(code, number));
}

class CarrierConnections {
  static final saved = ValueNotifier<int>(0);
  static final _pending = <String, Future<Map<String, dynamic>>>{};

  static Future<Map<String, dynamic>> catalog(String owner) =>
      _pending.putIfAbsent(owner, () {
        final pending = call('catalog');
        return pending.whenComplete(() {
          _pending.remove(owner);
        });
      });


  static Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> body = const {},
  ]) => _invoke('carrier-connections', action, body);

  static Future<Map<String, dynamic>> waybills(
    String action, Map<String, dynamic> body,
  ) => _invoke('carrier-waybills', action, body);

  /// Use only LK storage identifiers. Original scan results (including
  /// empty results on failure) remain usable when review is unavailable.
  static Future<List<dynamic>> review({
    required CarrierCatalog catalog,
    required bool uploaded,
    required String batchId,
    required String fileId,
    required List<dynamic> scanned,
    Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) request =
        CarrierConnections.waybills,
  }) async {
    if (!uploaded || !catalog.needsReview) return scanned;
    try {
      final response = await request('review', {
        'batch_id': batchId, 'file_id': fileId,
      });
      final rows = response['waybills'];
      if (rows is List && rows.isNotEmpty && rows.every((row) => row is Map)) {
        return rows;
      }
    } catch (_) {
      // Review is optional and never retries via an external service.
    }
    return scanned;
  }

  static Future<Map<String, dynamic>> _invoke(
    String function, String action, Map<String, dynamic> body,
  ) async {
    final owner = DomesticTrackingService.currentUserId;
    if (owner == null) throw const DomesticTrackingException('LOGIN_REQUIRED');
    try {
      final response = await SupabaseService.client.functions.invoke(
        function,
        body: {...body, 'action': action},
      );
      if (owner != DomesticTrackingService.currentUserId) {
        throw const DomesticTrackingException('LOGIN_REQUIRED');
      }
      final data = Map<String, dynamic>.from(response.data as Map);
      if (data['error'] != null) throw DomesticTrackingException('${data['error']}');
      return data;
    } on FunctionException catch (e) {
      throw DomesticTrackingException(WaybillIntakeService.errorCode(e.details));
    }
  }
}

/// Reload only the public catalog on the existing revision stream. A failed
/// refresh keeps the last known names, or the original built-ins on cold start.
mixin CarrierCatalogState<T extends StatefulWidget> on State<T> {
  CarrierCatalog carrierCatalog = CarrierCatalog.fallback;
  String? _catalogOwner;
  String? _revision;
  bool _loadingCatalog = false;
  Future<void> initialCarrierCatalog = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _catalogOwner = DomesticTrackingService.currentUserId;
    if (_catalogOwner != null) {
      LiveDataService.instance.addListener(_onRevision);
      CarrierConnections.saved.addListener(_loadCatalog);
      initialCarrierCatalog = _loadCatalog().timeout(
        const Duration(seconds: 4), onTimeout: () {},
      );
    }
  }

  void _onRevision() {
    final topics = LiveDataService.instance.topics;
    if (topics.contains('*') || topics.contains('carrier_connections') ||
        topics.contains('domestic_tracking')) {
      _loadCatalog();
    }
  }

  Future<void> _loadCatalog() async {
    if (_loadingCatalog || _catalogOwner != DomesticTrackingService.currentUserId) return;
    _loadingCatalog = true;
    try {
      final response = await CarrierConnections.catalog(_catalogOwner!);
      final rows = response['carriers'] as List;
      final revision = jsonEncode(rows);
      if (!mounted || _revision == revision ||
          _catalogOwner != DomesticTrackingService.currentUserId) return;
      final catalog = CarrierCatalog.fromRows(rows);
      setState(() {
        _revision = revision;
        carrierCatalog = catalog;
        carrierCatalogChanged();
      });
    } catch (_) {
      // A later revision or foreground poll retries this lookup.
    } finally {
      _loadingCatalog = false;
    }
  }

  void carrierCatalogChanged() {}

  @override
  void dispose() {
    CarrierConnections.saved.removeListener(_loadCatalog);
    LiveDataService.instance.removeListener(_onRevision);
    super.dispose();
  }
}
