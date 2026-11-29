import 'package:flutter/material.dart';
import '../core/app_language.dart';
import '../services/auth_service.dart';

const cargoContactLabels = <String, List<String>>{
  'title': ['송하인·수령인 정보', 'Sender and recipient details', 'ຂໍ້ມູນຜູ້ສົ່ງ ແລະ ຜູ້ຮັບ'],
  'sender_name': ['송하인 이름', 'Sender name', 'ຊື່ຜູ້ສົ່ງ'],
  'sender_phone': ['송하인 전화번호', 'Sender phone', 'ເບີໂທຜູ້ສົ່ງ'],
  'receiver_name': ['수령인 이름', 'Recipient name', 'ຊື່ຜູ້ຮັບ'],
  'receiver_phone': ['수령인 전화번호', 'Recipient phone', 'ເບີໂທຜູ້ຮັບ'],
  'pair': ['등록할 사람의 이름과 전화번호를 함께 입력해 주세요.', 'Enter both the name and phone number for each contact you add.', 'ກະລຸນາປ້ອນທັງຊື່ ແລະ ເບີໂທຂອງຜູ້ທີ່ຈະເພີ່ມ.'],
  'save': ['저장', 'Save', 'ບັນທຶກ'],
  'cancel': ['취소', 'Cancel', 'ຍົກເລີກ'],
  'related': ['같은 항차·수령인 화물', 'Same voyage and recipient', 'ສິນຄ້າຂອງຜູ້ຮັບດຽວກັນໃນຖ້ຽວດຽວກັນ'],
  'matched': ['등록 연락처 일치', 'Registered contact match', 'ກົງກັບຜູ້ຕິດຕໍ່ທີ່ລົງທະບຽນ'],
};

String cargoContactText(AppLanguage language, String key) =>
    cargoContactLabels[key]![language == AppLanguage.english ? 1 : language == AppLanguage.lao ? 2 : 0];

class CargoContactFields extends StatelessWidget {
  const CargoContactFields({super.key, required this.values, required this.language, this.readOnly = false});
  final Map<String, String> values;
  final AppLanguage language;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => Column(children: [
    for (final role in ['sender', 'receiver'])
      for (final field in ['name', 'phone'])
        TextFormField(
          key: ValueKey('${role}_$field'),
          initialValue: values['${role}_$field'] ?? '',
          readOnly: readOnly,
          maxLength: field == 'phone' ? 32 : 120,
          keyboardType: field == 'phone' ? TextInputType.phone : TextInputType.name,
          decoration: InputDecoration(labelText: cargoContactText(language, '${role}_$field'), counterText: ''),
          onChanged: (v) => values['${role}_$field'] = v.trim(),
          validator: (value) {
            final name = (field == 'name' ? value : values['${role}_name'])?.trim() ?? '';
            final phone = (field == 'phone' ? value : values['${role}_phone'])?.trim() ?? '';
            if (name.isEmpty && phone.isEmpty) return null;
            final valid = field == 'name'
                ? name.isNotEmpty && !RegExp(r'[?*]').hasMatch(name)
                : RegExp(r'^[+0-9][0-9(). +\-]*$').hasMatch(phone) &&
                    RegExp(r'^\d{8,15}$').hasMatch(phone.replaceAll(RegExp(r'\D'), ''));
            return valid ? null : cargoContactText(language, 'pair');
          },
        ),
  ]);
}

class CargoContactEditor extends StatefulWidget {
  const CargoContactEditor({super.key, required this.values, required this.language, required this.userId});
  final Map<String, String> values;
  final AppLanguage language;
  final String userId;

  @override
  State<CargoContactEditor> createState() => _CargoContactEditorState();
}

class _CargoContactEditorState extends State<CargoContactEditor> {
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) return;
    setState(() { _saving = true; _error = null; });
    try {
      await AuthService.instance.saveCargoContacts(widget.userId, widget.values);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() { _saving = false; _error = error.toString(); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(cargoContactText(widget.language, 'title')),
    content: SingleChildScrollView(child: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
      CargoContactFields(values: widget.values, language: widget.language, readOnly: _saving),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]))),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(cargoContactText(widget.language, 'cancel'))),
      FilledButton(onPressed: _saving ? null : _save, child: Text(cargoContactText(widget.language, 'save'))),
    ],
  );
}
