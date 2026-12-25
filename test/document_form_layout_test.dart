import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/core/app_language.dart';
import '../lib/core/document_form_style.dart';
import '../lib/core/document_text_catalog.dart';
import '../lib/core/route_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await (FontLoader('NotoSansKR')
      ..addFont(rootBundle.load('assets/fonts/NotoSansKR-Regular.otf'))).load();
    await (FontLoader('PhetsarathOT')
      ..addFont(rootBundle.load('assets/fonts/phetsarath_ot.ttf'))).load();
  });

  test('all route quotation and statement notes fit without clipping', () {
    final date = DateTime(2026, 9, 10);
    expect(RouteCatalog.routes.length, 11);
    for (final route in RouteCatalog.routes) {
      for (final content in [
        for (final language in AppLanguage.values)
          DocumentTextCatalog.quotation(route, date, language: language),
        DocumentTextCatalog.statement(route, date),
      ]) {
        expect(content.remarkFontSize, greaterThanOrEqualTo(22));
        expect(content.footerFontSize, greaterThanOrEqualTo(17));
        final layout = DocumentFormLayout(itemCount: 1,
          remark: content.remark, remarkFontSize: content.remarkFontSize,
          footer: content.footerText, footerFontSize: content.footerFontSize);
        final remarkHeight = DocumentFormStyle.textHeight(content.remark,
          content.remarkFontSize, DocumentFormStyle.remarkWidth, lineHeight: 1.45);
        final footerHeight = DocumentFormStyle.textHeight(content.footerText,
          content.footerFontSize, DocumentFormStyle.footerWidth, lineHeight: 1.25);
        expect(remarkHeight, lessThanOrEqualTo(layout.summaryHeight - 68),
            reason: '$route ${content.language.code}');
        expect(footerHeight, lessThanOrEqualTo(layout.signHeight - 24), reason: route);
        expect(layout.paymentTop, greaterThan(layout.summaryTop + layout.summaryHeight));
        expect(layout.height, greaterThan(layout.signTop + layout.signHeight));
      }
    }
  });

  test('per-box weight guidance follows language and policy in quote remarks only', () {
    final date = DateTime(2026, 12, 25);
    const rules = {
      AppLanguage.korean: '실제 중량과 용적중량 중 더 무거운',
      AppLanguage.english: 'higher of the actual and volumetric weights',
      AppLanguage.lao: 'ໂດຍເລືອກຄ່າທີ່ສູງກວ່າ',
    };
    for (final language in AppLanguage.values) {
      final guide = DocumentTextCatalog.quoteWeightGuide(language, 0.00022);
      expect(guide, contains(rules[language]!));
      expect(guide, contains('× 0.00022'));
      expect('(cm)'.allMatches(guide), hasLength(3));
      for (final route in RouteCatalog.routes) {
        final quote = DocumentTextCatalog.quotation(route, date, language: language);
        expect(guide.allMatches(quote.remark), hasLength(1), reason: route);
        expect(quote.remark.replaceFirst(guide, '').trim(), isNotEmpty);
        final statement = DocumentTextCatalog.statement(route, date, language: language);
        expect(statement.remark, isNot(contains(guide)));
      }
      final custom = DocumentTextCatalog.quotation(RouteCatalog.routes.first, date,
          language: language, volumetricFactor: 0.00017);
      expect(custom.remark, contains('× 0.00017'));
      expect(custom.remark, isNot(contains('0.00022')));
    }
  });

  test('long operational remarks and delivery details extend every export', () {
    final remark = List.filled(40, '취급 주의 / 할인 10% 적용 / 지방배송(선결제)').join('\n');
    final delivery = List.filled(25, 'ການຂົນສົ່ງ 배송 주소와 수취인 안내').join('\n');
    final layout = DocumentFormLayout(itemCount: 35,
      remark: remark, remarkFontSize: 19, delivery: delivery,
      footer: List.filled(20, '경로별 운임 및 하단 안내').join('\n'), footerFontSize: 17.5);
    expect(layout.rowCount, 36);
    expect(layout.summaryHeight, greaterThan(190));
    expect(layout.signHeight, greaterThan(112));
    expect(DocumentFormStyle.textHeight(delivery, DocumentFormStyle.deliveryFontSize,
        DocumentFormStyle.deliveryWidth, bold: true, lineHeight: 1.35),
      lessThanOrEqualTo(layout.summaryHeight - 68));
  });
}


