import 'package:flutter/material.dart';

import '../core/app_language.dart';
import '../widgets/delivery_match_candidate.dart';

typedef _Row = Map<String, dynamic>;

/// The caller binds all three RPCs to the voyage and the signed-in operator.
class DeliveryReviewHistoryScreen extends StatefulWidget {
  const DeliveryReviewHistoryScreen({
    super.key, required this.language, required this.scope, required this.request,
  });
  final AppLanguage language;
  final String scope;
  final Future<dynamic> Function(String, Map<String, dynamic>) request;

  static String title(AppLanguage language) => switch (language) {
    AppLanguage.korean => '처리 이력',
    AppLanguage.english => 'Review history',
    AppLanguage.lao => 'ປະຫວັດການກວດສອບ',
  };

  @override
  State<DeliveryReviewHistoryScreen> createState() => _DeliveryReviewHistoryState();
}

class _DeliveryReviewHistoryState extends State<DeliveryReviewHistoryScreen> {
  String _text(String ko, String en, String lo) => switch (widget.language) {
    AppLanguage.korean => ko,
    AppLanguage.english => en,
    AppLanguage.lao => lo,
  };
  List<_Row> _events = [];
  String _query = '', _error = '';
  bool _loading = true, _busy = false, _requesting = false, _canEdit = false;
  static const _bold = TextStyle(fontWeight: FontWeight.bold);

  List<_Row> _rows(dynamic value) =>
      (value as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();

  String _time(dynamic raw) {
    final stamp = DateTime.tryParse('$raw')?.toUtc().add(const Duration(hours: 7));
    if (stamp == null) return _text('시각 미기록', 'Time unavailable', 'ບໍ່ມີເວລາ');
    return stamp.toIso8601String().substring(0, 19).replaceAll('T', ' ');
  }

  String _action(_Row event) => switch (event['action']) {
    'approve' => _text('승인', 'Approved', 'ອະນຸມັດ'),
    'exclude' => _text('제외', 'Excluded', 'ຍົກເວັ້ນ'),
    'reopen' => _text('결정 취소', 'Decision undone', 'ຍົກເລີກການຕັດສິນ'),
    'superseded' => _text('선택 변경', 'Replaced', 'ປ່ຽນທາງເລືອກ'),
    _ => '—',
  };

  String _incoming(_Row e) => [
    e['name'], ...(e['customer_codes'] as List? ?? []),
    ...(e['receipt_numbers'] as List? ?? []), e['phone'],
  ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

  bool _matches(_Row e) {
    String key(String v) => v.toLowerCase().replaceAll(RegExp(r'[\s-]'), '');
    if (_query.isEmpty) return true;
    final q = key(_query);
    return [_incoming(e), e['actor'], _action(e), _time(e['reviewed_at']),
      for (final item in [e['candidate'], e['previous']])
        if (item is Map) ...[item['name'], item['receiver'], item['phone'],
          item['delivery_no'], ...(item['customer_codes'] as List? ?? [])],
    ].where((v) => v != null).any((v) => key('$v').contains(q));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = ''; });
    try {
      final data = await widget.request('admin_delivery_review_history', {});
      if (!mounted) return;
      // The server sorts timestamp ties using the sequence of the audit log.
      _events = _rows(data['items']);
      _canEdit = data['can_edit'] == true;
    } catch (_) {
      if (!mounted) return;
      _canEdit = false;
      _events = [];
      _error = _text('이력을 불러오지 못했습니다. 새로고침해 주세요.',
          'Could not load history. Please refresh.', 'ໂຫຼດປະຫວັດບໍ່ໄດ້ ກະລຸນາໂຫຼດໃໝ່');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _details(dynamic candidate) => candidate is Map
      ? DeliveryMatchCandidate(language: widget.language, candidate: Map<String, dynamic>.from(candidate))
      : Text(_text('배송 정보 미기록', 'Delivery details unavailable', 'ບໍ່ມີຂໍ້ມູນການຈັດສົ່ງ'));

  Widget _card(_Row e) {
    final current = e['is_current'] == true;
    final editable = current && _canEdit && e['id'] != null &&
        (e['action'] == 'approve' || e['action'] == 'exclude');
    return Card(child: Padding(padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text([
          _action(e),
          if (current) _text('현재 결정', 'Current', 'ປັດຈຸບັນ')
          else _text('이전 기록', 'Past event', 'ລາຍການກ່ອນ'),
          if (e['legacy'] == true) _text('기존 자료', 'Prior record', 'ຂໍ້ມູນເດີມ'),
        ].join(' · '), style: _bold.copyWith(color: Theme.of(context).colorScheme.primary)),
        Text("${_time(e['reviewed_at'])} · ${e['actor'] ?? _text('처리자 미기록', 'Operator unavailable', 'ບໍ່ມີຊື່ຜູ້ດຳເນີນງານ')}"),
        const SizedBox(height: 8),
        Text(_incoming(e), style: _bold),
        const Divider(),
        if (e['previous'] != null) ...[
          Text(_text('변경 전', 'Before', 'ກ່ອນປ່ຽນ')),
          _details(e['previous']),
          const Divider(),
          Text(_text('변경 후', 'After', 'ຫຼັງປ່ຽນ')),
        ],
        if (e['candidate'] != null || e['previous'] == null) _details(e['candidate']),
        if (editable) Align(alignment: Alignment.centerRight, child: OutlinedButton.icon(
          onPressed: _busy ? null : () => _edit(e),
          icon: const Icon(Icons.edit_outlined),
          label: Text(_text('수정', 'Edit', 'ແກ້ໄຂ')),
        )),
      ]),
    ));
  }

  String get _undo => _text('결정 취소 · 다시 검토', 'Undo and review again', 'ຍົກເລີກ ແລະ ກວດຄືນ');

  Future<_Row?> _choose(_Row event, List<_Row> options, dynamic approved, List excluded) {
    return showModalBottomSheet<_Row>(
      context: context, useSafeArea: true, isScrollControlled: true, showDragHandle: true,
      builder: (sheet) => FractionallySizedBox(heightFactor: .85, child: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(widget.scope, style: _bold),
          Text(_incoming(event)),
          TextButton.icon(onPressed: () => Navigator.pop(sheet, <String, dynamic>{}),
            icon: const Icon(Icons.undo), label: Text(_undo)),
          for (final c in options) ...[
            const Divider(),
            if (excluded.contains(c['id']))
              Text(_text('제외한 후보', 'Excluded candidate', 'ຕົວເລືອກທີ່ຍົກເວັ້ນ'), style: _bold),
            _details(c),
            if (c['id'] == approved)
              Text(_text('현재 승인', 'Currently approved', 'ອະນຸມັດແລ້ວ'), style: _bold)
            else if (c['id'] != null)
              OutlinedButton(onPressed: () => Navigator.pop(sheet, c),
                child: Text(_text('이 배송지 선택', 'Select this delivery', 'ເລືອກທີ່ຈັດສົ່ງນີ້'))),
          ],
        ]),
      )),
    );
  }

  Future<bool?> _confirm(_Row event, _Row choice, _Row? approved) {
    final undo = choice.isEmpty;
    return showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text(_text('배송 매칭 변경 확인', 'Confirm delivery change', 'ຢືນຢັນປ່ຽນການຈັດສົ່ງ')),
      content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.scope, style: _bold), Text(_incoming(event)),
        const Divider(),
        Text("${_text('변경 전', 'Before', 'ກ່ອນປ່ຽນ')} · ${_action(event)}", style: _bold),
        _details(event['candidate']),
        if (!undo && approved != null && approved['id'] != event['candidate']?['id']) ...[
          Text(_text('교체될 승인 배송지', 'Replaces approved delivery', 'ປ່ຽນແທນທີ່ອະນຸມັດແລ້ວ'), style: _bold),
          _details(approved),
        ],
        const Divider(),
        if (undo) ...[
          Text(_undo, style: _bold),
          Text(_text('이 결정만 취소하고 자동 매칭을 다시 적용합니다. 다른 제외 내역은 유지됩니다.',
            'Only this decision will be removed. Matching runs again and other exclusions remain.',
            'ຍົກເລີກສະເພາະການຕັດສິນນີ້ ແລະ ຈັບຄູ່ໃໝ່. ລາຍການຍົກເວັ້ນອື່ນຍັງຢູ່.')),
        ] else ...[
          Text(_text('변경 후 · 승인', 'After · Approve', 'ຫຼັງປ່ຽນ · ອະນຸມັດ'), style: _bold),
          _details(choice),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(_text('취소', 'Cancel', 'ຍົກເລີກ'))),
        FilledButton(onPressed: () => Navigator.pop(dialog, true),
          child: Text(_text('이 항차에 적용', 'Apply to this voyage', 'ນຳໃຊ້ກັບຖ້ຽວນີ້'))),
      ],
    ));
  }

  Future<void> _edit(_Row event) async {
    if (_busy || !_canEdit || event['is_current'] != true) return;
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _requesting = true; });
    late String message;
    try {
      final params = {'p_event_id': event['id']};
      final data = await widget.request('admin_delivery_review_options', params);
      if (!mounted) return;
      setState(() => _requesting = false);
      final options = _rows(data['candidates']);
      final token = data['token'];
      if (token is! String || token.isEmpty) throw StateError('REVIEW_UNAVAILABLE');
      final choice = await _choose(event, options, data['approved_id'], data['excluded_ids'] as List? ?? []);
      if (!mounted || choice == null) return;
      final approved = options.where((c) => c['id'] == data['approved_id']).firstOrNull;
      if (await _confirm(event, choice, approved) != true || !mounted) return;
      setState(() => _requesting = true);
      await widget.request('admin_correct_delivery_review', {
        ...params, 'p_token': token, 'p_profile_id': choice['id'],
      });
      if (!mounted) return;
      message = _text('변경을 반영했습니다.', 'Change saved.', 'ບັນທຶກແລ້ວ');
    } catch (error) {
      if (!mounted) return;
      final changed = RegExp('REVIEW_STALE|REVIEW_UNAVAILABLE').hasMatch('$error');
      message = changed
          ? _text('기록이나 배송 후보가 변경됐습니다. 최신 이력을 다시 확인하세요.',
              'The decision or candidates changed. Check the latest history.',
              'ລາຍການປ່ຽນແລ້ວ. ກະລຸນາກວດປະຫວັດລ່າສຸດ.')
          : _text('처리 결과를 확인할 수 없습니다. 이력을 다시 확인하세요.',
              'Could not verify this change. Check history before retrying.',
              'ບໍ່ສາມາດຢືນຢັນຜົນ. ກະລຸນາກວດປະຫວັດຄືນ.');
    } finally {
      if (mounted) setState(() { _busy = false; _requesting = false; });
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _events.where(_matches).toList();
    return Scaffold(
      appBar: AppBar(title: Text(DeliveryReviewHistoryScreen.title(widget.language)), actions: [
        IconButton(onPressed: _busy || _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Column(children: [
          Text('${widget.scope} · UTC+7', style: _bold),
          TextField(decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: _text('고객명 · ID · 명세서 · 처리자', 'Name, ID, receipt or operator', 'ຊື່, ລະຫັດ, ໃບບິນ ຫຼື ຜູ້ດຳເນີນງານ'),
          ), onChanged: (text) => setState(() => _query = text)),
        ])),
        if (_requesting) const LinearProgressIndicator(),
        Expanded(child: _loading ? const Center(child: CircularProgressIndicator())
          : visible.isEmpty ? Center(child: Text(_error.isNotEmpty ? _error :
              _text('표시할 처리 이력이 없습니다.', 'No matching history.', 'ບໍ່ມີປະຫວັດທີ່ກົງກັນ')))
          : ListView.builder(padding: const EdgeInsets.all(8), itemCount: visible.length,
              itemBuilder: (_, index) => _card(visible[index]))),
      ])),
    );
  }
}
