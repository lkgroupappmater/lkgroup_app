import 'package:flutter/material.dart';

import '../core/app_language.dart';

typedef _Row = Map<String, dynamic>;

/// The server, not this screen, owns matching, authorization and stale checks.
class MemberCustomerLinkScreen extends StatefulWidget {
  const MemberCustomerLinkScreen({
    super.key,
    required this.profileId,
    required this.language,
    required this.request,
  });

  final String profileId;
  final AppLanguage language;
  final Future<_Row> Function(String, _Row) request;

  static String title(AppLanguage language) => switch (language) {
    AppLanguage.korean => '고객 ID 연결',
    AppLanguage.english => 'Link customer ID',
    AppLanguage.lao => 'ເຊື່ອມ ID ລູກຄ້າ',
  };

  static String saved(AppLanguage language) => switch (language) {
    AppLanguage.korean => '회원의 고객 ID를 연결했습니다.',
    AppLanguage.english => 'Customer ID linked to the member.',
    AppLanguage.lao => 'ເຊື່ອມ ID ລູກຄ້າກັບສະມາຊິກແລ້ວ.',
  };

  static String phoneHelp(AppLanguage language) => switch (language) {
    AppLanguage.korean => '여러 번호는 / 로 구분하세요. 라오스 휴대폰은 020부터 입력하세요.',
    AppLanguage.english => 'Separate phone numbers with /. Include 020 for Lao mobile numbers.',
    AppLanguage.lao => 'ແຍກແຕ່ລະເບີດ້ວຍ /. ເບີມືຖືລາວໃຫ້ໃສ່ 020 ນຳໜ້າ.',
  };

  @override
  State<MemberCustomerLinkScreen> createState() => _MemberCustomerLinkState();
}

class _MemberCustomerLinkState extends State<MemberCustomerLinkScreen> {
  final _query = TextEditingController();
  _Row? _member, _current;
  List<_Row> _choices = [];
  bool _loading = false, _saving = false, _confirming = false, _more = false;
  String? _message;
  bool get _busy => _loading || _saving || _confirming;
  static const _bold = TextStyle(fontWeight: FontWeight.bold);

  String _t(String ko, String en, String lo) => switch (widget.language) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  String _memberLabel(_Row m) => [m['name'], m['phone'], m['company']]
      .whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');

  String _customerLabel(_Row? c) => c == null
      ? _t('미연결', 'Unlinked', 'ຍັງບໍ່ເຊື່ອມ')
      : [c['code'], c['name'], c['phone']].whereType<String>()
          .where((s) => s.trim().isNotEmpty).join(' · ');

  String _failure(Object error) {
    if ('$error'.contains('MATCH_STALE')) {
      return _t('정보가 변경됐습니다. 다시 조회하세요.', 'Details changed. Search again.', 'ຂໍ້ມູນປ່ຽນແລ້ວ. ກະລຸນາຄົ້ນຫາໃໝ່.');
    }
    if ('$error'.contains('MATCH_BUSY')) {
      return _t('다른 작업이 진행 중입니다. 잠시 후 다시 조회하세요.',
          'Another update is in progress. Search again shortly.', 'ກຳລັງອັບເດດ. ກະລຸນາຄົ້ນຫາໃໝ່ພາຍຫຼັງ.');
    }
    return _t('연결 상태를 확인할 수 없습니다. 다시 조회하세요.',
        'Could not verify the link. Search again.', 'ກວດກາການເຊື່ອມບໍ່ໄດ້. ກະລຸນາຄົ້ນຫາໃໝ່.');
  }

  void _clear(String? message) {
    _message = message;
    _choices = [];
    _more = false;
  }

  Future<void> _load() async {
    if (_busy) return;
    if (_member != null) FocusScope.of(context).unfocus();
    setState(() { _loading = true; _clear(null); });
    try {
      final data = await widget.request('admin_member_customer_candidates', {
        'p_member': widget.profileId, 'p_query': _query.text.trim(),
      });
      if (!mounted) return;
      final member = _Row.from(data['member'] as Map);
      if (member['id'] != widget.profileId) throw StateError('MATCH_STALE');
      _member = member;
      _current = data['current'] == null ? null : _Row.from(data['current'] as Map);
      _choices = (data['candidates'] as List).map((v) => _Row.from(v as Map)).toList();
      _more = data['more'] == true;
    } catch (error) {
      if (!mounted) return;
      _member = _current = null;
      _clear(_failure(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _selectable(_Row c) {
    final id = c['id'], token = c['token'], code = c['code'];
    return _member != null && id is String && id.isNotEmpty && (id != _current?['id'] || c['reconfirm'] == true) &&
        code is String && code.trim().isNotEmpty && token is String && token.trim().isNotEmpty;
  }

  Widget _details(_Row c) {
    final short = c['short_phone'] == true;
    final name = c['name_match'] == true, phone = c['phone_match'] == true;
    final others = c['other_members'] as int? ?? 0;
    final shipments = c['shipment_count'] as int? ?? 0;
    final warning = TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold);
    final signals = [
      if (name) _t('이름 일치', 'Name match', 'ຊື່ກົງກັນ'),
      if (short) _t('라오스 번호 8자리 일치', '8 Lao phone digits match', 'ເບີລາວກົງກັນ 8 ຕົວເລກ')
      else if (phone) _t('전화번호 일치', 'Phone match', 'ເບີໂທກົງກັນ'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_customerLabel(c), style: _bold),
      Text([
        if (signals.isNotEmpty) signals.join(' · ')
        else _t('직접 검색한 ID', 'Manual selection', 'ID ທີ່ຄົ້ນຫາເອງ'),
        _t('화물 $shipments건', 'Shipments: $shipments', 'ສິນຄ້າ $shipments ລາຍການ'),
      ].join(' · ')),
      if (!name || !phone || short)
        Text(_t('등록 정보가 완전히 일치하지 않습니다. 본인 여부를 확인하세요.',
            'Partial or no match. Verify the member before linking.',
            'ຂໍ້ມູນບໍ່ກົງກັນທັງໝົດ. ກະລຸນາກວດສອບຕົວຕົນ.'), style: warning),
      if (others > 0)
        Text(_t('다른 회원 $others명도 이 ID에 연결되어 있습니다.',
            'Other members linked to this ID: $others', 'ມີສະມາຊິກອື່ນ $others ຄົນເຊື່ອມກັບ ID ນີ້ແລ້ວ.'), style: warning),
    ]);
  }

  Future<void> _confirm(_Row c) async {
    if (_busy || !_selectable(c)) return;
    _confirming = true;
    FocusScope.of(context).unfocus();
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(_t('고객 ID 연결 확인', 'Confirm customer ID', 'ຢືນຢັນ ID ລູກຄ້າ')),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_memberLabel(_member!), style: _bold),
        const Divider(),
        Text(_t('변경 전', 'Before', 'ກ່ອນປ່ຽນ')),
        Text(_customerLabel(_current)),
        const Divider(),
        Text(_t('변경 후', 'After', 'ຫຼັງປ່ຽນ')),
        _details(c),
        const SizedBox(height: 12),
        Text(_t('이 회원의 고객 ID 연결만 변경합니다. 고객 통합, 화물·명세서 수정, 조회 권한 변경은 없습니다.',
            'Only this member’s link changes. Customer records remain separate. Shipments, statements and access rights stay unchanged.',
            'ປ່ຽນສະເພາະ ID ທີ່ເຊື່ອມກັບສະມາຊິກນີ້. ບໍ່ລວມລູກຄ້າ ຫຼື ປ່ຽນສິນຄ້າ, ໃບລາຍການ ແລະ ສິດເຂົ້າເບິ່ງ.')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(_t('취소', 'Cancel', 'ຍົກເລີກ'))),
        FilledButton(onPressed: () => Navigator.pop(dialog, true),
            child: Text(_t('연결 승인', 'Approve link', 'ອະນຸມັດການເຊື່ອມ'))),
      ],
    ));
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || !_choices.contains(c)) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.request('admin_link_member_customer', {
        'p_member': widget.profileId, 'p_customer': c['id'], 'p_token': c['token'],
      });
      if (!mounted) return;
      if (saved['status'] != 'linked' || saved['code'] != c['code']) throw StateError('MATCH_STALE');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() {
        _saving = false;
        _current = _member = null;
        _clear(_failure(error));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final search = _t('조회', 'Search', 'ຄົ້ນຫາ');
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: Text(MemberCustomerLinkScreen.title(widget.language))),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(12), children: [
          if (_member != null) ...[
            Text(_memberLabel(_member!), style: _bold),
            Text('${_t('현재 연결', 'Current link', 'ເຊື່ອມຢູ່')} · ${_customerLabel(_current)}'),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _query, enabled: !_busy,
            onSubmitted: (_) => _load(),
            onChanged: (_) => setState(() => _clear(_t('조회 버튼을 눌러 주세요.', 'Tap Search.', 'ກົດຄົ້ນຫາ.'))),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: _t('고객 ID · 이름 · 전화번호', 'Customer ID, name or phone', 'ID ລູກຄ້າ, ຊື່ ຫຼື ເບີໂທ'),
              helperText: _t('빈칸으로 조회하면 회원 이름 또는 전화번호로 후보를 찾습니다.',
                  'Leave blank for suggestions by member name or phone.',
                  'ເວັ້ນວ່າງເພື່ອຄົ້ນຫາຕາມຊື່ ຫຼື ເບີໂທຂອງສະມາຊິກ.'),
              helperMaxLines: 4,
            ),
          ),
          FilledButton(onPressed: _busy ? null : _load, child: Text(search)),
          if (_saving || _loading) const LinearProgressIndicator()
          else if (_message != null) Text(_message!)
          else if (_choices.isEmpty) Text(_t('후보가 없습니다. 고객 ID나 다른 이름으로 조회하세요.',
              'No candidates. Search by customer ID or another name.', 'ບໍ່ພົບຕົວເລືອກ. ລອງຄົ້ນຫາດ້ວຍ ID ຫຼື ຊື່ອື່ນ.')),
          if (_more) Text(_t('일부 결과만 표시합니다. 검색어를 구체적으로 입력하세요.',
              'More results available. Narrow your search.', 'ມີຜົນເພີ່ມເຕີມ. ກະລຸນາລະບຸຄຳຄົ້ນຫາເພີ່ມ.')),
          for (final c in _choices)
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _details(c),
                if (_selectable(c)) OutlinedButton(
                  onPressed: _busy ? null : () => _confirm(c),
                  child: Text(_t('연결 검토', 'Review link', 'ກວດການເຊື່ອມ')),
                ) else Text(c['id'] == _current?['id']
                  ? _t('현재 연결됨', 'Already linked', 'ເຊື່ອມແລ້ວ')
                  : _t('연결할 수 없는 ID', 'Link unavailable', 'ເຊື່ອມບໍ່ໄດ້')),
              ],
            ))),
        ])),
      ),
    );
  }
}
