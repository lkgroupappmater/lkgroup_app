import 'route_catalog.dart';
import 'app_language.dart';
import 'document_localizations.dart';

class DocumentTextContent {
  const DocumentTextContent({required this.remark, required this.footerLines,
    this.language = AppLanguage.korean});
  final AppLanguage language;

  final String remark;
  final List<String> footerLines;

  String get footerText => <String>[...footerLines,
    DocumentLocalizations.text(language, '* 이용해 주셔서 감사합니다.')].join('\n');

  // Long route notes grow vertically instead of becoming harder to read.
  double get footerFontSize => 17.0;
  double get remarkFontSize => 22.0;

}

class DocumentTextCatalog {
  DocumentTextCatalog._();

  static const genericQuoteRemark =
      '- 동 가견적 운임의 중량 및 크기는 단순 예상치이므로 최종 책정 방법인 기준인 실측시 금액 차이가 발생 할수 있으니, 참고용으로만 확인 부탁 드립니다.\n'
      '- 운임은 USD 기준이며, 이외 화폐는 가견적 안내시의 환율 기준이므로, 최종 운임 책정시의 환율변동으로 인한 운임 차이가 발생할수 있으니, 참고용으로만 확인 부탁 드립니다.';

  static const monthsEn = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _deadline(
    DateTime now, {
    bool english = true,
    bool addGenericQuoteRemark = false,
  }) {
    final parts = <String>[];
    if (english) {
      parts.add(
        '- valid end of ${monthsEn[now.month - 1]}/${now.year}, after confirm price but incase departrue delayed by customer request or needs, rate should be change.',
      );
    }
    parts.add(
      '- 기한: ${now.year}년 ${now.month.toString().padLeft(2, '0')}월 말, 고객의 요청에 의하여 견적후 배송/출발 지연이 발생할 경우 운임 변동이 있을수 있으니 참고 부탁 드립니다.',
    );
    if (addGenericQuoteRemark) parts.add(genericQuoteRemark);
    return parts.join('\n');
  }

  static List<String> _footer(String key, {required bool statement}) {
    switch (key) {
      case 'kr_la_sea':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 1.5/kg 입니다.',
          '* 입.출고지를 떠나시기 전 꼭! 고객님 본인 물품 및 개수 확인 부탁 드립니다. 물품이 출고된 이후 LK그룹은 물품의 파손/분실에 대한 어떠한 책임도 없습니다.',
          '* 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 보관료등 기타 추가 비용이 발생 할 수 있습니다.',
          '* 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, 특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ];
      case 'kr_la_air':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 14/kg 입니다.',
          '* 입.출고지를 떠나시기 전 꼭! 고객님 본인 물품 및 개수 확인 부탁 드립니다. 물품이 출고된 이후 LK그룹은 물품의 파손/분실에 대한 어떠한 책임도 없습니다.',
          '* 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 보관료등 기타 추가 비용이 발생 할 수 있습니다.',
          '* 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, 특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ];
      case 'ch_la_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 1.2/kg 입니다.',
          '* 입.출고지를 떠나시기 전 꼭! 고객님 본인 물품 및 개수 확인 부탁 드립니다. 물품이 출고된 이후 LK그룹은 물품의 파손/분실에 대한 어떠한 책임도 없습니다.',
          '* 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 보관료등 기타 추가 비용이 발생 할 수 있습니다.',
          '* 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, 특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ];
      case 'th_la_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 4/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
          '* 입.출고지를 떠나시기 전 꼭! 고객님 본인 물품 및 개수 확인 부탁 드립니다. 물품이 출고된 이후 LK그룹은 물품의 파손/분실에 대한 어떠한 책임도 없습니다.',
          '* 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 보관료등 기타 추가 비용이 발생 할 수 있습니다.',
          '* 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, 특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ];
      case 'la_kr_air_exp':
        if (statement) {
          return const [
            '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 18/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
          ];
        }
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 18/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
          '* 물품 도착 및 출고 후 특별한 사유 없이 장기 미수취 물품의 경우 보관료등 기타 추가 비용이 발생 할 수 있습니다.',
          '* 물품 출고 후 1주 후부터 보관료(최소 3불/CBM/day)가 발생하며, 특별한 사유 없이 2달 이상 보관 물품들은 임의로 폐기/처분 될 수 있습니다.',
        ];
      case 'la_ch_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 13.4/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
        ];
      case 'kh_la_land':
      case 'la_kh_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 22.5/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
        ];
      case 'la_vn_land':
      case 'vn_la_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 13.6/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
        ];
      case 'la_th_land':
        return const [
          '* 모든 비용은 회사의 내규 및 각 물품의 중량/크기 실측을 기준으로 청구되며 최소 운임은 \$ 10/kg 이며, 청구중량에 따라 차등 운임이 적용 됩니다.',
        ];
      default:
        return const [];
    }
  }

  // The result card and the exported quotation share the per-box policy.
  static String quoteWeightGuide(AppLanguage language, double factor) {
    switch (language) {
      case AppLanguage.korean:
        return '용적중량(부피중량, kg) = 가로(cm) × 세로(cm) × 높이(cm) × $factor\n'
            '박스별로 실제 중량과 용적중량 중 더 무거운 쪽을 기준으로 운임을 계산합니다.';
      case AppLanguage.english:
        return 'Volumetric weight (kg) = length (cm) × width (cm) × height (cm) × $factor\n'
            'Freight is based on the higher of the actual and volumetric weights of each box.';
      case AppLanguage.lao:
        return 'ນ້ຳໜັກຕາມປະລິມານ (kg) = ລວງຍາວ (cm) × ລວງກວ້າງ (cm) × ລວງສູງ (cm) × $factor\n'
            'ຄ່າຂົນສົ່ງແຕ່ລະກ່ອງຄິດຕາມນ້ຳໜັກຕົວຈິງ ຫຼື ນ້ຳໜັກຕາມປະລິມານ ໂດຍເລືອກຄ່າທີ່ສູງກວ່າ.';
    }
  }

  static DocumentTextContent quotation(String routeLabel, DateTime now,
      {AppLanguage language = AppLanguage.korean, double volumetricFactor = 0.00022}) {
    final notes = _quotationNotes(routeLabel, now, language);
    return DocumentTextContent(
      language: language,
      remark: '${quoteWeightGuide(language, volumetricFactor)}\n${notes.remark}',
      footerLines: notes.footerLines,
    );
  }

  static DocumentTextContent _quotationNotes(
      String routeLabel, DateTime now, AppLanguage language) {
    if (language != AppLanguage.korean) return _localized(routeLabel, now, language, true);
    final key = RouteCatalog.formRouteKeyFor(routeLabel);
    String remark;
    switch (key) {
      case 'kr_la_air':
        remark = '$genericQuoteRemark\n- 변동 유류값으로 인하여 매월 운임의 변동이 있을 수 있으니, 실제 선적 진행 시 꼭! 운임을 재차 확인 하시기 바랍니다.';
        break;
      case 'kh_la_land':
      case 'la_kh_land':
        remark = _deadline(now);
        break;
      case 'la_ch_land':
        remark = _deadline(now, english: false, addGenericQuoteRemark: true);
        break;
      case 'la_vn_land':
      case 'vn_la_land':
        remark = _deadline(now, addGenericQuoteRemark: true);
        break;
      default:
        remark = genericQuoteRemark;
    }
    return DocumentTextContent(
      remark: remark,
      footerLines: _footer(key, statement: false),
    );
  }

  static DocumentTextContent statement(String routeLabel, DateTime now,
      {AppLanguage language = AppLanguage.korean}) {
    if (language != AppLanguage.korean) return _localized(routeLabel, now, language, false);
    final key = RouteCatalog.formRouteKeyFor(routeLabel);
    final hasDeadline = const <String>{
      'kh_la_land', 'la_ch_land', 'la_kh_land', 'la_vn_land', 'vn_la_land',
    }.contains(key);
    return DocumentTextContent(
      remark: hasDeadline ? _deadline(now) : '',
      footerLines: _footer(key, statement: true),
    );
  }

  static DocumentTextContent _localized(String routeLabel, DateTime now,
      AppLanguage language, bool quotation) {
    final route = RouteCatalog.formRouteKeyFor(routeLabel);
    String t(String key, [Map<String, Object?> values = const {}]) =>
        DocumentLocalizations.key(language, key, values);
    final generic = t('statement.quotationDisclaimer');
    final deadline = t('statement-preview.statementBaseRemark.quotationValidity', {
      'month': monthsEn[now.month - 1], 'value': now.year,
      'value2': now.month.toString().padLeft(2, '0'),
    });
    final deadlineRoute = ['kh_la_land','la_kh_land','la_ch_land','la_vn_land','vn_la_land'].contains(route);
    final remark = !quotation ? (deadlineRoute ? deadline : '')
        : route == 'kr_la_air' ? t('statement-preview.statementBaseRemark.fuelNotice', {'generic': generic})
        : ['kh_la_land','la_kh_land'].contains(route) ? deadline
        : deadlineRoute ? '$deadline\n$generic' : generic;
    final footer = _footer(route, statement: !quotation).map((line) {
      final match = RegExp(r'최소 운임은 (.+?)/kg').firstMatch(line);
      if (match != null) return t('statement-preview.statementFooterLines.minimumFreightNotice', {
        'standard': '${match[1]}/kg',
        'value': t('statement-preview.statementFooterLines.${line.contains('차등') ? 'tieredRateNotice' : 'rateNoticeEnd'}'),
      });
      return DocumentLocalizations.text(language, line);
    }).toList();
    return DocumentTextContent(remark: remark, footerLines: footer, language: language);
  }
}

