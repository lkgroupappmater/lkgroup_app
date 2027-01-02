import '../widgets/delivery_note_highlight.dart';
import 'unknown_cargo_media_screen.dart';
import '../widgets/auto_refresh_state.dart';
import 'package:flutter/material.dart';
import '../core/waybill_intake_text.dart';
import '../core/app_colors.dart';
import '../core/app_language.dart';
import '../core/cargo_ui_strings.dart';
import '../core/cargo_result_recipient.dart';
import '../core/cargo_tracking.dart';
import '../core/route_catalog.dart';
import '../core/shipment_period_labels.dart';
import '../core/money_format.dart';
import '../models/app_user.dart';
import '../services/freight_service.dart';
import '../services/schedule_service.dart';
import '../services/shipment_service.dart';
import '../services/shipment_filter_options_service.dart';
import '../services/unknown_recipient_service.dart';
import '../widgets/member_cargo_contacts.dart';
import '../widgets/cargo_tracking_dialog.dart';

class ShipmentSearchBody extends StatefulWidget {
  const ShipmentSearchBody({
    super.key,
    this.language = AppLanguage.korean,
    this.isLoggedIn = false,
    this.currentUser,
    this.onRequireLogin,
    this.onEditRequest,
    this.onManageSelected,
  });

  final AppLanguage language;
  final bool isLoggedIn;
  final AppUser? currentUser;
  final VoidCallback? onRequireLogin;
  final VoidCallback? onEditRequest;
  final ValueChanged<List<String>>? onManageSelected;

  @override
  State<ShipmentSearchBody> createState() => _ShipmentSearchBodyState();
}

class _ShipmentSearchBodyState extends State<ShipmentSearchBody> with AutoRefreshState<ShipmentSearchBody> {
  int _searchRequest = 0;
  bool _searching = false;
  @override
  Set<String> get autoRefreshTopics => const {'shipments', 'content'};
  @override
  // Search results only reload after Search or a completed edit.
  bool get autoRefreshAllowed => false;

  String get _queryKey => [widget.currentUser?.id, _selectedRouteLabel, _year, _voyage,
      _invoiceCtrl.text, _recipientCtrl.text, _phoneCtrl.text].join('\u0000');
  String? _lastSearchKey;

  @override
  Future<void> refreshAutomatically() async {
    // Only repeat a submitted search. Unsubmitted filter edits stay untouched.
    if (_searched && _lastSearchKey == _queryKey) await _search(background: true);
    if (!canApplyAutoRefresh) return;
    await _loadUnknownRecipientCargo(background: true);
    if (canApplyAutoRefresh) await _loadTrackingSchedules();
  }

  int _selectedRoute = -1;
  String _year = '전체';
  String _voyage = '전체';
  final _invoiceCtrl = TextEditingController();
  final _recipientCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();

  List<Map<String, dynamic>> _results = [];
  List<Map<String, dynamic>> _unknownRecipientRows = const [];
  List<ShipmentBatchOption> _filterBatches = const [];
  List<Map<String, dynamic>> _trackingSchedules = const [];
  bool _loadingUnknownRecipients = false;
  bool _searched = false;
  final Set<String> _selectedIds = <String>{};
  final _expandedBoxes = <Object>{};

  String _t(String key) => AppStrings.get(widget.language, key);
  String _l(String korean) => CargoUiStrings.get(widget.language, korean);
  String _routeText(dynamic value) => RouteCatalog.localizedLabel(
        '${value ?? ''}'.trim(),
        widget.language,
      );

  bool get _canSeeAll => widget.currentUser?.role.canSeeAllShipments == true;
  bool get _showZone => widget.currentUser?.role == UserRole.admin || widget.currentUser?.role == UserRole.staff;
  String get _selectedRouteLabel => _selectedRoute < 0 ? '전체' : routeLabels[_selectedRoute];
  List<String> get _availableYears {
    final route = _selectedRouteLabel;
    final years =
        ShipmentFilterOptionsService.instance.yearsFor(_filterBatches, route);
    return <String>['전체', ...years.map((e) => '$e년')];
  }

  List<String> get _availableVoyages {
    final route = _selectedRouteLabel;
    final year =
        int.tryParse(_year.replaceAll(RegExp(r'[^0-9]'), ''));
    if (year == null) return const <String>['전체'];
    final voyages = ShipmentFilterOptionsService.instance
        .voyagesFor(_filterBatches, route, year);
    return <String>[
      '전체',
      ...voyages.map(
        (e) => e.endsWith('항차') ? e : '${e}항차',
      ),
    ];
  }

  Future<void> _loadFilterBatches() async {
    if (!widget.isLoggedIn || widget.currentUser == null) return;
    try {
      final rows = await ShipmentFilterOptionsService.instance.listBatches();
      if (!mounted) return;
      setState(() {
        _filterBatches = rows;
        if (!_availableYears.contains(_year)) _year = '전체';
        if (!_availableVoyages.contains(_voyage)) _voyage = '전체';
      });
    } catch (_) {
      // 조회 필터 목록 실패가 기존 화물 조회 자체를 막지 않도록 합니다.
    }
  }

  Future<void> _loadTrackingSchedules() async {
    if (!widget.isLoggedIn || widget.currentUser == null) return;
    try {
      final rows = await ScheduleService.instance.list();
      if (!mounted) return;
      setState(() => _trackingSchedules = rows);
    } catch (_) {
      // 일정 연결 실패가 기존 화물 조회를 막지 않도록 합니다.
    }
  }

  @override
  void initState() {
    super.initState();
    _prefillMemberFields();
    _loadUnknownRecipientCargo();
    _loadFilterBatches();
    _loadTrackingSchedules();
  }

  @override
  void didUpdateWidget(covariant ShipmentSearchBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentUser?.id != widget.currentUser?.id ||
        oldWidget.currentUser?.role != widget.currentUser?.role ||
        oldWidget.isLoggedIn != widget.isLoggedIn) {
      _searchRequest++;
      _results = [];
      _unknownRecipientRows = const [];
      _searched = false;
      _lastSearchKey = null;
      _selectedIds.clear();
      _expandedBoxes.clear();
      _prefillMemberFields();
      _loadUnknownRecipientCargo();
      _loadFilterBatches();
      _loadTrackingSchedules();
    }
  }

  void _prefillMemberFields() {
    final user = widget.currentUser;
    if (user == null || user.role != UserRole.member) return;
    _recipientCtrl.text = user.name;
    _phoneCtrl.text = user.phone;
  }

  @override
  void dispose() {
    _invoiceCtrl.dispose();
    _recipientCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUnknownRecipientCargo({bool background = false}) async {
    final user = widget.currentUser;
    if (!widget.isLoggedIn || user == null) {
      if (mounted) {
        setState(() => _unknownRecipientRows = const []);
      }
      return;
    }

    if (mounted && !background) setState(() => _loadingUnknownRecipients = true);
    try {
      final rows =
          await UnknownRecipientService.instance.listVisibleUnknownCargo();
      if (!mounted) return;
      if (user.id != widget.currentUser?.id || user.role != widget.currentUser?.role ||
          !widget.isLoggedIn || (background && !canApplyAutoRefresh)) return;
      setState(() => _unknownRecipientRows = rows);
    } catch (error) {
      if (!mounted || background) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_l('수취인 불명 / 데이터 불문명 화물')} - '
            '${_t('schedule_load_failed')}: $error',
          ),
        ),
      );
    } finally {
      if (mounted && !background) setState(() => _loadingUnknownRecipients = false);
    }
  }

  void _showUnknownCargoGuide() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.deepOrange),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _l('수취인 불명 화물 보관·처분 상세 안내'),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Text(
          widget.language == AppLanguage.english
              ? '• Cargo left unclaimed for an extended period may incur storage and other fees.\n\n'
                  '• Storage fees apply from one week after release (minimum USD 3/CBM/day). '
                  'Cargo stored for more than two months without a valid reason may be disposed of.'
              : widget.language == AppLanguage.lao
                  ? '• ສິນຄ້າທີ່ບໍ່ມີຜູ້ຮັບເປັນເວລາດົນອາດມີຄ່າເກັບຮັກສາ ແລະ ຄ່າໃຊ້ຈ່າຍອື່ນ.\n\n'
                      '• ຄ່າເກັບຮັກສາເລີ່ມຫຼັງຈາກປ່ອຍສິນຄ້າ 1 ອາທິດ (ຂັ້ນຕ່ຳ USD 3/CBM/ມື້). '
                      'ສິນຄ້າທີ່ເກັບເກີນ 2 ເດືອນໂດຍບໍ່ມີເຫດຜົນອາດຖືກກຳຈັດ.'
                  : '• 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 '
                      '보관료등 기타 추가 비용이 발생 할 수 있습니다.\n\n'
                      '• 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, '
                      '특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_l('확인')),
          ),
        ],
      ),
    );
  }
  Future<void> _claimUnknownCargo(Map<String, dynamic> row) async {
    final user = widget.currentUser;
    if (user == null) return;
    final canEdit = user.role == UserRole.staff || user.role == UserRole.admin;
    if (user.role != UserRole.member && !canEdit) return;
    var details = row;
    if (canEdit) {
      try {
        details = await UnknownRecipientService.instance.editDetails('${row['id']}');
        if (!mounted || widget.currentUser?.id != user.id || widget.currentUser?.role != user.role) return;
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
        return;
      }
    }

    final name = TextEditingController(
      text: canEdit ? '${details['consignee_name'] ?? ''}' : user.name,
    );
    final phone = TextEditingController(
      text: canEdit ? '${details['consignee_phone'] ?? ''}' : user.phone,
    );
    final note = TextEditingController(text: '${details['notes'] ?? ''}');

    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              _l(
                canEdit
                    ? '수취인 불명 화물 정보 입력'
                    : '본인 화물 확인 및 정정 요청',
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_routeText(row['route'])} / '
                    '${_localizedYearValue(row['shipment_year'])} / '
                    '${_localizedVoyageValue(row['voyage'])}\n'
                    '${_l('화물번호')}: ${row['box_number'] ?? ''}\n'
                    '${_l('송장번호')}: ${row['invoice_number'] ?? ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: name,
                    decoration: InputDecoration(
                      labelText:
                          _l(canEdit ? '수취인 이름 / 회사명' : '본인 이름'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: _l(canEdit ? '연락처' : '본인 연락처'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DeliveryNoteHighlight.field(
                    row: row,
                    controller: note,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText:
                          _l(canEdit ? '비고' : '확인 참고 내용 (선택)'),
                      hintText: _l(
                        canEdit
                            ? '필요한 경우 비고를 입력해 주세요.'
                            : '물품 내용, 발송인 등 관리자 확인에 도움이 되는 내용을 입력해 주세요.',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _l(
                      canEdit
                          ? '관리자는 입력한 수취인 정보를 바로 반영하고 영수번호/구획을 다시 계산합니다.'
                          : '요청 승인 후 수취인 정보가 반영되며 영수번호는 해당 항차 기준으로 처리됩니다.',
                    ),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_l('취소')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(
                  _l(canEdit ? '수취인 정보 적용' : '본인 화물 확인 요청'),
                ),
              ),
            ],
          ),
        ) ??
        false;

    if (confirmed && mounted && widget.currentUser?.id == user.id && widget.currentUser?.role == user.role) {
      try {
        if (canEdit) {
          await UnknownRecipientService.instance.resolveUnknownFromSearch(
            shipmentId: '${row['id']}',
            consigneeName: name.text,
            consigneePhone: phone.text,
            notes: note.text,
          );
        } else {
          await UnknownRecipientService.instance.createClaim(
            shipmentId: '${row['id']}',
            claimantName: name.text,
            claimantPhone: phone.text,
            note: note.text,
          );
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              canEdit
                  ? _l('수취인 정보를 반영했습니다.')
                  : _l('관리자에게 본인 화물 확인 및 정정 요청을 보냈습니다.'),
            ),
          ),
        );
        await _loadUnknownRecipientCargo();
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              canEdit
                  ? '${_l('수취인 정보 적용 실패')}: $error'
                  : '${_l('본인 화물 확인 요청 실패')}: $error',
            ),
          ),
        );
      }
    }

    await Future<void>.delayed(const Duration(milliseconds: 350));
    name.dispose();
    phone.dispose();
    note.dispose();
  }
  Widget _unknownRecipientSection() {
    if (!widget.isLoggedIn || widget.currentUser == null) {
      return const SizedBox.shrink();
    }
    final role = widget.currentUser!.role;
    final canEdit = role == UserRole.staff || role == UserRole.admin;
    final canOpen = role == UserRole.member || canEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        const Divider(),
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(Icons.help_outline, color: AppColors.navyPrimary),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                _l('수취인 불명 / 데이터 불문명 화물'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.navyPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: _showUnknownCargoGuide,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              child: Text(
                _l('상세 안내'),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _l(
            canEdit
                ? '관리자는 확인이 필요한 화물을 눌러 수취인 이름과 연락처를 바로 입력·수정할 수 있습니다.'
                : '본인 화물이 확인되면 해당 화물을 눌러 이름과 연락처를 입력하고 확인 요청할 수 있습니다.',
          ),
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        if (_loadingUnknownRecipients)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_unknownRecipientRows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _l('현재 확인이 필요한 수취인 불명 화물이 없습니다.'),
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          )
        else
          ..._unknownRecipientRows.map((row) {
            final pending = row['claim_pending'] == true;
            final createdAt =
                DateTime.tryParse('${row['created_at'] ?? ''}')?.toLocal();
            final ageDays = createdAt == null
                ? 0
                : DateTime.now().difference(createdAt).inDays;
            final Color? warningBorder = ageDays >= 30
                ? Colors.red
                : ageDays >= 14
                    ? Colors.orange
                    : null;

            final route = '${row['route'] ?? ''}'.trim();
            final year = '${row['shipment_year'] ?? ''}'.trim();
            final voyage = _voyageLabel(row['voyage']);
            final box = '${row['box_number'] ?? ''}'.trim();
            final invoice = '${row['invoice_number'] ?? ''}'.trim();
            final name = '${row['consignee_name'] ?? ''}'.trim();
            final phone = '${row['consignee_phone'] ?? ''}'.trim();

            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: warningBorder ?? const Color(0xFFE1E7EF),
                  width: warningBorder == null ? 1 : 2.2,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: canOpen && (!pending || canEdit)
                    ? () => _claimUnknownCargo(row)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_routeText(route)} / ${_localizedYearValue(year)} / '
                              '${_localizedVoyageValue(voyage)}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: AppColors.navyPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${_l('화물번호')}: ${box.isEmpty ? '-' : box}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_l('송장번호')}: ${invoice.isEmpty ? '-' : invoice}',
                              style: const TextStyle(fontSize: 13),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_l('이름/연락처')}: '
                              '${name.isEmpty ? _l('수취인 불명') : name} / '
                              '${phone.isEmpty ? '-' : phone}',
                              style: const TextStyle(fontSize: 13),
                            ),
                            if((row['photos'] as List? ?? []).isNotEmpty)
                              Wrap(spacing:8,runSpacing:8,children:(row['photos'] as List).map((p)=>InkWell(
                                onTap:()=>showDialog<void>(context:context,builder:(_)=>Dialog(child:InteractiveViewer(child:Image.network('${p['url']}')))),
                                child:Image.network('${p['url']}',width:100,height:80,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox(width:100,height:80)),
                              )).toList()),
                            if([UserRole.admin,UserRole.staff].contains(widget.currentUser?.role))TextButton(onPressed:()async{
                              final saved=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(_)=>UnknownCargoMediaScreen(language:widget.language,row:row)));
                              if(saved==true&&mounted)await _loadUnknownRecipientCargo();
                            },child:Text(intakeText(widget.language,'media'))),
                            if (pending && !canEdit) ...[
                              const SizedBox(height: 6),
                              Text(
                                _l('확인 요청 대기'),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.orange,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (canOpen && (!pending || canEdit))
                        Padding(
                          padding: const EdgeInsets.only(left: 8, top: 18),
                          child: Container(
                            width: 92,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.navyPrimary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              canEdit
                                  ? _l('화물을 눌러 정보 입력/수정')
                                  : _l('화물을 눌러 본인 확인 요청'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 10.5,
                                height: 1.25,
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _submitSearch() async {
    if (_searching) return;
    FocusScope.of(context).unfocus();
    setState(() => _searching = true);
    try {
      await _search();
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _search({bool background = false}) async {
    final key = _queryKey;
    final request = ++_searchRequest;
    try {
      final cargo = await ShipmentService.instance.searchRows(
        route: _selectedRouteLabel,
        invoice: _invoiceCtrl.text.trim(),
        recipient: _recipientCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        year: _year,
        voyage: _voyage,
        currentUser: widget.currentUser,
      );
      if (!mounted || request != _searchRequest || key != _queryKey) return;
      final dbRows = await ScheduleService.instance.withMemberVoyageDates(cargo);
      if (!mounted || request != _searchRequest || key != _queryKey ||
          (background && !canApplyAutoRefresh)) return;
      setState(() {
        _results = dbRows;
        _searched = true;
        _lastSearchKey = key;
        if (!background) {
          _selectedIds.clear();
          _expandedBoxes.clear();
        }
      });
    } catch (error) {
      if (!mounted || background || request != _searchRequest) return;
      setState(() {
        _results = const [];
        _expandedBoxes.clear();
        _searched = true;
        _selectedIds.clear();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${_l('화물 조회 실패')}: $error')));
    }
  }

  bool _isLookupOnly(Map<String, dynamic> row) =>
      row['contact_lookup'] == true || row['invoice_suffix_match'] == true || row['company_match'] == true;

  String get _staffCorrectionLabel => widget.language == AppLanguage.english
      ? 'Request recipient correction'
      : widget.language == AppLanguage.lao ? 'ຂໍແກ້ໄຂຜູ້ຮັບ' : '수취인 정정 요청';

  String _staffInvoiceSuffix(Map<String, dynamic> row) {
    final number = '${row['invoice_number'] ?? ''}'.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    return number.length < 4 ? '' : number.substring(number.length - 4);
  }

  Future<void> _requestInvoiceCorrection(Map<String, dynamic> row) async {
    final user = widget.currentUser;
    if (user == null || (user.role != UserRole.member && user.role != UserRole.staff)) return;
    final staff = user.role == UserRole.staff;
    final pending = row['correction_pending'] == true;
    if (pending) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_l('이미 관리자 확인 대기 중인 요청이 있습니다.'))),
      );
      return;
    }

    final note = TextEditingController();
    final name = TextEditingController(text: staff ? '' : user.name);
    final phone = TextEditingController(text: staff ? '' : user.phone);
    final suffix = staff ? _staffInvoiceSuffix(row) : _invoiceCtrl.text;
    try {
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(
                widget.language == AppLanguage.english
                    ? 'Request cargo information correction'
                    : widget.language == AppLanguage.lao
                        ? 'ຂໍແກ້ໄຂຂໍ້ມູນສິນຄ້າ'
                        : staff ? _staffCorrectionLabel : '본인 화물 확인 및 정보 정정 요청',
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_routeText(row['route'])} / '
                      '${_localizedYearValue(row['shipment_year'])} / '
                      '${_localizedVoyageValue(row['voyage'])}\n'
                      '${_l('화물번호')}: ${row['box_number'] ?? '-'}\n'
                      '${_l('송장번호')}: ${row['invoice_number'] ?? '-'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 12),
                    if (staff) ...[
                      TextField(
                        controller: name,
                        decoration: InputDecoration(labelText: _l('수취인 이름 / 회사명')),
                      ),
                      TextField(
                        controller: phone,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(labelText: _l('연락처')),
                      ),
                      const SizedBox(height: 10),
                    ] else ...[
                      Text(
                        widget.language == AppLanguage.english
                            ? 'For privacy, the current recipient name and phone are hidden. Your verified profile name and phone will be sent to an administrator.'
                            : widget.language == AppLanguage.lao
                                ? 'ເພື່ອຄວາມລັບ ຊື່ ແລະ ເບີໂທຜູ້ຮັບປັດຈຸບັນຈະບໍ່ສະແດງ. ຂໍ້ມູນບັນຊີຂອງທ່ານຈະຖືກສົ່ງໃຫ້ຜູ້ບໍລິຫານ.'
                                : '개인정보 보호를 위해 현재 등록된 수취인 이름과 연락처는 표시하지 않습니다. 회원정보의 이름과 연락처로 관리자에게 확인을 요청합니다.',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      Text('${_l('이름')}: ${user.name}'),
                      Text('${_l('연락처')}: ${user.phone}'),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: note,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: widget.language == AppLanguage.english
                            ? 'Reference details (optional)'
                            : widget.language == AppLanguage.lao
                                ? 'ຂໍ້ມູນອ້າງອີງ (ບໍ່ບັງຄັບ)'
                                : '확인 참고 내용 (선택)',
                        hintText: widget.language == AppLanguage.english
                            ? 'Sender, item description, or other details'
                            : widget.language == AppLanguage.lao
                                ? 'ຜູ້ສົ່ງ, ລາຍການສິນຄ້າ ຫຼື ຂໍ້ມູນອື່ນ'
                                : '발송인, 물품 내용 등 확인에 도움이 되는 정보',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(_l('취소')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(
                    widget.language == AppLanguage.english
                        ? 'Send request'
                        : widget.language == AppLanguage.lao
                            ? 'ສົ່ງຄຳຂໍ'
                            : '확인 요청 보내기',
                  ),
                ),
              ],
            ),
          ) ??
          false;

      if (!confirmed || !mounted || widget.currentUser?.id != user.id || widget.currentUser?.role != user.role) return;
      await ShipmentService.instance.requestInvoiceCorrection(
        shipmentId: '${row['id']}',
        invoiceSuffix: suffix,
        claimantName: name.text,
        claimantPhone: phone.text,
        note: note.text,
      );
      if (!mounted || widget.currentUser?.id != user.id || widget.currentUser?.role != user.role) return;
      setState(() => row['correction_pending'] = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.language == AppLanguage.english
                ? 'The cargo correction request was sent to an administrator.'
                : widget.language == AppLanguage.lao
                    ? 'ສົ່ງຄຳຂໍແກ້ໄຂສິນຄ້າໃຫ້ຜູ້ບໍລິຫານແລ້ວ.'
                    : '관리자에게 수취인 정정 요청을 보냈습니다.',
          ),
        ),
      );
    } catch (error) {
      if (mounted && widget.currentUser?.id == user.id) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      note.dispose();
      name.dispose();
      phone.dispose();
    }
  }

  void _toggle(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
    });
  }

  void _toggleAll() {
    setState(() {
      final ids = _results
          .where((row) => !_isLookupOnly(row))
          .map((r) => '${r['id']}')
          .toSet();
      if (ids.isNotEmpty && _selectedIds.containsAll(ids)) {
        _selectedIds.removeAll(ids);
      } else {
        _selectedIds.addAll(ids);
      }
    });
  }

  Future<void> _showFreight() async {
    final selected =
        _results.where((r) => _selectedIds.contains('${r['id']}')).toList();
    if (selected.isEmpty) return;

    try {
      final result = await FreightService.instance.calculate(selected);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(_l('운임 확인'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                ...result.lines.map((line) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          '${_l('박스번호')} ${line.boxNumber} · ${_l('송장번호')} ${line.invoiceNumber}'),
                      subtitle: Text(
                          '${_l('청구중량')} ${line.chargeableWeight.toStringAsFixed(2)}kg · ${_l('단가')} \$${line.rate.toStringAsFixed(2)}/kg'),
                      trailing: Text('\$${line.amountUsd.toStringAsFixed(2)}'),
                    )),
                const Divider(),
                Text('USD  ${result.totalUsd.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('KIP  ${MoneyFormat.kipNumber(result.totalKip)}'),
                Text('THB  ${MoneyFormat.thbNumber(result.totalThb)}'),
                Text('KRW  ${MoneyFormat.krwNumber(result.totalKrw)}'),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${_l('운임 계산 실패')}: $error')));
    }
  }

  Widget _searchFixedBottomBar() {
    final selectableIds = _results
        .where((row) => !_isLookupOnly(row))
        .map((r) => '${r['id']}')
        .toSet();
    final allSelected = selectableIds.isNotEmpty &&
        _selectedIds.containsAll(selectableIds);

    Widget divider() => Container(
          width: 1,
          height: 34,
          color: Colors.white.withValues(alpha: .16),
        );

    Widget action({
      required IconData icon,
      required String label,
      required bool enabled,
      required VoidCallback onTap,
    }) =>
        Expanded(
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(15),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 21,
                  color: enabled ? AppColors.tealAccent : Colors.white38,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: enabled ? Colors.white : Colors.white38,
                  ),
                ),
              ],
            ),
          ),
        );

    return Material(
      elevation: 14,
      borderRadius: BorderRadius.circular(22),
      color: Colors.transparent,
      shadowColor: Colors.black38,
      child: Container(
        height: 62,
        decoration: BoxDecoration(
          color: AppColors.navyPrimary,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: .12)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              action(
                icon: allSelected
                    ? Icons.check_circle
                    : Icons.check_circle_outline,
                label: _l('전체'),
                enabled: selectableIds.isNotEmpty,
                onTap: _toggleAll,
              ),
              divider(),
              action(
                icon: Icons.price_check_outlined,
                label: _l('운임 확인'),
                enabled: _selectedIds.isNotEmpty,
                onTap: _showFreight,
              ),
              divider(),
              action(
                icon: Icons.inventory_2_outlined,
                label: _l('화물 관리'),
                enabled:
                    _selectedIds.isNotEmpty && widget.onManageSelected != null,
                onTap: () => widget.onManageSelected!(
                  _selectedIds.toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    if (!widget.isLoggedIn) {
      return _LoginRequiredView(
        language: widget.language,
        onLogin: widget.onRequireLogin,
      );
    }


    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 96),
        children: [
          DropdownButtonFormField<int>(
            value: _selectedRoute,
            isExpanded: true,
            decoration: _dropDecoration(_t('route'), Icons.route_outlined),
            items: <DropdownMenuItem<int>>[
              DropdownMenuItem(value: -1, child: Text(_t('all'))),
              ...List.generate(
                routeLabels.length,
                (index) => DropdownMenuItem(
                  value: index,
                  child: Text(
                    RouteCatalog.localizedLabel(
                      routeLabels[index],
                      widget.language,
                    ),
                  ),
                ),
              ),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() {
                  _selectedRoute = value;
                  _year = '전체';
                  _voyage = '전체';
                });
              }
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _year,
                  decoration: _dropDecoration(_t('year'), Icons.calendar_today),
                  items: _availableYears
                      .map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(_localizedYearValue(v)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _year = v;
                        _voyage = '전체';
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _voyage,
                  decoration: _dropDecoration(
                      _t('voyage'), Icons.confirmation_number_outlined),
                  items: _availableVoyages
                      .map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(_localizedVoyageValue(v)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _voyage = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _input(_invoiceCtrl, _t('invoice_number'), Icons.tag_rounded),
          const SizedBox(height: 10),
          _input(_recipientCtrl, '${_l('이름 / 회사명')} / ${intakeText(widget.language, 'uniqueCustomerId')}', Icons.person_outline),
          const SizedBox(height: 10),
          _input(_phoneCtrl, _l('연락처'), Icons.phone_outlined,
              type: TextInputType.phone),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _searching ? null : _submitSearch,
              icon: const Icon(Icons.search_rounded),
              label: Text(_t('cargo_search')),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.navyPrimary,
                foregroundColor: Colors.white,
              ),
            ),
          ),

          const SizedBox(height: 18),
          if (_searched && _results.isEmpty)
            Center(child: Text(_t('no_results'))),
          ..._groupedResultWidgets(),
          if (!_canSeeAll && _searched)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                widget.language == AppLanguage.english
                    ? 'Search by your name, phone, or registered company. Unverified recipient details remain masked. Invoice recovery needs at least the last 4 characters.'
                    : widget.language == AppLanguage.lao
                        ? 'ຄົ້ນຫາດ້ວຍຊື່, ເບີໂທ ຫຼື ບໍລິສັດທີ່ລົງທະບຽນ. ຂໍ້ມູນຜູ້ຮັບທີ່ຍັງບໍ່ຢືນຢັນຈະຖືກປິດບັງ. ຄົ້ນຫາເລກໃບຂົນສົ່ງດ້ວຍ 4 ຕົວທ້າຍຂຶ້ນໄປ.'
                        : '이름·전화번호와 등록된 회사명으로 조회합니다. 본인 확인 전 수취인 정보는 가려 표시하며, 송장번호 복구 검색은 뒤 4자리 이상을 입력하세요.',
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
            ),
          _unknownRecipientSection(),
        ],
          ),
          if (_searched)
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: _searchFixedBottomBar(),
            ),
        ],
      ),
    );
  }

  (String, String, String) _groupKey(Map<String, dynamic> row) {
    final route = '${row['route'] ?? ''}';
    final year = '${row['shipment_year'] ?? ''}';
    final voyage = '${row['voyage'] ?? ''}';
    if (widget.currentUser?.role != UserRole.member)
      return (route, year, voyage);
    final yearNumber = RegExp(r'^(\d{4})(?:년)?$').firstMatch(year.trim());
    return (
      RouteCatalog.keyFor(route.trim()),
      yearNumber?.group(1) ?? year.trim(),
      cargoResultVoyageKey(voyage),
    );
  }

  List<MapEntry<(String, String, String), List<Map<String, dynamic>>>>
  _resultGroups() {
    final map = <(String, String, String), List<Map<String, dynamic>>>{};
    for (final row in _results) {
      map.putIfAbsent(_groupKey(row), () => <Map<String, dynamic>>[]).add(row);
    }
    return map.entries.toList();
  }

  void _toggleGroup(List<Map<String, dynamic>> rows) {
    final ids = rows
        .where((row) => !_isLookupOnly(row))
        .map((r) => '${r['id']}')
        .toSet();
    setState(() {
      if (ids.isNotEmpty && _selectedIds.containsAll(ids)) {
        _selectedIds.removeAll(ids);
      } else {
        _selectedIds.addAll(ids);
      }
    });
  }

  bool _isOwnShipment(Map<String, dynamic> r) {
    final user = widget.currentUser;
    if (user == null) return false;
    if ('${r['customer_id'] ?? ''}' == user.id) return true;
    final n1 = '${r['consignee_name'] ?? ''}'.trim().toLowerCase();
    final n2 = user.name.trim().toLowerCase();
    if (n1.isNotEmpty && n2.isNotEmpty && n1 == n2) return true;
    String digits(String v) => v.replaceAll(RegExp(r'[^0-9]'), '');
    final p1 = digits('${r['consignee_phone'] ?? ''}');
    final p2 = digits(user.phone);
    return p1.length >= 8 && p2.length >= 8 &&
        p1.substring(p1.length - 8) == p2.substring(p2.length - 8);
  }

  Map<String, dynamic>? _trackingScheduleFor(Map<String, dynamic> cargo) =>
      CargoTracking.findSchedule(cargo, _trackingSchedules);

  Future<void> _showCargoTracking(Map<String, dynamic> cargo) async {
    await CargoTrackingDialog.show(
      context,
      cargo: cargo,
      language: widget.language,
      schedule: _trackingScheduleFor(cargo),
    );
  }

  Future<void> _showGroupFreight(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    try {
      final result = await FreightService.instance.calculate(rows);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(
                  '${_routeText(rows.first['route'])} · ${_localizedYearValue(rows.first['shipment_year'])} · ${_localizedVoyageValue(rows.first['voyage'])}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(_l('그룹 전체 운임')),
                const Divider(),
                ...result.lines.map((line) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${_l('박스번호')} ${line.boxNumber} · ${_l('송장번호')} ${line.invoiceNumber}'),
                      subtitle: Text(
                        '${_l('청구중량')} ${line.chargeableWeight.toStringAsFixed(2)}kg · ${_l('단가')} \$${line.rate.toStringAsFixed(2)}/kg',
                      ),
                      trailing: Text('\$${line.amountUsd.toStringAsFixed(2)}'),
                    )),
                const Divider(),
                Text('USD  ${result.totalUsd.toStringAsFixed(2)}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('KIP  ${MoneyFormat.kipNumber(result.totalKip)}'),
                Text('THB  ${MoneyFormat.thbNumber(result.totalThb)}'),
                Text('KRW  ${MoneyFormat.krwNumber(result.totalKrw)}'),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${_l('그룹 운임 계산 실패')}: $error')));
      }
    }
  }

  List<MapEntry<String, List<Map<String, dynamic>>>> _receiptGroups(
    List<Map<String, dynamic>> rows,
  ) {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final receipt = _isLookupOnly(row)
          ? '__invoice_suffix_${row['id']}'
          : '${row['receipt_number'] ?? ''}'.trim();
      map.putIfAbsent(receipt, () => <Map<String, dynamic>>[]).add(row);
    }
    final entries = map.entries.toList();
    int tailNumber(String value) {
      final m = RegExp(r'(\d+)\s*$').firstMatch(value);
      return m == null ? 999999 : int.tryParse(m.group(1)!) ?? 999999;
    }
    entries.sort((a, b) {
      final an = tailNumber(a.key);
      final bn = tailNumber(b.key);
      if (an != bn) return an.compareTo(bn);
      return a.key.compareTo(b.key);
    });
    return entries;
  }

  List<Widget> _groupedResultWidgets() {
    return _resultGroups().map((entry) {
      final rows = entry.value;
      final first = rows.first;
      final normalRows = rows
          .where((row) => !_isLookupOnly(row))
          .toList(growable: false);
      final ids = normalRows.map((r) => '${r['id']}').toSet();
      final all = ids.isNotEmpty && _selectedIds.containsAll(ids);
      return Card(
        margin: const EdgeInsets.only(bottom: 14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              color: AppColors.inputFill,
              child: Row(
                children: [
                  if (normalRows.isNotEmpty)
                    Checkbox(
                      value: all,
                      onChanged: (_) => _toggleGroup(normalRows),
                      visualDensity: VisualDensity.compact,
                    ),
                  Expanded(
                    child: Text(
                      '${_routeText(first['route'])} · ${_localizedYearValue(first['shipment_year'])} · ${_localizedVoyageValue(first['voyage'])}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.navyPrimary,
                      ),
                    ),
                  ),
                  if (normalRows.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _showGroupFreight(normalRows),
                      icon: const Icon(Icons.price_check_outlined, size: 17),
                      label: Text(_t('quote')),
                    ),
                ],
              ),
            ),
            if (widget.currentUser?.role == UserRole.member)
              ..._memberResultList(rows)
            else
              ..._receiptGroups(rows).map((e) => _receiptResultCard(e.value)),
          ],
        ),
      );
    }).toList();
  }

  Object _boxKey(Map<String, dynamic> row) => row['id']?.toString() ?? row;

  Object _memberRecipientKey(Map<String, dynamic> row) {
    if (row['invoice_suffix_match'] == true ||
        row['company_match'] == true ||
        row['recipient_unknown'] == true ||
        [
          'route',
          'shipment_year',
          'voyage',
        ].any((k) => '${row[k] ?? ''}'.trim().isEmpty) ||
        RegExp(
          r'^(x+|[-?*]+|unknown)$',
          caseSensitive: false,
        ).hasMatch('${row['voyage']}'.trim())) {
      return _boxKey(row);
    }
    return cargoResultRecipientKey(
          row['consignee_name'],
          row['consignee_phone'],
        ) ??
        _boxKey(row);
  }

  Iterable<Widget> _memberResultList(List<Map<String, dynamic>> rows) sync* {
    final customers = <Object, Map<String, List<Map<String, dynamic>>>>{};
    for (final receipt in _receiptGroups(rows)) {
      for (final row in receipt.value) {
        final customer = customers.putIfAbsent(
          _memberRecipientKey(row),
          () => {},
        );
        customer.putIfAbsent(receipt.key, () => []).add(row);
      }
    }
    for (final customer in customers.values) {
      final first = customer.values.first.first;
      final name = '${first['consignee_name'] ?? ''}'.trim();
      final phone = '${first['consignee_phone'] ?? ''}'.trim();
      yield Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 10,
            children: [
              Text(
                name.isEmpty ? '-' : name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(phone.isEmpty ? '-' : phone),
            ],
          ),
        ),
      );
      for (final entry in customer.entries) {
        // Show the recipient’s statement selection and total beside its first open box.
        var showedReceipt = false;
        for (final row in entry.value) {
          final open = _expandedBoxes.contains(_boxKey(row));
          final header = open && !showedReceipt
              ? _receiptHeader(entry.value, row)
              : null;
          if (open) showedReceipt = true;
          yield _boxSummary(row, receiptHeader: header);
        }
      }
    }
  }

  Widget _boxSummary(Map<String, dynamic> row, {Widget? receiptHeader}) {
    final id = _boxKey(row);
    final open = _expandedBoxes.contains(id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            key: id is String ? ValueKey('cargo-summary-$id') : ObjectKey(id),
            onTap: () => setState(() {
              if (!_expandedBoxes.remove(id)) _expandedBoxes.add(id);
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 2,
                      children: [
                        Text(
                          '${_l('화물번호')} ${row['box_number'] ?? '-'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text('${_l('송장번호')} ${row['invoice_number'] ?? '-'}'),
                      ],
                    ),
                  ),
                  RotatedBox(
                    quarterTurns: open ? 2 : 0,
                    child: const Icon(Icons.expand_more_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (receiptHeader != null) receiptHeader,
        if (open) _shipmentCard(row),
      ],
    );
  }

  Widget _receiptResultCard(List<Map<String, dynamic>> rows) => Container(
    margin: const EdgeInsets.fromLTRB(8, 8, 8, 10),
    decoration: BoxDecoration(
      border: Border.all(color: const Color(0xFFD7DEE7)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      children: [_receiptHeader(rows, rows.first), ...rows.map(_shipmentCard)],
    ),
  );

  Widget _receiptHeader(List<Map<String, dynamic>> rows, Map<String,dynamic> first) {
    final normalRows = rows
        .where((row) => !_isLookupOnly(row))
        .toList(growable: false);
    final ids = normalRows.map((r) => '${r['id']}').toSet();
    final all = ids.isNotEmpty && _selectedIds.containsAll(ids);
    final receipt = '${first['receipt_number'] ?? ''}'.trim();
    final zone = '${first['unloading_zone'] ?? ''}'.trim();
    final name = '${first['consignee_name'] ?? ''}'.trim();
    final company = _companyOf(first);
    final phone = '${first['consignee_phone'] ?? ''}'.trim();
    final totalQty = rows.fold<int>(
      0,
      (sum, r) => sum + (int.tryParse('${r['quantity'] ?? ''}') ?? 1),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (normalRows.isNotEmpty)
            Checkbox(
              value: all,
              onChanged: (_) => _toggleGroup(normalRows),
              visualDensity: VisualDensity.compact,
            ),
          Expanded(
            child: Wrap(
              spacing: 10,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$name / ${company.isEmpty ? '-' : company}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.navyPrimary,
                  ),
                ),
                Text(
                  phone.isEmpty ? '-' : phone,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.navyPrimary,
                  ),
                ),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: '${_l('영수번호/구획')}: ',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    TextSpan(
                      text: receipt.isEmpty ? '-' : receipt,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.navyPrimary,
                      ),
                    ),
                    const TextSpan(
                      text: ' / ',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    TextSpan(
                      text: _showZone ? (zone.isEmpty ? '-' : zone) : '-',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.navyPrimary,
                      ),
                    ),
                  ]),
                ),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: '${_l('총 개수')}: ',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    TextSpan(
                      text: '$totalQty${_l('개')}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.navyPrimary,
                      ),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _shipmentCard(Map<String, dynamic> r) {
    final id = '${r['id']}';
    final suffixResult = _isLookupOnly(r);
    final companyResult = r['company_match'] == true;
    if (suffixResult) {
      final pending = r['correction_pending'] == true;
      return Card(
        margin: const EdgeInsets.fromLTRB(4, 6, 4, 8),
        color: const Color(0xFFFFFBF2),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.verified_user_outlined,
                      size: 18, color: Colors.orange),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      r['contact_lookup'] == true && r['invoice_suffix_match'] != true
                          ? cargoContactText(widget.language, 'matched')
                          : r['direct_hit'] == false
                          ? cargoContactText(widget.language, 'related')
                          : companyResult
                          ? (widget.language == AppLanguage.english
                              ? 'Registered company match · recipient details masked'
                              : widget.language == AppLanguage.lao
                                  ? 'ກົງກັບບໍລິສັດທີ່ລົງທະບຽນ · ປິດບັງຂໍ້ມູນຜູ້ຮັບ'
                                  : '등록 회사명 일치 · 수취인 정보 가림')
                          : widget.language == AppLanguage.english
                          ? 'Invoice suffix match · recipient verification required'
                          : widget.language == AppLanguage.lao
                              ? 'ເລກໃບຂົນສົ່ງກົງກັນ · ຕ້ອງກວດຜູ້ຮັບ'
                              : '송장 뒷자리 일치 · 수취인 정보 확인 필요',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Colors.orange,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _row(_l('화물번호'), '${r['box_number'] ?? '-'}'),
              _row(_l('송장번호'), '${r['invoice_number'] ?? '-'}'),
              _row(_l('물류센터 입고일'), _dateOnly(r['received_at'])),
              ..._voyageDateRows(r),
              if (companyResult || r['contact_lookup'] == true) ...[
                _row(_l('이름'), '${r['consignee_name'] ?? '-'}'),
                _row(_l('연락처'), '${r['consignee_phone'] ?? '-'}'),
              ],
              if (r['contact_lookup'] == true)
                _row(_l('상태'), r['status'] == 'registered' ? _l('등록 완료') : '${r['status'] ?? '-'}'),
              if (!companyResult && r['invoice_suffix_match'] == true && r['direct_hit'] != false) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: pending ? null : () => _requestInvoiceCorrection(r),
                    icon: Icon(pending ? Icons.hourglass_top : Icons.fact_check_outlined),
                    label: Text(
                      pending
                          ? (widget.language == AppLanguage.english
                              ? 'Administrator review pending'
                              : widget.language == AppLanguage.lao
                                  ? 'ລໍຖ້າຜູ້ບໍລິຫານກວດ'
                                  : '관리자 확인 대기 중')
                          : (widget.language == AppLanguage.english
                              ? 'Request my cargo verification'
                              : widget.language == AppLanguage.lao
                                  ? 'ຂໍກວດສິນຄ້າຂອງຂ້ອຍ'
                                  : '본인 화물 확인·정정 요청'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final quantity = int.tryParse('${r['quantity'] ?? ''}') ?? 1;
    final receivedDate = _dateOnly(r['received_at']);
    final length = _naturalNumber(r['length_cm']);
    final height = _naturalNumber(r['height_cm']);
    final width = _naturalNumber(r['width_cm']);
    final size = '$length × $height × $width cm';
    final trackingSchedule = _trackingScheduleFor(r);
    final trackingSummary = trackingSchedule == null
        ? CargoTrackingLabels.text(widget.language, 'notLinkedShort')
        : CargoTrackingLabels.summary(widget.language, trackingSchedule);

    return InkWell(
      onTap: () => _toggle(id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: _selectedIds.contains(id),
              onChanged: (_) => _toggle(id),
              visualDensity: VisualDensity.compact,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _row(_l('화물번호'), '${r['box_number'] ?? ''}'),
                  _row(_l('송장번호'), '${r['invoice_number'] ?? ''}'),
                  if (widget.currentUser?.role == UserRole.staff && _staffInvoiceSuffix(r).isNotEmpty)
                    TextButton(
                      onPressed: r['correction_pending'] == true ? null : () => _requestInvoiceCorrection(r),
                      child: Text(_staffCorrectionLabel),
                    ),
                  _row(_l('화물개수'), '$quantity${_l('개')}'),
                  _row(
                    _l('무게 / 크기'),
                    '${_weightOneDecimal(r['weight_kg'])} kg / $size',
                  ),
                  _row(_l('물류센터 입고일'), receivedDate),
                  ..._voyageDateRows(r),
                  _row(
                    CargoTrackingLabels.text(widget.language, 'current'),
                    trackingSummary,
                  ),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: () => _showCargoTracking(r),
                    icon: const Icon(Icons.route_outlined, size: 17),
                    label: Text(
                      CargoTrackingLabels.text(widget.language, 'title'),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.navyPrimary,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
  String _weightOneDecimal(dynamic value) {
    final text = '${value ?? ''}'.trim();
    final number = double.tryParse(text);
    return number == null ? (text.isEmpty ? '-' : text) : number.toStringAsFixed(1);
  }

  String _naturalNumber(dynamic value) {
    final text = '${value ?? ''}'.trim();
    final number = double.tryParse(text);
    return number == null ? (text.isEmpty ? '-' : text) : number.round().toString();
  }
  List<Widget> _voyageDateRows(Map<String, dynamic> row) {
    final dates = row['voyage_dates'];
    if (dates is! Map) return const [];
    if (dates['unavailable'] == true) return [_row(_l('항차 일정'), _l('일정 조회 일시 불가'))];
    final arrival = dates['arrived_on'] ?? dates['estimated_arrival'];
    final dispatch = dates['dispatched_on'] ?? dates['estimated_dispatch'];
    final listed = dates['listed'] == true;
    return [
      _row(_l(dates['arrived_on'] == null && dates['estimated_arrival'] != null ? '라오스 도착 예정일' : '라오스 도착일'),
          arrival?.toString() ?? _l(listed && dates['dispatched_on'] == null ? '진행 중' : '기록 없음')),
      _row(_l(dates['dispatched_on'] == null && dates['estimated_dispatch'] != null ? '라오스 출고 예정일' : '라오스 출고일'),
          dispatch?.toString() ?? _l(listed || dates['arrived_on'] != null ? '미확인' : '기록 없음')),
    ];
  }

  String _dateOnly(dynamic value) {
    final text = '${value ?? ''}'.trim();
    if (text.isEmpty) return _l('미등록');
    return text.length > 10 ? text.substring(0, 10) : text;
  }

  String _companyOf(Map<String, dynamic> row) {
    for (final key in const ['consignee_company', 'company_name', 'company']) {
      final value = '${row[key] ?? ''}'.trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  }
  String _voyageLabel(dynamic value) {
    final text = '${value ?? ''}'.trim();
    if (text.isEmpty) return '';
    return text.endsWith('항차') ? text : '$text항차';
  }

  String _localizedYearValue(dynamic value) {
    return ShipmentPeriodLabels.year(value, widget.language);
  }

  String _localizedVoyageValue(dynamic value) {
    return ShipmentPeriodLabels.voyage(value, widget.language);
  }

  InputDecoration _dropDecoration(String label, IconData icon) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: AppColors.textSecondary),
        filled: true,
        fillColor: AppColors.inputFill,
        border: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(10),
        ),
      );

  Widget _input(TextEditingController controller, String hint, IconData icon,
          {TextInputType type = TextInputType.text}) =>
      TextField(
        controller: controller,
        keyboardType: type,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _submitSearch(),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: Icon(icon),
          filled: true,
          fillColor: AppColors.inputFill,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
      );

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 88,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
}

class _LoginRequiredView extends StatelessWidget {
  const _LoginRequiredView({
    required this.language,
    this.onLogin,
  });
  final AppLanguage language;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline,
                  size: 58, color: AppColors.navyPrimary),
              const SizedBox(height: 14),
              Text(AppStrings.get(language, 'login_required'),
                  style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.navyPrimary)),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: onLogin,
                icon: const Icon(Icons.login),
                label: Text(AppStrings.get(language, 'login')),
              ),
            ],
          ),
        ),
      );
}

class ShipmentSearchScreen extends StatelessWidget {
  const ShipmentSearchScreen({
    super.key,
    this.language = AppLanguage.korean,
    this.currentUser,
  });
  final AppLanguage language;
  final AppUser? currentUser;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.background,
        body: ShipmentSearchBody(
          language: language,
          isLoggedIn: currentUser != null,
          currentUser: currentUser,
        ),
      );
}


