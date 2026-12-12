// Only complete recipient details already visible in a result can group rows.
(String, String)? cargoResultRecipientKey(Object? rawName, Object? rawPhone) {
  final name = (rawName ?? '').toString().trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    '',
  );
  final phone = (rawPhone ?? '').toString().trim();
  if (name.isEmpty ||
      const {'-', 'unknown', '수취인불명', '수령인불명'}.contains(name) ||
      RegExp(r'[?*•●…＊？]').hasMatch(name) ||
      !RegExp(r'^[+0-9][0-9(). +\-]*$').hasMatch(phone)) {
    return null;
  }
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  // Same international prefixes and lengths as lk_registry_phone in the DB.
  final international = RegExp(r'^(?:00)?(?:856(\d{8,10})|82(\d{8,11}))$')
      .firstMatch(digits);
  final local = international == null
      ? digits
      : '0${international.group(1) ?? international.group(2)}';
  if (local.length < 8 || local.length > 15) return null;
  return (name, local);
}

// Some routes use alphanumeric voyage codes; only decimal voyage numbers
// can safely be compared without their leading zeros.
String cargoResultVoyageKey(Object? value) {
  final voyage = '${value ?? ''}'.trim();
  return RegExp(r'^\d+$').hasMatch(voyage)
      ? voyage.replaceFirst(RegExp(r'^0+(?=\d)'), '')
      : voyage;
}
