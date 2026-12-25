import 'app_language.dart';
import 'domestic_tracking_text.dart';

const intakeWords = <String, List<String>> {
  "ansNumberHelp": ["Anousith: 바코드 아래 | 오른쪽 전체 13자리 번호를 사용합니다. 앞쪽 관리번호와 하단 큰 6자리 숫자는 제외합니다.", "Anousith: use the full 13-digit number right of | below the barcode. Exclude the left account number and large six-digit suffix.", "Anousith: ໃຊ້ເລກເຕັມ 13 ຫຼັກດ້ານຂວາຂອງ | ໃຕ້ບາໂຄດ. ບໍ່ໃຊ້ເລກບັນຊີດ້ານຊ້າຍ ຫຼື 6 ຫຼັກດ້ານລຸ່ມ."],
  "ANS_TRACKING_REQUIRED": ["Anousith 송장번호를 다시 확인해 주세요. 바코드 아래 | 오른쪽 전체 13자리 번호가 필요합니다.", "Check the Anousith waybill: enter the full 13-digit number right of | below the barcode.", "ກວດເລກ Anousith: ໃຊ້ເລກເຕັມ 13 ຫຼັກດ້ານຂວາຂອງ | ໃຕ້ບາໂຄດ."],

  "addReferencePhotos": ["화물·참고 사진 추가", "Add cargo / reference photos", "ເພີ່ມຮູບສິນຄ້າ / ຮູບປະກອບ"],
  "referencePhotoChoice": ["화물·참고 사진 (번호 입력 없음)", "Cargo / reference photo (no number required)", "ຮູບສິນຄ້າ / ຮູບປະກອບ (ບໍ່ຕ້ອງລະບຸເລກ)"],
  "mixedPhotoHelp": ["일반 화물 사진은 아래에서 화물·참고 사진으로 선택하세요. 송장번호·배송업체 입력 없이 같은 명세서에 저장됩니다.", "Mark ordinary cargo images as reference photos below. They are saved with the selected statement without tracking or carrier details.", "ເລືອກຮູບສິນຄ້າເປັນຮູບປະກອບ. ບັນທຶກກັບໃບລາຍການທີ່ເລືອກ ໂດຍບໍ່ຕ້ອງລະບຸເລກ ຫຼື ບໍລິສັດ."],
  "attachPhotoHelp": ["현재 배송 건에 사진만 추가합니다. 송장번호·수령인 등 추가 입력은 필요 없습니다.", "Add photos to this delivery. No tracking number or recipient details are required.", "ເພີ່ມສະເພາະຮູບໃສ່ລາຍການຈັດສົ່ງນີ້. ບໍ່ຕ້ອງລະບຸເລກ ຫຼື ຂໍ້ມູນຜູ້ຮັບ."],

  "autoMerge": ["중복 ID 자동 통합", "Automatic duplicate ID merge", "ລວມ ID ຊ້ຳອັດຕະໂນມັດ"],
  "autoMergeHelp": ["같은 연락처에 이름이 /로 하나 추가되거나, 같은 이름에 연락처가 하나 추가된 고객을 묶습니다. 체크를 풀면 해당 ID는 유지됩니다.", "Groups equal contacts with one additional slash-separated name, or equal names with one additional phone. Uncheck any ID to keep it separate.", "ຈັດກຸ່ມຊື່ທີ່ເພີ່ມຜ່ານ / ເມື່ອເບີຄືກັນ ຫຼື ຊື່ຄືກັນທີ່ເພີ່ມເບີໜຶ່ງ. ຍົກເລີກເຄື່ອງໝາຍເພື່ອແຍກ ID."],
  "deliveryMergeReminder": ["지방배송·수령인·선결제 등으로 구분한 고객은 통합하지 마세요. 배송 정보가 있는 그룹은 직접 선택해 주세요. 지정된 별도 ID는 함께 통합할 수 없습니다.", "Keep customers separate when provincial delivery, recipients or prepayment differ. Groups with delivery information require manual selection. Protected identities cannot be merged together.", "ຢ່າລວມລູກຄ້າທີ່ແຍກຕາມການສົ່ງ, ຜູ້ຮັບ ຫຼື ການຈ່າຍລ່ວງໜ້າ. ເລືອກກຸ່ມທີ່ມີຂໍ້ມູນສົ່ງດ້ວຍຕົນເອງ. ID ທີ່ປ້ອງກັນຈະລວມກັນບໍ່ໄດ້."],
  "autoPreview": ["선택 내용 미리보기", "Preview selection", "ເບິ່ງການເລືອກລ່ວງໜ້າ"],
  "autoReviewConfirm": ["배송 구분과 제외할 ID를 확인했습니다. 선택된 고객만 가장 작은 ID로 통합합니다.", "I checked delivery distinctions and excluded IDs. Merge selected customers into their lowest ID.", "ກວດການແຍກຈັດສົ່ງ ແລະ ID ທີ່ຍົກເວັ້ນແລ້ວ. ລວມສະເພາະທີ່ເລືອກເຂົ້າ ID ນ້ອຍສຸດ."],
  "autoCommit": ["확인한 ID 통합 실행", "Merge reviewed IDs", "ລວມ ID ທີ່ກວດແລ້ວ"],
  "autoBack": ["선택 변경", "Change selection", "ປ່ຽນການເລືອກ"],
  "autoExcluded": ["조건에 맞는 짝이 없어 유지되는 ID 수", "Selected IDs kept separate because no matching partner remains", "ຈຳນວນ ID ທີ່ແຍກເພາະບໍ່ມີຄູ່ກົງ"],
  "protectedIdentity": ["별도 ID 유지 대상", "Protected separate identity", "ID ທີ່ຕ້ອງແຍກ"],
  "noDeliveryInfo": ["등록된 배송 구분 없음 · 통합 전 확인 필요", "No saved delivery distinction; verify before merging", "ບໍ່ມີຂໍ້ມູນແຍກການສົ່ງ; ກວດກ່ອນລວມ"],
  "LOWEST_CUSTOMER_ID_REQUIRED": ["가장 작은 고객 ID를 남길 ID로 선택해 주세요.", "Choose the lowest customer ID to retain.", "ເລືອກເກັບ ID ນ້ອຍສຸດ."],
  "SEPARATE_CUSTOMER_IDS": ["별도 유지하도록 지정된 고객입니다. 서로 다른 이름의 ID는 체크를 풀고 따로 처리해 주세요.", "These identities must remain separate. Uncheck the different identity and review each separately.", "ID ເຫຼົ່ານີ້ຕ້ອງແຍກ. ຍົກເລີກເຄື່ອງໝາຍຊື່ທີ່ຕ່າງ ແລະ ກວດແຍກ."],
  "COMBINED_CONTACT_TOO_LONG": ["합친 이름 또는 연락처가 160자를 초과합니다. 통합 전에 내용을 정리해 주세요.", "Combined name or phones exceed 160 characters. Review the details before merging.", "ຊື່ ຫຼື ເບີທີ່ລວມເກີນ 160 ຕົວອັກສອນ. ກວດຂໍ້ມູນກ່ອນລວມ."],
  "AUTO_SELECTION_INVALID": ["조건에 맞는 고객을 같은 그룹에서 2개 이상 선택해 주세요.", "Select at least two matching customers in the same group.", "ເລືອກລູກຄ້າທີ່ກົງກັນຢ່າງໜ້ອຍ 2 ລາຍໃນກຸ່ມ."],
  "close": [
    "닫기",
    "Close",
    "ປິດ"
  ],
  "auto": [
    "배송장 자동 등록",
    "Automatic waybill registration",
    "ລົງທະບຽນໃບສົ່ງອັດຕະໂນມັດ"
  ],
  "limits": [
    "최대 50장 · 개당 5MB · 합계 250MB (JPG/PNG/WebP)",
    "Up to 50 images · 5MB each · 250MB total (JPG/PNG/WebP)",
    "ສູງສຸດ 50 ຮູບ · 5MB/ຮູບ · ລວມ 250MB (JPG/PNG/WebP)"
  ],
  "review": [
    "사진과 인식 결과·연결 고객을 확인해 주세요. 확인한 송장만 최종 등록됩니다.",
    "Check each photo, extracted details and recipient link. Only reviewed waybills will be registered.",
    "ກວດຮູບ, ຂໍ້ມູນ ແລະ ຜູ້ຮັບ. ລົງທະບຽນສະເພາະໃບທີ່ຢືນຢັນ."
  ],
  "pick": [
    "송장 사진 선택",
    "Select waybill images",
    "ເລືອກຮູບໃບສົ່ງ"
  ],
  "reviewed": [
    "사진·번호·업체·고객 확인 완료",
    "Photo, number, carrier and recipient checked",
    "ກວດຮູບ, ເລກ, ບໍລິສັດ ແລະ ຜູ້ຮັບແລ້ວ"
  ],
  "confirm": [
    "확인한 송장 최종 등록",
    "Register reviewed waybills",
    "ລົງທະບຽນໃບທີ່ຢືນຢັນ"
  ],
  "match": [
    "고객·명세서 연결 확인",
    "Confirm customer / statement link",
    "ຢືນຢັນຜູ້ຮັບ / ໃບລາຍການ"
  ],
  "unmatched": [
    "연결 대상 선택 필요",
    "Select a link target",
    "ກະລຸນາເລືອກລາຍການເຊື່ອມ"
  ],
  "separate": [
    "별도 국내배송으로 등록",
    "Register as a separate delivery",
    "ລົງທະບຽນເປັນການຈັດສົ່ງແຍກ"
  ],
  "failed": [
    "자동 인식 실패: 사진을 보고 직접 입력하거나 다시 시도하세요.",
    "Recognition failed: enter the details from the photo or retry.",
    "ອ່ານຮູບບໍ່ໄດ້: ປ້ອນຂໍ້ມູນເອງ ຫຼື ລອງໃໝ່."
  ],
  "pending": [
    "확인 대기",
    "Awaiting review",
    "ລໍຖ້າກວດ"
  ],
  "media": [
    "송장번호·송장/박스 사진 관리",
    "Manage tracking number and waybill / box photos",
    "ຈັດການເລກໃບສົ່ງ ແລະ ຮູບໃບສົ່ງ / ກ່ອງ"
  ],
  "waybill": [
    "송장 사진",
    "Waybill photo",
    "ຮູບໃບສົ່ງ"
  ],
  "box": [
    "박스 사진",
    "Box photo",
    "ຮູບກ່ອງ"
  ],
  "customers": [
    "고객 ID 관리",
    "Customer ID management",
    "ຈັດການ ID ລູກຄ້າ"
  ],
  "conflict": [
    "동명이인·전화번호 불일치 확인",
    "Review matching names / different phones",
    "ກວດຊື່ຊ້ຳ / ເບີໂທບໍ່ກົງ"
  ],
  "fixed": [
    "발급된 ID는 유지됩니다. 총괄 관리자만 변경할 수 있습니다.",
    "Issued IDs remain fixed. Only a general administrator can change them.",
    "ID ທີ່ອອກແລ້ວຈະຄົງທີ່. ສະເພາະຜູ້ດູແລຫຼັກສາມາດປ່ຽນໄດ້."
  ],
  "reason": [
    "변경 사유 (선택)",
    "Reason for change (optional)",
    "ເຫດຜົນທີ່ປ່ຽນ (ບໍ່ບັງຄັບ)"
  ],
  "error": [
    "처리하지 못했습니다. 입력값을 확인한 뒤 다시 시도해 주세요.",
    "Unable to complete. Check the details and retry.",
    "ດຳເນີນການບໍ່ໄດ້. ກວດຂໍ້ມູນແລ້ວລອງໃໝ່."
  ],
  "REVIEW_REQUIRED": [
    "모든 등록 대상 송장을 확인해 주세요.",
    "Review every waybill selected for registration.",
    "ກວດທຸກໃບສົ່ງທີ່ຈະລົງທະບຽນ."
  ],
  "DUPLICATE_RECORD": [
    "ID·이름/전화번호 조합 또는 송장이 이미 사용 중입니다. 고객 중복이면 통합 기능으로 검토하세요.",
    "The ID, name / phone pair or waybill is already in use. Review a merge for duplicate customers.",
    "ID, ຊື່/ເບີໂທ ຫຼື ໃບສົ່ງຖືກໃຊ້ແລ້ວ. ຖ້າລູກຄ້າຊ້ຳ ໃຫ້ກວດການລວມ."
  ],
  "OCR_AUTH": ["문자 인식 서비스의 인증 또는 접근 권한을 확인해 주세요. 직접 입력은 가능합니다.", "Check the OCR service credentials and access. Manual entry is available.", "ກວດສອບສິດເຂົ້າໃຊ້ OCR. ປ້ອນເອງໄດ້."],
  "OCR_QUOTA": ["문자 인식 서비스의 잔액 또는 사용 한도를 확인해 주세요. 직접 입력은 가능합니다.", "Check the OCR service balance or usage limit. Manual entry is available.", "ກວດສອບຍອດເງິນ ຫຼື ຂີດຈຳກັດການໃຊ້ OCR. ປ້ອນເອງໄດ້."],
  "OCR_RATE_LIMIT": ["문자 인식 요청이 많습니다. 잠시 후 다시 시도하거나 직접 입력해 주세요.", "Too many OCR requests. Retry shortly or enter the details manually.", "ມີຄຳຂໍ OCR ຫຼາຍ. ລອງໃໝ່ພາຍຫຼັງ ຫຼື ປ້ອນເອງ."],
  "OCR_MODEL": ["사용 가능한 문자 인식 모델이 없습니다. 관리자에게 설정 확인을 요청하고 직접 입력해 주세요.", "No OCR model is available. Ask an administrator to check settings and enter details manually.", "ບໍ່ມີໂມເດວ OCR ທີ່ໃຊ້ໄດ້. ແຈ້ງຜູ້ດູແລລະບົບ ແລະ ປ້ອນເອງ."],
  "OCR_UNAVAILABLE": ["문자 인식 서비스가 일시적으로 응답하지 않습니다. 다시 시도하거나 직접 입력해 주세요.", "OCR is temporarily unavailable. Retry or enter the details manually.", "OCR ບໍ່ຕອບສະໜອງຊົ່ວຄາວ. ລອງໃໝ່ ຫຼື ປ້ອນເອງ."],
  "OCR_RESPONSE": ["문자 인식 결과를 읽을 수 없습니다. 사진을 확인하고 직접 입력해 주세요.", "Unreadable OCR response. Check the photo and enter details manually.", "ອ່ານຜົນ OCR ບໍ່ໄດ້. ກວດຮູບ ແລະ ປ້ອນເອງ."],
  "OCR_REQUEST": ["문자 인식 요청이 거절됐습니다. 사진과 서버 설정을 확인하거나 직접 입력해 주세요.", "OCR request rejected. Check the image and service settings or enter details manually.", "ຄຳຂໍ OCR ຖືກປະຕິເສດ. ກວດຮູບ ແລະ ການຕັ້ງຄ່າ ຫຼື ປ້ອນເອງ."],
  "OCR_RETRY_LIMIT": ["이 사진은 이미 3회 인식했습니다. 원본을 확인하고 직접 입력해 주세요.", "This photo has been scanned three times. Check the original and enter the details manually.", "ສະແກນຮູບນີ້ແລ້ວ 3 ຄັ້ງ. ກວດຮູບ ແລະ ປ້ອນເອງ."],
  "OCR_NOT_CONFIGURED": [
    "자동 인식 서버 설정을 확인해야 합니다. 직접 입력은 가능합니다.",
    "Recognition is not configured. You can enter details manually.",
    "ການອ່ານອັດຕະໂນມັດຍັງບໍ່ພ້ອມ. ປ້ອນເອງໄດ້."
  ],
  "UPLOAD_INCOMPLETE": [
    "사진 업로드가 완료되지 않았습니다. 다시 시도하세요.",
    "Photo upload is incomplete. Retry.",
    "ອັບໂຫຼດຮູບບໍ່ຄົບ. ລອງໃໝ່."
  ],
  "BATCH_EXPIRED": [
    "하루가 지나 대기 작업이 만료됐습니다. 사진을 다시 선택하세요.",
    "This draft expired after 24 hours. Select the photos again.",
    "ຮ່າງໝົດອາຍຸຫຼັງ 24 ຊົ່ວໂມງ. ເລືອກຮູບໃໝ່."
  ],
  "selectAll": [
    "전체 송장 확인·선택",
    "Check and select all waybills",
    "ຢືນຢັນ ແລະ ເລືອກໃບສົ່ງທັງໝົດ"
  ],
  "fixedRecipient": [
    "수령인은 선택한 명세서·화물 정보를 사용합니다. 사진에서 송장번호와 배송업체만 확인합니다.",
    "Recipient details come from the selected statement or cargo. Only the tracking number and carrier are read from the photo.",
    "ໃຊ້ຂໍ້ມູນຜູ້ຮັບຈາກໃບລາຍການທີ່ເລືອກ. ອ່ານສະເພາະເລກໃບສົ່ງ ແລະ ບໍລິສັດຈາກຮູບ."
  ],
  "duplicates": [
    "중복·유사 고객",
    "Duplicate / similar customers",
    "ລູກຄ້າຊ້ຳ / ຄ້າຍກັນ"
  ],
  "mismatches": [
    "고객 ID 불일치",
    "Customer ID mismatches",
    "ID ລູກຄ້າບໍ່ກົງ"
  ],
  "sourceRows": [
    "연결 자료",
    "Linked records",
    "ຂໍ້ມູນທີ່ເຊື່ອມ"
  ],
  "reviewStatus": [
    "중복·연결 검토",
    "Review duplicates / links",
    "ກວດລາຍການຊ້ຳ / ການເຊື່ອມ"
  ],
  "total": [
    "전체 고객",
    "All customers",
    "ລູກຄ້າທັງໝົດ"
  ],
  "reset": [
    "필터 초기화",
    "Reset filters",
    "ລ້າງຕົວກອງ"
  ],
  "mergeHelp": [
    "동일 고객인지 비교한 뒤 남길 ID를 선택하세요. 통합하면 연결 자료와 확인된 이름·전화번호 표기가 선택한 ID로 이어집니다. 기존 화물 내역과 로그인 권한은 유지됩니다.",
    "Compare the customers and choose the ID to keep. Merging transfers linked records and reviewed name / phone variants. Historical cargo and login permissions remain unchanged.",
    "ກວດວ່າເປັນລູກຄ້າຄົນດຽວກັນ ແລ້ວເລືອກ ID ທີ່ຈະເກັບໄວ້. ຂໍ້ມູນເຊື່ອມ ແລະ ຊື່/ເບີໂທທີ່ຢືນຢັນຈະຖືກລວມ. ປະຫວັດສິນຄ້າ ແລະ ສິດເຂົ້າໃຊ້ຍັງຄົງເດີມ."
  ],
  "findTarget": [
    "남길 ID / 이름 / 전화번호 검색",
    "Find ID / name / phone to keep",
    "ຄົ້ນຫາ ID / ຊື່ / ເບີໂທທີ່ຈະເກັບ"
  ],
  "keepId": [
    "남길 고객 ID",
    "Customer ID to keep",
    "ID ລູກຄ້າທີ່ຈະເກັບ"
  ],
  "fromId": [
    "통합할 고객 ID",
    "Customer ID to merge",
    "ID ລູກຄ້າທີ່ຈະລວມ"
  ],
  "mergePreview": [
    "통합 내용 확인",
    "Review merge",
    "ກວດການລວມ"
  ],
  "mergedTotal": [
    "통합 후 연결 자료 수",
    "Linked records after merge",
    "ຈຳນວນຂໍ້ມູນຫຼັງລວມ"
  ],
  "sameCustomer": [
    "두 ID가 같은 고객임을 확인했습니다",
    "I confirmed both IDs belong to the same customer",
    "ຢືນຢັນວ່າທັງສອງ ID ເປັນລູກຄ້າຄົນດຽວກັນ"
  ],
  "merge": [
    "확인 후 통합",
    "Confirm merge",
    "ຢືນຢັນການລວມ"
  ],
  "noCandidates": [
    "중복 후보가 없습니다. ID·이름·전화번호로 검색할 수 있습니다.",
    "No duplicate candidates. Search by ID, name or phone.",
    "ບໍ່ມີລາຍການຊ້ຳ. ຄົ້ນຫາດ້ວຍ ID, ຊື່ ຫຼື ເບີໂທໄດ້."
  ],
  "sourceHelp": [
    "불일치 자료는 올바른 ID를 고른 후 연결을 확인하세요. 해당 이름·전화번호 표기는 확인된 별칭으로 기억합니다. 이미 다른 ID에 등록된 표기는 먼저 고객 통합을 검토하세요.",
    "For mismatched records, choose the correct ID and confirm the link. This name / phone variant will be remembered. If it belongs to another ID, review a merge first.",
    "ເລືອກ ID ທີ່ຖືກຕ້ອງແລ້ວຢືນຢັນການເຊື່ອມ. ລະບົບຈະຈື່ຊື່/ເບີໂທນີ້. ຖ້າມີໃນ ID ອື່ນ ໃຫ້ກວດການລວມກ່ອນ."
  ],
  "resolveSource": [
    "이 ID로 연결 확인",
    "Confirm this ID link",
    "ຢືນຢັນເຊື່ອມ ID ນີ້"
  ],
  "same_name": [
    "동일 이름",
    "Same name",
    "ຊື່ດຽວກັນ"
  ],
  "same_phone": [
    "동일 전화번호",
    "Same phone",
    "ເບີໂທດຽວກັນ"
  ],
  "similar_name": [
    "이름 한 글자 차이",
    "Name differs by one character",
    "ຊື່ຕ່າງກັນໜຶ່ງຕົວ"
  ],
  "similar_phone": [
    "전화번호 한 자리 차이",
    "Phone differs by one digit",
    "ເບີໂທຕ່າງກັນໜຶ່ງຕົວ"
  ],
  "RESERVED_CUSTOMER_ID": [
    "고정 ID 001·002는 다른 ID로 통합하거나 번호를 변경할 수 없습니다. 해당 ID를 남길 ID로 선택하세요.",
    "Reserved IDs 001 and 002 cannot be renumbered or merged away. Select them as the ID to keep.",
    "ປ່ຽນເລກ ຫຼື ລວມ ID 001 ແລະ 002 ເຂົ້າ ID ອື່ນບໍ່ໄດ້. ເລືອກເປັນ ID ທີ່ຈະເກັບ."
  ],
  "RECORD_CHANGED": [
    "다른 곳에서 자료가 변경됐습니다. 새로 조회한 뒤 다시 확인해 주세요.",
    "This record changed elsewhere. Reload and review again.",
    "ຂໍ້ມູນຖືກປ່ຽນຈາກບ່ອນອື່ນ. ໂຫຼດໃໝ່ແລ້ວກວດອີກຄັ້ງ."
  ],
  "refresh": [
    "새로고침",
    "Refresh",
    "ໂຫຼດໃໝ່"
  ],
  "photoMode": [
    "사진 종류",
    "Photo type",
    "ປະເພດຮູບ"
  ],
  "recognizeWaybill": [
    "송장 인식 후 확인·등록",
    "Recognize and review waybills",
    "ອ່ານໃບສົ່ງ ແລ້ວກວດລົງທະບຽນ"
  ],
  "referencePhotos": [
    "화물 참고 사진 (송장 인식 없음)",
    "Cargo reference photos (no recognition)",
    "ຮູບປະກອບສິນຄ້າ (ບໍ່ອ່ານໃບສົ່ງ)"
  ],
  "referenceHelp": [
    "송장번호·배송업체 확인 없이 선택한 명세서·화물에 사진을 첨부합니다.",
    "Attach photos to the selected statement or cargo without a tracking number or carrier.",
    "ແນບຮູບໃສ່ໃບລາຍການ ຫຼື ສິນຄ້າທີ່ເລືອກ ໂດຍບໍ່ຕ້ອງລະບຸເລກໃບສົ່ງ ຫຼື ບໍລິສັດ."
  ],
  "uploadPhotos": [
    "사진 바로 올리기",
    "Upload photos now",
    "ອັບໂຫຼດຮູບທັນທີ"
  ],
  "pageSelect": [
    "현재 페이지 전체 선택",
    "Select current page",
    "ເລືອກທັງໜ້ານີ້"
  ],
  "selectedCustomers": [
    "선택한 고객 ID",
    "Selected customer IDs",
    "ID ລູກຄ້າທີ່ເລືອກ"
  ],
  "clearSelection": [
    "선택 해제",
    "Clear selection",
    "ລ້າງການເລືອກ"
  ],
  "bulkEdit": [
    "선택 항목 일괄 수정",
    "Edit selected customers",
    "ແກ້ໄຂລູກຄ້າທີ່ເລືອກ"
  ],
  "bulkMerge": [
    "선택 ID 비교·통합",
    "Compare / merge selected IDs",
    "ປຽບທຽບ / ລວມ ID ທີ່ເລືອກ"
  ],
  "bulkHelp": [
    "최대 100개를 선택할 수 있습니다. 페이지·검색을 바꿔도 선택은 유지됩니다.",
    "Select up to 100 customers. Selection stays across pages and searches.",
    "ເລືອກໄດ້ສູງສຸດ 100 ລູກຄ້າ. ການເລືອກຍັງຄົງຢູ່ເມື່ອປ່ຽນໜ້າ ຫຼື ຄົ້ນຫາ."
  ],
  "bulkMergeHelp": [
    "같은 고객끼리 남길 ID를 지정하세요. 여러 그룹을 한 번에 통합하고, 남길 ID의 이름·연락처도 함께 수정할 수 있습니다.",
    "Choose the surviving ID for each customer group. Merge multiple groups and edit the surviving names / phones together.",
    "ເລືອກ ID ທີ່ຈະເກັບສຳລັບແຕ່ລະກຸ່ມ. ລວມຫຼາຍກຸ່ມ ແລະ ແກ້ຊື່ / ເບີໂທໄດ້ພ້ອມກັນ."
  ],
  "keepSelf": [
    "이 ID 유지",
    "Keep this ID",
    "ເກັບ ID ນີ້"
  ],
  "commonTarget": [
    "선택 ID를 하나로 통합할 경우 남길 ID",
    "ID to keep when merging the selection into one",
    "ID ທີ່ຈະເກັບເມື່ອລວມທັງໝົດ"
  ],
  "chooseTarget": [
    "남길 ID 선택",
    "Choose ID to keep",
    "ເລືອກ ID ທີ່ຈະເກັບ"
  ],
  "bulkReviewed": [
    "각 그룹이 같은 고객이며, 남길 ID와 변경 내용을 확인했습니다",
    "I checked each group belongs to the same customer, the surviving IDs and the changes",
    "ຢືນຢັນວ່າແຕ່ລະກຸ່ມເປັນລູກຄ້າດຽວກັນ ແລະ ໄດ້ກວດ ID ແລະ ການປ່ຽນແລ້ວ"
  ],
  "bulkSave": [
    "선택 항목 한 번에 저장",
    "Save all selected changes",
    "ບັນທຶກທັງໝົດພ້ອມກັນ"
  ],
  "bulkSaved": [
    "선택 항목 저장 완료",
    "Selected changes saved",
    "ບັນທຶກລາຍການທີ່ເລືອກແລ້ວ"
  ],
  "mergeCount": [
    "통합할 ID 수",
    "IDs to merge",
    "ຈຳນວນ ID ທີ່ຈະລວມ"
  ],
  "BULK_SELECTION_INVALID": [
    "최대 100개를 선택하고 각 그룹에 남길 ID를 지정하세요. 남길 ID는 다른 ID로 통합할 수 없습니다.",
    "Select up to 100 customers and one surviving ID per group. A surviving ID cannot also be merged away.",
    "ເລືອກສູງສຸດ 100 ລູກຄ້າ ແລະ ID ທີ່ຈະເກັບໃນແຕ່ລະກຸ່ມ. ID ທີ່ເກັບບໍ່ສາມາດລວມເຂົ້າ ID ອື່ນ."
  ],
  "uniqueCustomerId": [
    "고객 고유 ID",
    "Unique customer ID",
    "ID ປະຈຳຕົວລູກຄ້າ"
  ],
  "identityUnmatched": [
    "연결된 고객 ID 없음",
    "No linked customer ID",
    "ຍັງບໍ່ມີ ID ລູກຄ້າທີ່ເຊື່ອມ"
  ],
  "identityLoading": [
    "고객 ID 확인 중…",
    "Checking customer ID…",
    "ກຳລັງກວດ ID ລູກຄ້າ…"
  ],
  "identityError": [
    "고객 ID를 불러오지 못했습니다. 새로고침해 주세요.",
    "Could not load your customer ID. Please refresh.",
    "ໂຫຼດ ID ລູກຄ້າບໍ່ໄດ້. ກະລຸນາໂຫຼດໃໝ່."
  ],
  "identityReview": [
    "회원 정보 연결 확인 필요",
    "Profile link needs review",
    "ຕ້ອງກວດການເຊື່ອມຂໍ້ມູນສະມາຊິກ"
  ],
  "futureStatementId": [
    "명세서용 구분 ID",
    "Statement identity code",
    "ລະຫັດ ID ສຳລັບໃບລາຍການ"
  ],
  "UNKNOWN_CUSTOMER_NAME": [
    "수취인 불명 문구는 고객 이름에 넣지 않습니다. 실제 고객 이름과 ID를 사용해 주세요.",
    "Use the actual customer name and ID without the unknown-recipient prefix.",
    "ໃຊ້ຊື່ ແລະ ID ລູກຄ້າຕົວຈິງ ໂດຍບໍ່ໃສ່ຄຳວ່າບໍ່ຮູ້ຜູ້ຮັບ."
  ]

};
String intakeText(AppLanguage language, String key) => intakeWords[key]?[language.index] ?? domesticText(language, key);
