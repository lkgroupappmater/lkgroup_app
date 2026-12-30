import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;

import 'carrier_connections.dart';
import 'domestic_tracking_service.dart';
import 'waybill_intake_service.dart';

/// These keys are the complete list of editable text fields in a saved API.
/// A secret is always sent separately from config and never read from it.
const carrierApiFields = {
  'endpoint': '',
  'number_field': 'tracking_number',
  'header': 'X-API-Key',
  'number_path': 'tracking_number',
  'status_path': 'status',
  'events_path': 'events',
  'date_path': 'date',
  'description_path': 'description',
  'location_path': 'location',
  'event_status_path': 'status',
  'origin_path': 'origin',
  'destination_path': 'destination',
};

class CarrierConnectionForm {
  CarrierConnectionForm.fromRow(Map<String, dynamic> row)
      : version = row['version'] as int? ?? 0,
        code = row['code'] as String? ?? '',
        name = row['name'] as String? ?? '',
        active = row['active'] != false,
        official = row['official_url'] as String? ?? '',
        aliases = (row['aliases'] as List? ?? []).join(', '),
        hasKey = row['has_key'] == true {
    final config = row['config'] as Map? ?? {};
    enabled = config['enabled'] == true;
    method = config['method'] as String? ?? 'GET';
    auth = config['auth'] as String? ?? 'none';
    for (final entry in carrierApiFields.entries) {
      fields[entry.key] = config[entry.key] as String? ?? entry.value;
    }
    for (final entry in (config['status_map'] as Map? ?? {}).entries) {
      mappings.add({'source': '${entry.key}', 'target': '${entry.value}'});
    }
    for (final sample in row['samples'] as List? ?? []) {
      samples.add({
        'number': '${sample['number'] ?? ''}',
        'brand': '${sample['brand'] ?? ''}',
      });
    }
  }

  final int version;
  final bool hasKey;
  String code, name, official, aliases;
  bool active;
  late bool enabled;
  late String method, auth;
  bool clearKey = false;
  final fields = <String, String>{};
  final samples = <Map<String, String>>[];
  final mappings = <Map<String, String>>[];

  String get normalizedCode => code.trim().toUpperCase();

  Map<String, dynamic> payload({String key = ''}) {
    if (!CarrierCatalog.codeFormat.hasMatch(normalizedCode)) {
      throw const DomesticTrackingException('INVALID_CARRIER');
    }
    if (name.trim().isEmpty || name.trim().length > 80) {
      throw const DomesticTrackingException('INVALID_NAME');
    }
    final names = aliases.split(RegExp(r'[,\n]')).map((s) => s.trim())
        .where((s) => s.isNotEmpty).toList();
    if (names.length > 12 || names.any((s) => s.length > 60)) {
      throw const DomesticTrackingException('INVALID_ALIAS');
    }
    if (samples.length > 40) throw const DomesticTrackingException('INVALID_SAMPLE');
    final numbers = <String>{};
    final confirmed = <Map<String, String>>[];
    for (final sample in samples) {
      final number = normalizedTracking(sample['number'] ?? '');
      final brand = (sample['brand'] ?? '').trim();
      if (!CarrierCatalog.validSample(number) || brand.length > 60) {
        throw const DomesticTrackingException('INVALID_SAMPLE');
      }
      if (!numbers.add(number)) {
        throw const DomesticTrackingException('DUPLICATE_SAMPLE');
      }
      confirmed.add({'number': number, 'brand': brand});
    }
    final statuses = <String, String>{};
    for (final mapping in mappings) {
      final source = (mapping['source'] ?? '').trim();
      final target = mapping['target'] ?? '';
      if (source.isEmpty || source.length > 80 || statuses.containsKey(source) ||
          !DomesticTrackingService.statuses.contains(target) || statuses.length >= 100) {
        throw const DomesticTrackingException('INVALID_STATUS_MAP');
      }
      statuses[source] = target;
    }
    if (enabled && fields['endpoint']!.trim().isEmpty) {
      throw const DomesticTrackingException('INVALID_URL');
    }
    final useKey = auth != 'none' && !clearKey;
    if (auth != 'none' && enabled && (clearKey || (key.isEmpty && !hasKey))) {
      throw const DomesticTrackingException('API_KEY_REQUIRED');
    }
    if (useKey && key.isNotEmpty && !RegExp(r'^[!-~]{1,1024}$').hasMatch(key)) {
      throw const DomesticTrackingException('INVALID_API_KEY');
    }
    return {
      'code': normalizedCode,
      'name': name.trim(),
      'version': version,
      'active': active,
      'official_url': official.trim(),
      'aliases': names,
      'samples': confirmed,
      'config': {
        for (final k in carrierApiFields.keys) k: fields[k]!.trim(),
        'enabled': enabled,
        'method': method,
        'auth': auth,
        'status_map': statuses,
      },
      if (useKey && key.isNotEmpty) 'api_key': key,
      if (clearKey && hasKey) 'clear_key': true,
    };
  }
}

/// Strip photo metadata, apply EXIF orientation and downsize off the UI isolate.
Uint8List prepareCarrierSample(Uint8List bytes) {
  if (bytes.length > 5 * 1024 * 1024) {
    throw const DomesticTrackingException('FILE_TOO_LARGE');
  }
  final source = image.decodeImage(bytes, frame: 0);
  if (source == null) throw const DomesticTrackingException('INVALID_IMAGE');
  var photo = image.bakeOrientation(source);
  if (photo.width > 2000 || photo.height > 2000) {
    photo = photo.width >= photo.height
        ? image.copyResize(photo, width: 2000)
        : image.copyResize(photo, height: 2000);
  }
  final clean = image.Image(width: photo.width, height: photo.height);
  image.fill(clean, color: image.ColorRgb8(255, 255, 255));
  image.compositeImage(clean, photo);
  for (final quality in [90, 76, 60]) {
    final encoded = image.encodeJpg(clean, quality: quality);
    if (encoded.length <= 3 * 1024 * 1024) return encoded;
  }
  throw const DomesticTrackingException('FILE_TOO_LARGE');
}

enum CarrierSampleMode { barcode, ai }

String _sampleBrand(Object? candidate) {
  if (candidate is! String) return '';
  final text = candidate.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.length > 60 ||
      !RegExp(r'\p{L}', unicode: true).hasMatch(text) ||
      RegExp(r"[0-9]{5}|[^\p{L}\p{M}\p{N}&.'() +\-]", unicode: true).hasMatch(text)) {
    return '';
  }
  return text;
}

/// One signed call per selected sample. Barcode-only reads never switch to AI.
Future<List<Map<String, String>>> submitCarrierSample(
  Uint8List bytes, String code, CarrierSampleMode mode, {
  Future<Map<String, dynamic>> Function(String, Map<String, dynamic>) request =
      CarrierConnections.waybills,
}) async {
  final ai = mode == CarrierSampleMode.ai;
  final response = await request(ai ? 'sample_ocr' : 'sample_scan', {
    'carrier': code,
    'mime_type': 'image/jpeg',
    'image_base64': base64Encode(bytes),
  });
  final candidates = <Map<String, String>>[];
  final seen = <String>{};
  for (final row in (response['samples'] as List? ?? []).whereType<Map>()) {
    if (row['number'] is! String) continue;
    final number = normalizedTracking(row['number'] as String);
    if (!CarrierCatalog.validSample(number) || !seen.add(number)) continue;
    candidates.add({'number': number, 'brand': ai ? _sampleBrand(row['brand']) : ''});
    if (candidates.length == 40) break;
  }
  return candidates;
}

Future<List<Map<String, String>>> scanCarrierSample(
  IntakeFile file, String code, String owner, CarrierSampleMode mode, {
  required bool Function() cancelled,
}) async {
  final bytes = await compute(prepareCarrierSample, await file.readBytes());
  if (cancelled()) return [];
  if (owner != DomesticTrackingService.currentUserId) {
    throw const DomesticTrackingException('LOGIN_REQUIRED');
  }
  return submitCarrierSample(bytes, code, mode);
}
