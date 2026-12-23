import 'package:flutter/material.dart';

import '../core/app_language.dart';

typedef _Row = Map<String, dynamic>;

class CustomerShipmentLinkScreen extends StatefulWidget {
  const CustomerShipmentLinkScreen({
    super.key, required this.targetId, required this.language, required this.request,
  });

  final String targetId;
  final AppLanguage language;
  final Future<_Row> Function(String, _Row) request;

  static String title(AppLanguage language) => switch (language) {
    AppLanguage.korean => '항차 화물 연결',
    AppLanguage.english => 'Link voyage cargo',
    AppLanguage.lao => 'ເຊື່ອມສິນຄ້າຕາມຖ້ຽວ',
  };

  static String saved(AppLanguage language, int count) => switch (language) {
    AppLanguage.korean => '화물 $count건을 연결했습니다.',
    AppLanguage.english => 'Cargo records linked: $count',
    AppLanguage.lao => 'ເຊື່ອມສິນຄ້າແລ້ວ $count ລາຍການ',
  };

  @override
  State<CustomerShipmentLinkScreen> createState() => _CustomerShipmentLinkState();
}

class _CustomerShipmentLinkState extends State<CustomerShipmentLinkScreen> {
  final _search = TextEditingController();
  _Row? _target;
  List<_Row> _items = [];
  String? _message;
  bool _busy = false, _confirming = false, _more = false;
  static const _bold = TextStyle(fontWeight: FontWeight.bold);

  String _t(String ko, String en, String lo) => switch (widget.language) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };

  String _reason(dynamic reason) => switch (reason) {
    'locked' => _t('화물 또는 번호가 잠겨 있습니다.', 'Cargo or number locked.', 'ສິນຄ້າ ຫຼື ເລກຖືກລັອກ.'),
    'pending' => _t('승인 대기 중입니다.', 'Pending approval.', 'ລໍຖ້າອະນຸມັດ.'),
    'conflict' => _t('다른 고객 ID와 충돌합니다.', 'Conflicting customer ID.', 'ຂັດແຍ້ງກັບ ID ລູກຄ້າອື່ນ.'),
    'number' => _t('명세서 번호를 확인하세요.', 'Check the statement number.', 'ກວດສອບເລກໃບລາຍການ.'),
    'linked' => _t('이미 연결되어 있습니다.', 'Already linked.', 'ເຊື່ອມແລ້ວ.'),
    'busy' => _t('다른 작업이 진행 중입니다. 다시 조회하세요.', 'Another edit is in progress. Search again.', 'ກຳລັງແກ້ໄຂ. ກະລຸນາຄົ້ນຫາໃໝ່.'),
    'dependent' => _t('기존 명세서에 연결된 자료를 확인하세요.', 'Check records linked to the statement.', 'ກວດຂໍ້ມູນທີ່ເຊື່ອມກັບໃບລາຍການ.'),
    _ => _t('연결할 수 없는 자료입니다.', 'Link unavailable.', 'ບໍ່ສາມາດເຊື່ອມໄດ້.'),
  };

  String _failure(Object error) {
    if ('$error'.contains('MATCH_BUSY')) return _reason('busy');
    if ('$error'.contains('MATCH_STALE')) {
      return _t('자료가 변경됐습니다. 다시 조회하세요.', 'Records changed. Search again.', 'ຂໍ້ມູນປ່ຽນແລ້ວ. ຄົ້ນຫາໃໝ່.');
    }
    return _t('처리 결과를 확인할 수 없습니다. 다시 조회하세요.',
      'Could not verify the result. Search again.', 'ບໍ່ສາມາດກວດສອບຜົນໄດ້. ຄົ້ນຫາໃໝ່.');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || _confirming) return;
    if (_target != null) FocusScope.of(context).unfocus();
    setState(() { _busy = true; _items = []; _message = null; _more = false; });
    try {
      final data = await widget.request('admin_customer_shipment_matches', {
        'p_target': widget.targetId, 'p_query': _search.text.trim(),
      });
      if (!mounted) return;
      final target = _Row.from(data['target'] as Map);
      if (target['id'] != widget.targetId) throw StateError('MATCH_STALE');
      _target = target;
      _items = (data['items'] as List).map((v) => _Row.from(v as Map)).toList();
      _more = data['more'] == true;
    } catch (error) {
      _target = null;
      _message = _failure(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _values(dynamic values, String fallback) =>
      (values as List?)?.isNotEmpty == true ? (values as List).join(', ') : fallback;

  bool _allowed(_Row item) {
    final ids = item['ids'];
    return item['reason'] == null && item['token'] is String && (item['token'] as String).isNotEmpty &&
      ids is List && ids.isNotEmpty && ids.length == item['count'] &&
      ids.every((id) => id is int && id > 0) && ids.toSet().length == ids.length;
  }

  String get _targetLabel => [_target?['code'], _target?['name'], _target?['phone']]
    .whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  Widget _preview(_Row item) {
    final count = item['count'];
    final from = _values(item['from_codes'], _t('미연결', 'Unlinked', 'ບໍ່ໄດ້ເຊື່ອມ'));
    final before = _values(item['before_numbers'], '—');
    final after = item['after_number'] ?? '—';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text("${item['route']} · ${item['year']} · V${item['voyage']}", style: _bold),
      Text("${item['name']} · ${item['phone']}"),
      Text("${_t('화물', 'Cargo', 'ສິນຄ້າ')} ($count) · ${_values(item['boxes'], '—')}"),
      const Divider(),
      Text("${_t('현재 ID · 명세서', 'Current ID · statement', 'ID ປັດຈຸບັນ · ໃບລາຍການ')}\n$from · $before"),
      Text("${_t('연결할 ID · 명세서', 'Target ID · statement', 'ID ໃໝ່ · ໃບລາຍການ')}\n${_target?['code']} · $after", style: _bold),
      if (item['exact'] != true)
        Text(_t('등록 이름 또는 연락처가 다릅니다. 같은 고객인지 확인하세요.',
          'The name or phone differs. Verify the customer.',
          'ຊື່ ຫຼື ເບີໂທຕ່າງກັນ. ກວດວ່າເປັນລູກຄ້າຄົນດຽວກັນ.'),
          style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold)),
    ]);
  }

  Future<void> _confirm(_Row item) async {
    if (_busy || _confirming || !_allowed(item)) return;
    _confirming = true;
    FocusScope.of(context).unfocus();
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(_t('화물 연결 확인', 'Confirm cargo link', 'ຢືນຢັນການເຊື່ອມ')),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_targetLabel, style: _bold),
        const Divider(),
        _preview(item),
        const SizedBox(height: 12),
        Text(_t('이 항차에서 위 이름·연락처에 해당하는 화물 전체를 연결합니다. 고객을 통합하거나 등록 정보를 바꾸지 않습니다.',
          'Link all listed cargo with this name and phone on this voyage. Customers stay separate and their registered details are unchanged.',
          'ເຊື່ອມສິນຄ້າທັງໝົດທີ່ມີຊື່ ແລະ ເບີນີ້ໃນຖ້ຽວນີ້. ບໍ່ລວມລູກຄ້າ ຫຼື ປ່ຽນຂໍ້ມູນລົງທະບຽນ.')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(_t('취소', 'Cancel', 'ຍົກເລີກ'))),
        FilledButton(onPressed: () => Navigator.pop(dialog, true),
          child: Text(_t('이 항차에 연결', 'Link this voyage', 'ເຊື່ອມຖ້ຽວນີ້'))),
      ],
    ));
    _confirming = false;
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final data = await widget.request('admin_link_customer_shipments', {
        'p_target': widget.targetId, 'p_ids': List<int>.from(item['ids'] as List), 'p_token': item['token'],
      });
      if (!mounted) return;
      final count = data['count'] as int;
      if (count != item['count']) throw StateError('MATCH_STALE');
      Navigator.of(context).pop(count);
    } catch (error) {
      if (mounted) setState(() {
        _message = _failure(error);
        _busy = false;
        _items = [];
        _more = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final search = _t('조회', 'Search', 'ຄົ້ນຫາ');
    return PopScope(
      canPop: !_busy || _items.isEmpty,
      child: Scaffold(
        appBar: AppBar(title: Text(CustomerShipmentLinkScreen.title(widget.language))),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(12), children: [
          if (_target != null) Text(_targetLabel, style: _bold),
          const SizedBox(height: 8),
          TextField(
            controller: _search, enabled: !_busy, onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              labelText: _t('입고 이름 · 전화번호 · 화물번호 · 송장번호',
                'Name, phone, box or invoice', 'ຊື່ · ເບີໂທ · ເລກກ່ອງ · ເລກໃບສົ່ງ'),
              helperText: _t('빈칸으로 조회하면 등록 이름과 연락처로 찾습니다.',
                'Leave blank for the registered name and phone.',
                'ປ່ອຍວ່າງເພື່ອຄົ້ນຫາຕາມຊື່ ແລະ ເບີທີ່ລົງທະບຽນ.'),
              helperMaxLines: 3, border: const OutlineInputBorder(),
            ),
          ),
          FilledButton(onPressed: _busy ? null : _load, child: Text(search)),
          if (_busy) const LinearProgressIndicator()
          else if (_message != null) Text(_message!)
          else if (_items.isEmpty) Text(_t('조회된 화물이 없습니다.', 'No cargo found.', 'ບໍ່ພົບສິນຄ້າ.')),
          if (_more) Text(_t('일부 결과만 표시합니다. 검색어를 구체적으로 입력하세요.',
            'More results available. Narrow your search.', 'ມີຜົນເພີ່ມເຕີມ. ລະບຸຄຳຄົ້ນຫາໃຫ້ລະອຽດ.')),
          for (final item in _items)
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _preview(item),
                const SizedBox(height: 8),
                if (_allowed(item))
                  OutlinedButton(onPressed: _busy ? null : () => _confirm(item),
                    child: Text(_t('연결 검토', 'Review link', 'ກວດການເຊື່ອມ')))
                else Text(_reason(item['reason']), style: _bold),
              ],
            ))),
        ])),
      ),
    );
  }
}
