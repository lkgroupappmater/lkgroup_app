import '../services/shared_ui_text_service.dart';
import 'app_language.dart';
import 'waybill_intake_text.dart';

String connectionText(AppLanguage language, String key) {
  if (key == 'TOO_MANY_REQUESTS') key = 'RATE_LIMITED';
  if (key == 'OCR_FAILED') key = 'aiScanFailure';
  if (key == 'INVALID_BATCH') key = 'INVALID_SAMPLE';
  final values = connectionWords[key];
  if (values == null) return intakeText(language, key);
  return SharedUiTextService.instance.text(
    'carrierConnections.$key', language.code, values[language.index],
  );
}

const connectionWords = <String, List<String>>{
  'title': [
    "외부 업체 시스템 연결",
    "External carrier connections",
    "ເຊື່ອມຕໍ່ລະບົບບໍລິສັດພາຍນອກ",
  ],
  'guide': [
    "국내·국제 배송업체를 등록하면 송장 추가와 사진 인식 화면에서 선택할 수 있습니다.",
    "Add domestic and international carriers for manual and photo-based waybill entry.",
    "ເພີ່ມບໍລິສັດຂົນສົ່ງພາຍໃນ ແລະ ຕ່າງປະເທດ ເພື່ອເລືອກເມື່ອປ້ອນເລກ ຫຼື ສະແກນໃບສົ່ງ.",
  ],
  'add': [
    "업체 추가",
    "Add carrier",
    "ເພີ່ມບໍລິສັດ",
  ],
  'reload': [
    "목록 새로고침",
    "Refresh list",
    "ໂຫຼດລາຍການໃໝ່",
  ],
  'portal': [
    "아누씻 이력 가져오기",
    "Manual Anousith import",
    "ນຳເຂົ້າປະຫວັດ Anousith ດ້ວຍຕົນເອງ",
  ],
  'ansPortal': [
    "아누씻 로그인 · 이력 가져오기",
    "Anousith sign-in and history import",
    "ເຂົ້າສູ່ Anousith ແລະ ນຳເຂົ້າປະຫວັດ",
  ],
  'ansLogin': [
    "아누씻 공식 사이트 열기",
    "Open the Anousith website",
    "ເປີດເວັບໄຊ Anousith",
  ],
  'ansLoginHelp': [
    "아누씻에서 +85620 뒤의 전화번호 8자리와 비밀번호를 입력하세요. 다른 직원 계정으로 바꾸려면 아누씻에서 로그아웃하고 다시 로그인하세요. LK에는 비밀번호를 저장하지 않습니다.",
    "On Anousith, enter the 8 digits after +85620 and your password. To switch staff accounts, sign out on Anousith and sign in again. LK does not store the password.",
    "ຢູ່ເວັບໄຊ Anousith ໃຫ້ປ້ອນເບີໂທ 8 ຕົວຫຼັງ +85620 ແລະ ລະຫັດຜ່ານ. ຫາກຕ້ອງການປ່ຽນບັນຊີພະນັກງານ ໃຫ້ອອກຈາກລະບົບ Anousith ແລ້ວເຂົ້າໃໝ່. LK ບໍ່ເກັບລະຫັດຜ່ານ.",
  ],
  'ansOpenFailed': [
    "브라우저에서 app.anousith.express/login을 열어 주세요.",
    "Open app.anousith.express/login in your browser.",
    "ໃຫ້ເປີດ app.anousith.express/login ໃນບຣາວເຊີ.",
  ],
  'ansCopyHelp': [
    "아누씻 상단에서 LK에 등록된 송장을 검색하세요. 결과에서 송장번호와 날짜·시간이 있는 배송 이력만 복사해 아래에 붙여넣으세요. 이름·전화번호·요금·비밀번호는 제외하세요.",
    "Search for a waybill registered in LK at the top of Anousith. Paste only the waybill number and dated tracking events with times. Exclude names, phone numbers, charges and passwords.",
    "ຄົ້ນຫາເລກໃບສົ່ງທີ່ລົງທະບຽນໃນ LK ຢູ່ດ້ານເທິງຂອງ Anousith. ຄັດລອກແລະວາງສະເພາະເລກໃບສົ່ງ ແລະ ປະຫວັດທີ່ມີວັນທີແລະເວລາ. ບໍ່ໃຫ້ລວມຊື່, ເບີໂທ, ຄ່າບໍລິການ ຫຼື ລະຫັດຜ່ານ.",
  ],
  'ansNumber': [
    "LK에 등록한 송장번호 13자리",
    "13-digit waybill number in LK",
    "ເລກໃບສົ່ງ 13 ຕົວໃນ LK",
  ],
  'ansTimeline': [
    "복사한 송장번호와 배송 이력",
    "Copied number and tracking history",
    "ເລກໃບສົ່ງ ແລະ ປະຫວັດທີ່ຄັດລອກ",
  ],
  'ansPreview': [
    "미리보기",
    "Preview",
    "ເບິ່ງກ່ອນ",
  ],
  'ansConfirmHelp': [
    "송장번호와 배송 이력이 원본과 일치하고 개인정보가 없는지 확인하세요. 반영하면 LK 웹과 앱에서 조회할 수 있습니다.",
    "Check that the number and events match the original and contain no personal details. Confirmed events appear on the LK website and app.",
    "ກວດວ່າເລກໃບສົ່ງແລະປະຫວັດກົງກັບຕົ້ນສະບັບ ແລະ ບໍ່ມີຂໍ້ມູນສ່ວນຕົວ. ຫຼັງຢືນຢັນແລ້ວຈະເບິ່ງໄດ້ໃນເວັບ ແລະ ແອັບ LK.",
  ],
  'ansConfirm': [
    "확인 후 이력 반영",
    "Confirm and import",
    "ຢືນຢັນແລະນຳເຂົ້າ",
  ],
  'ansSaved': [
    "배송 이력을 반영했습니다. 새 이력은 다시 가져와 주세요.",
    "History imported. Repeat for future updates.",
    "ນຳເຂົ້າປະຫວັດແລ້ວ. ນຳເຂົ້າອີກຄັ້ງເມື່ອມີຂໍ້ມູນໃໝ່.",
  ],
  'ansBadNumber': [
    "입력한 번호와 복사한 송장번호가 같은지 확인하세요. 13자리 송장 한 건만 붙여넣으세요.",
    "Paste one 13-digit waybill. Its number must match the one you entered.",
    "ວາງພຽງໜຶ່ງເລກໃບສົ່ງ 13 ຕົວທີ່ກົງກັບເລກທີ່ປ້ອນ.",
  ],
  'ansLong': [
    "한 송장의 결과를 32,000자 이내로 붙여넣으세요.",
    "Paste up to 32,000 characters for one waybill.",
    "ວາງຂໍ້ມູນຂອງໃບສົ່ງດຽວ ບໍ່ເກີນ 32,000 ຕົວອັກສອນ.",
  ],
  'ansNoHistory': [
    "배송 이력을 읽지 못했습니다. 송장번호와 하단의 날짜·시간·배송 상태까지 복사하세요.",
    "No readable events. Include the waybill number and the dates, times and statuses below the summary.",
    "ອ່ານປະຫວັດບໍ່ໄດ້. ຄັດລອກເລກໃບສົ່ງ ແລະ ວັນທີ, ເວລາ ແລະ ສະຖານະທາງລຸ່ມ.",
  ],
  'ansNotFound': [
    "LK에 등록된 아누씻 송장을 찾지 못했습니다. 업체와 번호를 확인하세요.",
    "This Anousith waybill was not found in LK. Check the carrier and number.",
    "ບໍ່ພົບໃບສົ່ງ Anousith ໃນ LK. ກວດຊື່ບໍລິສັດ ແລະ ເລກໃບສົ່ງ.",
  ],
  'ansUnavailable': [
    "아누씻을 사용 중이고 별도 API 자동 조회가 꺼져 있을 때만 이력을 가져올 수 있습니다.",
    "Manual import is available when Anousith is active and automatic API tracking is off.",
    "ນຳເຂົ້າດ້ວຍຕົນເອງໄດ້ເມື່ອເປີດໃຊ້ Anousith ແລະ ປິດການຕິດຕາມອັດຕະໂນມັດຜ່ານ API.",
  ],
  'ansChanged': [
    "송장 정보가 변경되었습니다. 다시 미리보기 후 확인하세요.",
    "Waybill changed. Preview again before confirming.",
    "ຂໍ້ມູນໃບສົ່ງປ່ຽນແລ້ວ. ເບິ່ງກ່ອນອີກຄັ້ງແລ້ວຈຶ່ງຢືນຢັນ.",
  ],
  'automatic': [
    "자동 조회",
    "Automatic tracking",
    "ຕິດຕາມອັດຕະໂນມັດ",
  ],
  'connection_required': [
    "연동 필요",
    "Connection required",
    "ຕ້ອງເຊື່ອມຕໍ່",
  ],
  'verification_required': [
    "업체 인증 필요",
    "Carrier verification required",
    "ຕ້ອງຢືນຢັນກັບບໍລິສັດ",
  ],
  'disabled': [
    "사용 중지",
    "Inactive",
    "ປິດການໃຊ້ງານ",
  ],
  'builtin': [
    "기본 업체",
    "Built-in carrier",
    "ບໍລິສັດພື້ນຖານ",
  ],
  'active': [
    "송장 등록 시 업체 목록에 표시",
    "Show when adding waybills",
    "ສະແດງໃນລາຍການເມື່ອເພີ່ມໃບສົ່ງ",
  ],
  'code': [
    "업체 코드",
    "Carrier code",
    "ລະຫັດບໍລິສັດ",
  ],
  'name': [
    "업체명",
    "Carrier name",
    "ຊື່ບໍລິສັດ",
  ],
  'aliases': [
    "송장에 표시되는 다른 이름 (쉼표로 구분)",
    "Other names on waybills (comma-separated)",
    "ຊື່ອື່ນທີ່ພິມໃນໃບສົ່ງ (ແຍກດ້ວຍຈຸດຈ້ຳ)",
  ],
  'official': [
    "고객용 배송 조회 주소 (선택)",
    "Public tracking URL (optional)",
    "ລິ້ງຕິດຕາມສຳລັບລູກຄ້າ (ຖ້າມີ)",
  ],
  'officialHelp': [
    "HTTPS 주소의 송장번호 자리에 {tracking}을 넣으세요. 비워 두면 기본 업체는 기존 링크를 유지합니다.",
    "Use {tracking} in place of the number in an HTTPS URL. Leave blank to keep a built-in link.",
    "ໃສ່ {tracking} ແທນເລກໃບສົ່ງໃນລິ້ງ HTTPS. ປ່ອຍຫວ່າງເພື່ອໃຊ້ລິ້ງເດີມຂອງບໍລິສັດພື້ນຖານ.",
  ],
  'samples': [
    "송장 인식 샘플",
    "Waybill recognition samples",
    "ຕົວຢ່າງໃບສົ່ງສຳລັບການຈຳແນກ",
  ],
  'sampleHelp': [
    "같은 형식의 서로 다른 번호를 2개 이상 등록하세요. 바코드 읽기는 LK 서버에서 Code 128 번호만 확인합니다.",
    "Add at least two distinct numbers per format. The barcode option reads Code 128 numbers on the LK server.",
    "ເພີ່ມຢ່າງໜ້ອຍ 2 ເລກທີ່ຕ່າງກັນຕໍ່ຮູບແບບ. ຕົວເລືອກອ່ານບາໂຄດຈະອ່ານເລກ Code 128 ໃນເຊີບເວີ LK.",
  ],
  'aiScan': [
    "AI로 번호와 업체명 읽기",
    "Read number and carrier with AI",
    "ອ່ານເລກ ແລະ ຊື່ຂົນສົ່ງດ້ວຍ AI",
  ],
  'aiNotice': [
    "AI 읽기를 선택할 때만 샘플 사진 전체가 OpenAI API로 전송됩니다. 사진을 선택하기 전에 이름·전화번호·주소 등 개인정보를 가리거나 잘라내세요.",
    "Only the AI option sends the full sample photo to the OpenAI API. Before selecting photos, mask or crop out personal details such as names, phone numbers and addresses.",
    "ຮູບຕົວຢ່າງທັງຮູບຈະຖືກສົ່ງໄປ OpenAI API ເມື່ອເລືອກອ່ານດ້ວຍ AI ເທົ່ານັ້ນ. ກ່ອນເລືອກຮູບ ໃຫ້ປິດບັງ ຫຼື ຕັດຂໍ້ມູນສ່ວນຕົວ ເຊັ່ນ ຊື່, ເບີໂທ ແລະ ທີ່ຢູ່ອອກ.",
  ],
  'aiScanFailure': [
    "AI가 송장번호를 확인하지 못했습니다. 원본을 확인하고 직접 입력하세요.",
    "AI could not confirm a waybill number. Check the label and enter it manually.",
    "AI ຢືນຢັນເລກໃບສົ່ງບໍ່ໄດ້. ກວດຕົ້ນສະບັບ ແລະ ປ້ອນເອງ.",
  ],
  'scan': [
    "사진에서 바코드 읽기",
    "Read barcodes from photos",
    "ອ່ານບາໂຄດຈາກຮູບ",
  ],
  'manual': [
    "직접 입력",
    "Enter manually",
    "ປ້ອນເອງ",
  ],
  'brand': [
    "송장에 인쇄된 업체명 (선택)",
    "Printed carrier name (optional)",
    "ປ້ອນຊື່ຂົນສົ່ງໃນໃບສົ່ງ (ຖ້າມີ)",
  ],
  'verified': [
    "송장번호와 업체명을 원본과 대조했습니다.",
    "I checked each number and carrier name against the original label.",
    "ຂ້ອຍໄດ້ກວດເລກ ແລະ ຊື່ກັບໃບສົ່ງຕົ້ນສະບັບແລ້ວ.",
  ],
  'review': [
    "샘플의 번호와 업체명을 확인한 후 저장하세요.",
    "Check all sample numbers and carrier names before saving.",
    "ກວດເລກ ແລະ ຊື່ຂົນສົ່ງຂອງທຸກຕົວຢ່າງກ່ອນບັນທຶກ.",
  ],
  'scanFailure': [
    "Code 128 바코드를 읽지 못했습니다. 번호를 직접 입력하거나 더 선명한 사진으로 다시 시도하세요.",
    "No readable Code 128 barcode. Enter the number manually or try a clearer photo.",
    "ອ່ານບາໂຄດ Code 128 ບໍ່ໄດ້. ປ້ອນເລກເອງ ຫຼື ລອງໃຊ້ຮູບທີ່ຊັດເຈນກວ່າ.",
  ],
  'patterns': [
    "저장된 번호 형식",
    "Saved number formats",
    "ຮູບແບບເລກທີ່ບັນທຶກແລ້ວ",
  ],
  'api': [
    "배송 조회 API 설정",
    "Tracking API settings",
    "ຕັ້ງຄ່າ API ຕິດຕາມ",
  ],
  'enabled': [
    "이 업체의 별도 API를 자동 조회에 사용",
    "Use this custom API for automatic tracking",
    "ໃຊ້ API ນີ້ເພື່ອຕິດຕາມອັດຕະໂນມັດ",
  ],
  'apiHelp': [
    "업체가 제공한 API 문서에 맞춰 입력하세요. 먼저 자동 조회를 끄고 저장한 뒤 연결을 테스트할 수 있습니다.",
    "Follow the carrier API documentation. You can save with automatic tracking off and test before enabling it.",
    "ຕັ້ງຄ່າຕາມເອກະສານ API ຂອງບໍລິສັດ. ສາມາດບັນທຶກໂດຍປິດການຕິດຕາມອັດຕະໂນມັດ ແລ້ວທົດສອບກ່ອນເປີດ.",
  ],
  'method': [
    "요청 방식",
    "Request method",
    "ວິທີຮ້ອງຂໍ",
  ],
  'endpoint': [
    "API 주소",
    "API endpoint",
    "ທີ່ຢູ່ API",
  ],
  'number_field': [
    "송장번호 요청 필드",
    "Tracking number field",
    "ຊ່ອງເລກໃບສົ່ງ",
  ],
  'fieldHelp': [
    "주소에 {tracking}이 없으면 GET 쿼리 또는 POST JSON에 이 필드로 번호를 전송합니다.",
    "Without {tracking} in the URL, this field sends the number in the GET query or POST JSON.",
    "ຖ້າລິ້ງບໍ່ມີ {tracking} ລະບົບຈະສົ່ງເລກຜ່ານຊ່ອງນີ້ໃນ GET ຫຼື POST JSON.",
  ],
  'auth': [
    "인증 방식",
    "Authentication",
    "ວິທີຢືນຢັນ",
  ],
  'none': [
    "없음",
    "None",
    "ບໍ່ມີ",
  ],
  'header': [
    "인증 헤더 이름",
    "Authentication header",
    "ຊື່ຫົວຂໍ້ຢືນຢັນ",
  ],
  'key': [
    "API 키",
    "API key",
    "ລະຫັດ API",
  ],
  'keepKey': [
    "키가 등록되어 있습니다. 주소와 인증 설정이 같으면 빈칸으로 유지하세요.",
    "A key is stored. Leave blank if the endpoint and authentication are unchanged.",
    "ມີລະຫັດແລ້ວ. ປ່ອຍຫວ່າງຖ້າທີ່ຢູ່ ແລະ ວິທີຢືນຢັນບໍ່ປ່ຽນ.",
  ],
  'keyHelp': [
    "키는 전용 입력란에만 입력하세요. 주소에 넣지 마세요.",
    "Use the key field only. Keep secrets out of URLs.",
    "ປ້ອນລະຫັດໃນຊ່ອງລະຫັດເທົ່ານັ້ນ. ຢ່າໃສ່ໃນລິ້ງ.",
  ],
  'clearKey': [
    "저장한 키 삭제",
    "Remove stored key",
    "ລຶບລະຫັດທີ່ບັນທຶກ",
  ],
  'mapping': [
    "응답 필드 연결",
    "Map response fields",
    "ຈັບຄູ່ຊ່ອງຂໍ້ມູນຕອບກັບ",
  ],
  'mappingHelp': [
    "중첩 필드는 점으로 구분합니다. 예를 들어 data.events를 이력 경로로 지정하면 이력의 날짜·설명·위치·상태는 각 항목을 기준으로 입력합니다.",
    "Use dots for nested paths. For example, if events are at data.events, map the time, description, location and status within each event.",
    "ໃຊ້ຈຸດຄັ່ນຊ່ອງຊ້ອນ. ຖ້າປະຫວັດຢູ່ data.events ໃຫ້ລະບຸເວລາ, ລາຍລະອຽດ, ສະຖານທີ່ ແລະ ສະຖານະໃນແຕ່ລະລາຍການ.",
  ],
  'number_path': [
    "송장번호",
    "Tracking number",
    "ເລກໃບສົ່ງ",
  ],
  'status_path': [
    "현재 상태",
    "Current status",
    "ສະຖານະປັດຈຸບັນ",
  ],
  'events_path': [
    "이력 목록",
    "Events list",
    "ລາຍການປະຫວັດ",
  ],
  'date_path': [
    "이력 날짜·시간",
    "Event time",
    "ເວລາ",
  ],
  'description_path': [
    "이력 설명",
    "Event description",
    "ລາຍລະອຽດ",
  ],
  'location_path': [
    "이력 위치",
    "Event location",
    "ສະຖານທີ່",
  ],
  'event_status_path': [
    "이력 상태",
    "Event status",
    "ສະຖານະໃນປະຫວັດ",
  ],
  'origin_path': [
    "출발지",
    "Origin",
    "ຕົ້ນທາງ",
  ],
  'destination_path': [
    "도착지",
    "Destination",
    "ປາຍທາງ",
  ],
  'statusAdd': [
    "상태 연결 추가",
    "Add status mapping",
    "ເພີ່ມການຈັບຄູ່ສະຖານະ",
  ],
  'statusFrom': [
    "업체 상태 코드",
    "Carrier status code",
    "ລະຫັດສະຖານະບໍລິສັດ",
  ],
  'statusTo': [
    "LK 배송 상태",
    "LK delivery status",
    "ສະຖານະຂົນສົ່ງ LK",
  ],
  'test': [
    "연결 테스트",
    "Test connection",
    "ທົດສອບການເຊື່ອມຕໍ່",
  ],
  'testHelp': [
    "저장된 설정으로 업체에 해당 송장번호를 조회합니다. 화물이나 배송 이력은 저장되지 않습니다.",
    "Queries the carrier with your saved settings. No parcels or events are saved.",
    "ສອບຖາມບໍລິສັດດ້ວຍຄ່າທີ່ບັນທຶກແລ້ວ. ບໍ່ບັນທຶກສິນຄ້າ ຫຼື ປະຫວັດ.",
  ],
  'tested': [
    "조회 성공 · 이력 {n}건",
    "Connected · {n} events",
    "ເຊື່ອມຕໍ່ແລ້ວ · ປະຫວັດ {n} ລາຍການ",
  ],
  'saveFirst': [
    "설정을 저장한 뒤 테스트하세요.",
    "Save settings before testing.",
    "ບັນທຶກກ່ອນທົດສອບ.",
  ],
  'discard': [
    "저장하지 않은 수정을 취소하시겠습니까?",
    "Discard unsaved changes?",
    "ຍົກເລີກການແກ້ໄຂທີ່ຍັງບໍ່ໄດ້ບັນທຶກບໍ?",
  ],
  'save': [
    "업체 설정 저장",
    "Save carrier settings",
    "ບັນທຶກການຕັ້ງຄ່າ",
  ],
  'saved': [
    "저장했습니다. 변경한 업체 정보가 송장 추가 화면에 반영됩니다.",
    "Saved. The carrier list will update when adding waybills.",
    "ບັນທຶກແລ້ວ. ລາຍການບໍລິສັດຈະອັບເດດເມື່ອເພີ່ມໃບສົ່ງ.",
  ],
  'fallback': [
    "업체 목록을 갱신하지 못했습니다. 기존 목록을 사용합니다.",
    "Could not refresh carriers. Using the previous list.",
    "ໂຫຼດບໍລິສັດບໍ່ໄດ້. ໃຊ້ລາຍການເດີມ.",
  ],
  'INVALID_CARRIER': [
    "영문자로 시작하는 2~24자 코드를 입력하세요. 영문, 숫자, 밑줄만 사용할 수 있습니다. 저장 후 변경할 수 없습니다.",
    "Use 2–24 letters, digits or underscores, starting with a letter. Codes are permanent.",
    "ໃຊ້ຕົວອັກສອນອັງກິດ, ເລກ ຫຼື _ ຈຳນວນ 2–24 ຕົວ ໂດຍເລີ່ມດ້ວຍຕົວອັກສອນ. ປ່ຽນບໍ່ໄດ້ຫຼັງບັນທຶກ.",
  ],
  'INVALID_NAME': [
    "업체명은 1~80자로 입력하세요.",
    "Enter a name of 1–80 characters.",
    "ປ້ອນຊື່ 1–80 ຕົວອັກສອນ.",
  ],
  'INVALID_ALIAS': [
    "다른 이름은 각 60자 이내로 최대 12개까지 입력하세요.",
    "Enter up to 12 other names of up to 60 characters each.",
    "ປ້ອນຊື່ອື່ນໄດ້ 12 ຊື່, ບໍ່ເກີນ 60 ຕົວຕໍ່ຊື່.",
  ],
  'INVALID_URL': [
    "로그인 정보가 없는 공개 HTTPS 주소를 확인하세요.",
    "Check the public HTTPS URL. Do not include credentials.",
    "ກວດລິ້ງ HTTPS ສາທາລະນະ. ບໍ່ໃສ່ຂໍ້ມູນເຂົ້າລະບົບ.",
  ],
  'INVALID_CONFIG': [
    "API 주소, 요청 방식과 응답 필드를 확인하세요.",
    "Check the API endpoint, method and response fields.",
    "ກວດທີ່ຢູ່ API, ວິທີຮ້ອງຂໍ ແລະ ຊ່ອງຕອບກັບ.",
  ],
  'INVALID_STATUS_MAP': [
    "중복되거나 비어 있는 업체 상태 코드를 확인하세요.",
    "Check for empty or duplicate carrier status codes.",
    "ກວດລະຫັດສະຖານະທີ່ຊ້ຳ ຫຼື ຫວ່າງ.",
  ],
  'INVALID_SAMPLE': [
    "송장번호는 영문·숫자·하이픈 6~40자로 입력하세요. 샘플은 최대 40개입니다.",
    "Use 6–40 letters, digits or hyphens. Maximum 40 samples.",
    "ໃຊ້ຕົວອັກສອນອັງກິດ, ເລກ ຫຼື ຂີດຕໍ່ 6–40 ຕົວ. ສູງສຸດ 40 ຕົວຢ່າງ.",
  ],
  'DUPLICATE_SAMPLE': [
    "중복된 송장번호를 삭제하세요.",
    "Remove duplicate sample numbers.",
    "ລຶບເລກຕົວຢ່າງທີ່ຊ້ຳ.",
  ],
  'RECORD_CHANGED': [
    "다른 관리자가 설정을 수정했습니다. 목록을 새로고침한 뒤 다시 확인하세요.",
    "Another administrator changed these settings. Refresh and review again.",
    "ຜູ້ດູແລອື່ນແກ້ໄຂແລ້ວ. ໂຫຼດລາຍການໃໝ່ແລ້ວກວດອີກຄັ້ງ.",
  ],
  'API_KEY_REQUIRED': [
    "API 키를 다시 입력하거나 저장한 키를 삭제하세요.",
    "Enter the API key again or remove the stored key.",
    "ປ້ອນລະຫັດ API ອີກຄັ້ງ ຫຼື ລຶບລະຫັດເດີມ.",
  ],
  'AUTH_REQUIRED': [
    "업체 API 인증 정보를 확인하세요.",
    "Check the carrier API credentials.",
    "ກວດຂໍ້ມູນຢືນຢັນ API ຂອງບໍລິສັດ.",
  ],
  'CONNECTION_REQUIRED': [
    "업체 API 연결 설정을 먼저 저장하세요.",
    "Save a carrier API connection first.",
    "ບັນທຶກການເຊື່ອມຕໍ່ API ກ່ອນ.",
  ],
  'NO_EVENTS': [
    "해당 송장의 이력이 없습니다. 번호와 응답 필드를 확인하세요.",
    "No events found. Check the number and response fields.",
    "ບໍ່ພົບປະຫວັດ. ກວດເລກ ແລະ ຊ່ອງຕອບກັບ.",
  ],
  'CARRIER_FORMAT_CHANGED': [
    "업체 응답 형식과 필드 경로를 확인하세요.",
    "Check the carrier response and field paths.",
    "ກວດຮູບແບບຕອບກັບ ແລະ ຊ່ອງຂໍ້ມູນ.",
  ],
  'CARRIER_UNAVAILABLE': [
    "업체에 연결하지 못했습니다. 잠시 후 다시 시도하세요.",
    "Carrier unavailable. Retry shortly.",
    "ເຊື່ອມຕໍ່ບໍ່ໄດ້. ລອງໃໝ່ພາຍຫຼັງ.",
  ],
  'RATE_LIMITED': [
    "요청이 많습니다. 잠시 후 다시 시도하세요.",
    "Too many requests. Try again later.",
    "ມີຄຳຮ້ອງຫຼາຍ. ລອງໃໝ່ພາຍຫຼັງ.",
  ],
  'FORBIDDEN': [
    "총괄 관리자 권한이 필요합니다.",
    "Administrator access is required.",
    "ຕ້ອງມີສິດຜູ້ບໍລິຫານ.",
  ],
  'FILE_TOO_LARGE': [
    "사진은 장당 5MB 이하로 선택하세요. 전송 전 3MB 이내로 압축합니다.",
    "Choose images up to 5 MB each. They are compressed to 3 MB or less for scanning.",
    "ເລືອກຮູບບໍ່ເກີນ 5 MB ຕໍ່ຮູບ. ລະບົບຈະບີບອັດບໍ່ເກີນ 3 MB ກ່ອນສົ່ງ.",
  ],
  'sampleGuide': [
    "번호만 있는 송장은 앞 3자리와 전체 길이가 같은 10자리 이상을 사용하세요. 문자가 섞인 번호는 영문 2자와 숫자 4개 이상이 필요합니다.",
    "For numeric labels, use at least 10 digits with matching first three digits and length. Other formats need at least two letters and four digits.",
    "ເລກລ້ວນຕ້ອງມີ 10 ຫຼັກຂຶ້ນໄປ ໂດຍ 3 ຫຼັກທຳອິດ ແລະ ຄວາມຍາວຄືກັນ. ຮູບແບບອື່ນຕ້ອງມີຢ່າງໜ້ອຍ 2 ຕົວອັກສອນ ແລະ 4 ຕົວເລກ.",
  ],
  'headerHelp': [
    "X-로 시작하는 이름, apikey, api-key 또는 token",
    "Start with X- or use apikey, api-key or token",
    "ຂຶ້ນຕົ້ນດ້ວຍ X- ຫຼືໃຊ້ apikey, api-key ຫຼື token",
  ],
  'INVALID_API_KEY': [
    "API 키의 형식을 확인하세요.",
    "Check the format of your API key.",
    "ກວດສອບຮູບແບບລະຫັດ API.",
  ],
  'NOT_FOUND': [
    "업체에서 결과를 찾지 못했습니다. 송장번호와 설정을 확인하세요.",
    "The carrier returned no match. Check the number and settings.",
    "ບໍ່ພົບຜົນ. ກວດສອບເລກໃບສົ່ງ ແລະ ການຕັ້ງຄ່າ.",
  ],
  'codeHelp': [
    "저장 후에는 업체 코드를 변경할 수 없습니다.",
    "You cannot change the code after saving.",
    "ບໍ່ສາມາດປ່ຽນລະຫັດຫຼັງບັນທຶກ.",
  ],
  'remove': [
    "삭제",
    "Remove",
    "ລຶບ",
  ],
  'close': [
    "닫기",
    "Close",
    "ປິດ",
  ],
  'photo': [
    "샘플 사진",
    "Sample photo",
    "ຮູບຕົວຢ່າງ",
  ],
  'changedCode': [
    "업체 코드가 이미 사용 중입니다.",
    "This carrier code is in use.",
    "ລະຫັດນີ້ໃຊ້ແລ້ວ.",
  ],
};
