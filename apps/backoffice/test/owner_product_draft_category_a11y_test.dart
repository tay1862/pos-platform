import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/products/owner_product_basic_draft.dart';
import 'package:pos_backoffice/products/owner_product_catalog.dart';
import 'package:pos_backoffice/products/owner_product_draft_form.dart';
import 'package:pos_design_system/pos_design_system.dart';

const _prefix = 'ເຄື່ອງດື່ມພິເສດສຳລັບລູກຄ້າຮ້ານອາຫານ';
const _coffee = '$_prefix ກາເຟ';
const _tea = '$_prefix ຊາ';
const _original = ProductBasicDraft(
  version: 7,
  name: 'ອາຫານ',
  sku: 'fixture',
  barcode: '',
  price: '25000',
  categoryId: 'coffee',
);

class _Catalog extends Fake implements OwnerProductReader {
  @override
  Future<ProductCategoryPage> readProductCategories({String? after}) async =>
      const ProductCategoryPage([
        ProductCategory('coffee', _coffee, archived: false),
        ProductCategory('tea', _tea, archived: false),
      ], null);
}

Widget _app(ValueNotifier<ProductBasicDraft> draft, double scale) {
  const locale = Locale('lo');
  return MaterialApp(
    locale: locale,
    supportedLocales: PosLocale.supported,
    localizationsDelegates: PosLocale.delegates,
    theme: PosTheme.build(PosBrand.forest, Brightness.light, locale),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: OwnerProductDraftForm(
          initial: draft.value,
          currentVersion: 7,
          catalog: _Catalog(),
          onChanged: (value) => draft.value = value,
          close: () {},
        ),
      ),
    ),
  );
}

void _expectVisibleSuffix(WidgetTester tester, Finder label, String value) {
  final paragraph = tester.renderObject<RenderParagraph>(label);
  final suffixStart = value.lastIndexOf(' ') + 1;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: suffixStart, extentOffset: value.length),
  );
  expect(boxes, isNotEmpty);
  for (final box in boxes) {
    expect(box.left, greaterThanOrEqualTo(-1));
    expect(box.right, lessThanOrEqualTo(paragraph.size.width + 1));
    expect(box.top, greaterThanOrEqualTo(-1));
    expect(box.bottom, lessThanOrEqualTo(paragraph.size.height + 1));
  }
  expect(paragraph.size.height, greaterThan(PosLayout.target));
}

void main() {
  testWidgets('B03 failed review shows a summary and preserves inputs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final draft = ValueNotifier(_original);
    addTearDown(draft.dispose);
    await tester.pumpWidget(_app(draft, 2));
    await tester.pumpAndSettle();

    final name = find.byType(TextFormField).at(0);
    final sku = find.byType(TextFormField).at(1);
    final barcode = find.byType(TextFormField).at(2);
    final picker = find.byType(DropdownButtonFormField<String>);
    final review = find.text('ກວດຮ່າງ');
    final summary = find.byKey(const ValueKey('product-draft-review-error'));

    Future<void> edit(Finder field, String value) async {
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, value);
      await tester.pumpAndSettle();
    }

    await edit(name, ' ');
    await edit(sku, '');
    await edit(barcode, '990001');
    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    await tester.tap(picker.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text(_tea).hitTestable().last);
    await tester.pumpAndSettle();
    expect(draft.value.categoryId, 'tea');

    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(name).dy, lessThanOrEqualTo(0));
    expect(summary, findsNothing);
    await tester.tap(review.hitTestable());
    await tester.pumpAndSettle();

    expect(find.text('ແກ້ໄຂຕໍ່'), findsNothing);
    expect(find.text('ກວດຄືນຂໍ້ຄວາມ (ສູງສຸດ 160)'), findsOneWidget);
    expect(find.text('ກວດຄືນຂໍ້ຄວາມ (ສູງສຸດ 80)'), findsOneWidget);
    expect(tester.widget<Semantics>(summary).properties.liveRegion, isTrue);
    expect(find.textContaining('ກວດຮ່າງບໍ່ສຳເລັດ'), findsOneWidget);
    final viewportHeight = tester.view.physicalSize.height;
    final summaryBounds = tester.getRect(summary);
    expect(summaryBounds.top, greaterThanOrEqualTo(0));
    expect(summaryBounds.bottom, lessThanOrEqualTo(viewportHeight));
    expect(summaryBounds.bottom, lessThan(tester.getTopLeft(review).dy));
    expect(draft.value.name, ' ');
    expect(draft.value.sku, '');

    await edit(name, 'ອາຫານຕົວຢ່າງ');
    await edit(sku, 'TEST-SKU');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review.hitTestable());
    await tester.pumpAndSettle();

    expect(summary, findsNothing);
    expect(find.text('ແກ້ໄຂຕໍ່'), findsOneWidget);
    expect(find.text('ອາຫານຕົວຢ່າງ'), findsOneWidget);
    expect(find.text('test-sku'), findsOneWidget);
    expect(find.text('990001'), findsOneWidget);
    expect(find.text(_tea), findsOneWidget);
    expect(draft.value.sku, 'TEST-SKU');
    expect(draft.value.categoryId, 'tea');
    expect(draft.value.price, _original.price);
    expect(draft.value.version, _original.version);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('B03 Lao category labels wrap at 200% on $width dp', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = ValueNotifier(_original);
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft, 2));
      await tester.pumpAndSettle();
      final picker = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(picker);
      await tester.pumpAndSettle();
      _expectVisibleSuffix(
        tester,
        find.text(_coffee).hitTestable().last,
        _coffee,
      );
      expect(
        tester.getSize(picker).height,
        greaterThanOrEqualTo(PosLayout.target),
      );
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final coffee = find.text(_coffee).hitTestable().last;
      final tea = find.text(_tea).hitTestable().last;
      _expectVisibleSuffix(tester, coffee, _coffee);
      _expectVisibleSuffix(tester, tea, _tea);
      expect(
        tester.getSize(tea).height,
        greaterThanOrEqualTo(PosLayout.target),
      );
      await tester.tap(tea);
      await tester.pumpAndSettle();
      await tester.ensureVisible(picker);
      _expectVisibleSuffix(tester, find.text(_tea).hitTestable().last, _tea);
      expect(draft.value.categoryId, 'tea');
      expect(draft.value.name, _original.name);
      expect(draft.value.version, _original.version);
      expect(draft.value.price, _original.price);
      expect(tester.takeException(), isNull);
    });
  }
}
