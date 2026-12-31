import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/catalog/owner_catalog_drafts.dart';
import 'package:pos_backoffice/catalog/owner_category_draft_form.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

const _scope = (tenantId: 'business-fixture', storeId: 'branch-fixture');
const _original = CategorySettings(
  'category-test',
  'Food',
  3,
  sortOrder: 7,
  archived: false,
);

Widget _app(
  ValueNotifier<CategoryFormDraft> draft, {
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
      child: ValueListenableBuilder<CategoryFormDraft>(
        valueListenable: draft,
        builder: (context, value, child) => OwnerCategoryDraftForm(
          draft: value,
          businessLabel: 'Fixture business',
          onChanged: (changed) => draft.value = changed,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'category form retains local scope and version and shows exact preview, never Save',
    (tester) async {
      final draft = ValueNotifier(
        CategoryFormDraft.fromExisting(_scope, _original),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft));
      await tester.pumpAndSettle();
      expect(find.text('Business: Fixture business'), findsOneWidget);
      expect(find.text('Local draft only · not saved'), findsOneWidget);
      expect(find.text('No changes'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      final name = find.byKey(const ValueKey('category-draft-name'));
      final rank = find.byKey(const ValueKey('category-draft-rank'));
      await tester.enterText(name, ' Drinks ');
      await tester.pumpAndSettle();
      await tester.enterText(rank, '-8');
      await tester.pumpAndSettle();
      final archive = find.byKey(const ValueKey('category-draft-archive'));
      await tester.ensureVisible(archive);
      await tester.tap(archive);
      await tester.pumpAndSettle();
      expect(draft.value.scope, _scope);
      expect(draft.value.expectedVersion, 3);
      expect(draft.value.original, same(_original));
      expect(draft.value.preview()!.archived, true);
      expect(find.text('Drinks · -8 · Archived'), findsOneWidget);
      expect(find.text('Food · 7 · Active'), findsOneWidget);
      expect(find.text('No changes'), findsNothing);
    },
  );

  testWidgets(
    'invalid draft blocks preview; correction preserves input at narrow enlarged layout',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final draft = ValueNotifier(
        CategoryFormDraft.fromExisting(_scope, _original),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft, textScale: 2));
      await tester.pumpAndSettle();
      final name = find.byKey(const ValueKey('category-draft-name'));
      final rank = find.byKey(const ValueKey('category-draft-rank'));
      await tester.ensureVisible(name);
      await tester.enterText(name, ' ');
      await tester.pumpAndSettle();
      await tester.ensureVisible(rank);
      await tester.enterText(rank, '1.5');
      await tester.pumpAndSettle();
      expect(draft.value.preview(), isNull);
      expect(
        find.byKey(const ValueKey('category-draft-preview')),
        findsNothing,
      );
      expect(find.text('Enter a valid name'), findsOneWidget);
      expect(find.text('Enter a valid whole number'), findsOneWidget);
      await tester.enterText(rank, '0');
      await tester.pumpAndSettle();
      await tester.ensureVisible(name);
      await tester.enterText(name, 'Menu');
      await tester.pumpAndSettle();
      expect(draft.value.preview()!.sortOrder, 0);
      expect(
        find.byKey(const ValueKey('category-draft-preview')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Lao and Thai copy exist and controlled external draft updates both fields',
    (tester) async {
      final draft = ValueNotifier(
        CategoryFormDraft.fromExisting(_scope, _original),
      );
      addTearDown(draft.dispose);
      await tester.pumpWidget(_app(draft, locale: const Locale('lo')));
      await tester.pumpAndSettle();
      expect(find.text('ຊື່ໝວດ'), findsOneWidget);
      draft.value = draft.value.copyWith(name: 'New value', sortOrderText: '9');
      await tester.pumpAndSettle();
      final fields = tester
          .widgetList<TextFormField>(find.byType(TextFormField))
          .toList();
      expect(fields[0].controller!.text, 'New value');
      expect(fields[1].controller!.text, '9');
      await tester.pumpWidget(_app(draft, locale: const Locale('th')));
      await tester.pumpAndSettle();
      expect(find.text('ชื่อหมวด'), findsOneWidget);
      expect(draft.value.name, 'New value');
    },
  );
}
