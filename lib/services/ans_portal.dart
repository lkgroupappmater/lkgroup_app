import 'domestic_tracking_service.dart';

/// Only a single Anousith result can be reviewed. Never send the full page,
/// browser session, contacts, charges or login form to the LK server.
class AnsPortalInput {
  const AnsPortalInput._(this.number, this.text);
  final String number, text;
  Map<String, dynamic> get body => {'tracking_number': number, 'text': text};

  static final _bill = RegExp(r'(?:^|[^a-zA-Z0-9])(\d{13})(?![a-zA-Z0-9])');
  static final _stamp = RegExp(
    r'^(\d{1,2}[./-]\d{1,2}[./-]20\d{2}'
    r',?\s+\d{1,2}:\d{2}(?::\d{2})?)(?:\s+(.+))?$',
  );
  static final _branch = RegExp(r'^ສາຂາ [\u0E81-\u0ECF\u0EDC-\u0EDF() .-]{1,100}$');
  static const _heading = 'ລາຍລະອຽດສະຖານະ';
  // Never forward a free-form line after a timestamp. If the site adds a
  // new status, require review instead of displaying an older one as current.
  static const _statuses = {
    'ຢູ່ສາຂາຕົ້ນທາງ', 'ຮັບພັດສະດຸ', 'ຮັບພັດສະດຸແລ້ວ',
    'ກຳລັງຍ້າຍໄປສາຂາປາຍທາງ', 'ກຳລັງຈັດສົ່ງ',
    'ພັດສະດຸຮອດປາຍທາງແລ້ວ', 'ຢູ່ສາຂາປາຍທາງ',
    'ຈັດສົ່ງສຳເລັດ', 'ຈັດສົ່ງສຳເລັດແລ້ວ',
    'ພັດສະດຸຖືກຕີກັບສາຂາຕົ້ນທາງແລ້ວ',
  };

  factory AnsPortalInput.fromCopy(String entered, String copied) {
    if (copied.length > 32000) throw const DomesticTrackingException('ansLong');
    final number = entered.trim();
    final bills = _bill.allMatches(copied).map((m) => m.group(1)).toSet();
    if (!DomesticTrackingService.isAnsCandidate(number) ||
        bills.length != 1 || !bills.contains(number)) {
      throw const DomesticTrackingException('ansBadNumber');
    }

    final lines = copied.split(RegExp(r'[\r\n]+')).map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
        .where((s) => s.isNotEmpty).toList();
    final heading = lines.indexWhere((s) => s.startsWith(_heading));
    final start = heading >= 0 ? heading + 1 : lines.indexWhere(_stamp.hasMatch);
    if (start < 0) throw const DomesticTrackingException('ansNoHistory');

    // Branches are optional. Restrict them to the route block directly
    // between the result heading and the detailed bill / contact section.
    final branches = <String>[];
    final first = lines.indexWhere((s) => s.contains(number));
    for (var i = first + 1; i < start; i++) {
      final line = lines[i];
      if (line.startsWith('ເລກບິນ') || line.contains(number) ||
          line.contains(':') || line.contains('ໂທ') || line.contains('ເບີ')) break;
      if (_branch.hasMatch(line)) branches.add(line);
    }
    final history = <String>[];
    for (var i = start; i < lines.length; i++) {
      final match = _stamp.firstMatch(lines[i]);
      if (match == null) continue;
      final inline = match.group(2);
      final status = (inline ?? (i + 1 < lines.length ? lines[i + 1] : ''))
          .replaceAll('ໍາ', 'ຳ');
      if (!_statuses.contains(status)) throw const DomesticTrackingException('ansNoHistory');
      if (inline != null) {
        history.add([match.group(1)!, status].join(' '));
      } else {
        history.addAll([match.group(1)!, status]);
        i++;
      }
    }
    if (history.isEmpty) throw const DomesticTrackingException('ansNoHistory');
    return AnsPortalInput._(number, [
      number, if (branches.length == 2) ...branches, ...history,
    ].join('\n'));
  }
}

/// The review result is discarded after edits. Import the exact same
/// sanitized copy with the ID and version returned by the preview.
class AnsPortalPreview {
  final AnsPortalInput input;
  final String id, updatedAt, status, route;
  final List<Map> events;

  const AnsPortalPreview._(this.input, this.id, this.updatedAt, this.status,
      this.route, this.events);

  factory AnsPortalPreview(AnsPortalInput input, Map<String, dynamic> data) {
    final id = data['id'];
    final timestamp = data['updated_at'];
    final status = data['status'];
    final events = data['events'];
    if (data['tracking_number'] != input.number ||
        id is! String || id.isEmpty || timestamp is! String || timestamp.isEmpty ||
        status is! String || !DomesticTrackingService.statuses.contains(status)) {
      throw const DomesticTrackingException('REQUEST_FAILED');
    }
    if (events is! List || events.isEmpty || events.any((e) => e is! Map ||
        DateTime.tryParse('${e['occurred_at']}') == null ||
        !DomesticTrackingService.statuses.contains(e['status']))) {
      throw const DomesticTrackingException('ansNoHistory');
    }
    final route = [data['origin'], data['destination']].whereType<String>()
        .where((part) => part.trim().isNotEmpty).join(' → ');
    return AnsPortalPreview._(input, id, timestamp, status, route, events.cast<Map>());
  }

  Map<String, dynamic> confirm() => {
    ...input.body, 'id': id, 'updated_at': updatedAt, 'confirmed': true,
  };
}
