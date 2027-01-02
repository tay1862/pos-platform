import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/catalog/owner_catalog_drafts.dart';
import 'package:pos_backoffice/catalog/owner_modifier_draft_form.dart';
import 'package:pos_design_system/pos_design_system.dart';

const _scope = (tenantId: 'business-fixture', storeId: 'branch-fixture');
const _group = ModifierGroupSettings(
  'group-fixture',
  'Extras',
  3,
  minSelect: 1,
  maxSelect: 2,
  options: [
    ModifierOptionSettings('a', 'Egg', 5000, true),
    ModifierOptionSettings('b', 'Less', -2000, false),
  ],
);

Widget _app(
  ValueNotifier<ModifierGroupFormDraft> draft, {
  Locale locale = const Locale('en'),
  double textScale = 1,
}) => MaterialApp(
  locale: locale,
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  theme: PosTheme.build(PosBrand.forest, Brightness.light, locale),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: ValueListenableBuilder<ModifierGroupFormDraft>(
        valueListenable: draft,
        builder: (context, value, child) => OwnerModifierDraftForm(
          draft: value,
          businessLabel: 'Fixture business',
          onChanged: (changed) => draft.value = changed,
          onAddOption: () {
            final next = draft.value.appendNewOption(
              const ModifierOptionFormDraft(
                id: 'new-option',
                name: '',
                priceDeltaText: '0',
                active: true,
              ),
            );
            if (next != null) {
              draft.value = next;
            }
          },
        ),
      ),
    ),
  ),
);

Future<void> _tap(WidgetTester tester, Key key) async {
  final control = find.byKey(key);
  await tester.ensureVisible(control);
  await tester.tap(control);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'modifier form moves existing rows, adds/removes unsaved option and retains original',
    (tester) async {
      final draft = ValueNotifier(
        ModifierGroupFormDraft.fromExisting(_scope, _group),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft));
      await tester.pumpAndSettle();
      expect(find.text('Local draft only · not saved'), findsOneWidget);
      expect(find.text('No changes'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      expect(
        find.byKey(const ValueKey(('modifier-remove', 'a'))),
        findsNothing,
      );
      await _tap(tester, const ValueKey(('modifier-up', 'b')));
      expect(draft.value.options.map((value) => value.id), ['b', 'a']);
      expect(draft.value.original!.options.first.id, 'a');
      final price = find.byKey(const ValueKey(('modifier-price', 'b')));
      await tester.ensureVisible(price);
      await tester.enterText(price, '-3000');
      await tester.pumpAndSettle();
      expect(draft.value.preview()!.options.first.priceDeltaLak, -3000);
      await _tap(tester, const ValueKey('modifier-add-option'));
      expect(draft.value.preview(), isNull);
      final name = find.byKey(const ValueKey(('modifier-name', 'new-option')));
      await tester.ensureVisible(name);
      await tester.enterText(name, 'Spice');
      await tester.pumpAndSettle();
      expect(draft.value.preview()!.options.last.name, 'Spice');
      await _tap(tester, const ValueKey(('modifier-remove', 'new-option')));
      expect(draft.value.options.map((value) => value.id), ['b', 'a']);
      expect(draft.value.preview()!.options.first.priceDeltaLak, -3000);
      expect(draft.value.scope, _scope);
      expect(draft.value.expectedVersion, 3);
    },
  );
  testWidgets(
    'modifier selection bounds and price validation at 320dp 200 percent, Lao copy',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = ValueNotifier(
        ModifierGroupFormDraft.fromExisting(_scope, _group),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        _app(draft, locale: const Locale('lo'), textScale: 2),
      );
      await tester.pumpAndSettle();
      expect(find.text('ຊື່ກຸ່ມ'), findsOneWidget);
      final min = find.byKey(const ValueKey('modifier-group-min'));
      await tester.ensureVisible(min);
      await tester.enterText(min, '2');
      await tester.pumpAndSettle();
      expect(draft.value.preview(), isNull);
      final errors = find.byKey(const ValueKey('modifier-selection-errors'));
      final activeError = find.text(
        'ເປີດໃຊ້ຕົວເລືອກໃຫ້ພໍຕາມຈຳນວນຕ່ຳສຸດ',
      );
      final rangeError = find.text(
        'ຕ່ຳສຸດຕ້ອງບໍ່ເກີນສູງສຸດ ແລະສູງສຸດບໍ່ເກີນຈຳນວນຕົວເລືອກ',
      );
      expect(activeError, findsOneWidget);
      expect(rangeError, findsNothing);

      final max = find.byKey(const ValueKey('modifier-group-max'));
      await tester.ensureVisible(max);
      await tester.enterText(max, '1');
      await tester.pumpAndSettle();
      expect(rangeError, findsOneWidget);
      expect(tester.widget<Semantics>(errors).properties.liveRegion, isTrue);
      expect(
        tester.getTopLeft(errors).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(max).dy),
      );
      final firstOption = find.byKey(const ValueKey(('modifier-row', 'a')));
      expect(
        tester.getBottomLeft(errors).dy,
        lessThan(tester.getTopLeft(firstOption).dy),
      );

      await tester.enterText(max, '2');
      await tester.pumpAndSettle();
      expect(rangeError, findsNothing);
      expect(activeError, findsOneWidget);
      expect(draft.value.minSelectText, '2');
      await _tap(tester, const ValueKey(('modifier-active', 'b')));
      expect(errors, findsNothing);
      expect(draft.value.preview(), isNotNull);
      final price = find.byKey(const ValueKey(('modifier-price', 'b')));
      await tester.ensureVisible(price);
      await tester.enterText(price, '1.2');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('modifier-draft-preview')),
        findsNothing,
      );
      await tester.enterText(price, '0');
      await tester.pumpAndSettle();
      expect(draft.value.preview()!.options.last.priceDeltaLak, 0);
      expect(
        find.byKey(const ValueKey('modifier-draft-preview')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'duplicate option identity is shown without creating duplicate row keys',
    (tester) async {
      final original = ModifierGroupFormDraft.fromExisting(_scope, _group);
      final draft = ValueNotifier(
        original.copyWith(
          options: [original.options.first, original.options.first],
        ),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('modifier-invalid-identities')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey(('modifier-row', 'a'))), findsNothing);
      expect(
        find.byKey(const ValueKey('modifier-draft-preview')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'missing retained option is visible and blocks edits until caller restores draft',
    (tester) async {
      final original = ModifierGroupFormDraft.fromExisting(_scope, _group);
      final draft = ValueNotifier(
        original.copyWith(
          options: [original.options.first],
          maxSelectText: '1',
        ),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('modifier-invalid-identities')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey(('modifier-row', 'a'))), findsNothing);
      expect(
        tester
            .widget<PosButton>(
              find.byKey(const ValueKey('modifier-add-option')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.byKey(const ValueKey('modifier-draft-preview')),
        findsNothing,
      );
      draft.value = original;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('modifier-invalid-identities')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey(('modifier-row', 'b'))), findsOneWidget);
      expect(
        find.byKey(const ValueKey('modifier-draft-preview')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
