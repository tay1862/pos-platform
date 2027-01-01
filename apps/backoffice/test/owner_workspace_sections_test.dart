import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_workspace_sections.dart';
import 'package:pos_localization/pos_localization.dart';

class _Catalog extends StatefulWidget {
  const _Catalog({required this.focus, required this.onShortcut});
  final FocusNode focus;
  final VoidCallback onShortcut;
  @override
  State<_Catalog> createState() => _CatalogState();
}

class _CatalogState extends State<_Catalog> {
  final _draft = TextEditingController();
  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyK, control: true):
          widget.onShortcut,
    },
    child: Column(
      children: [
        TextField(
          key: const ValueKey('catalog-draft'),
          controller: _draft,
          decoration: const InputDecoration(labelText: 'Catalog draft'),
        ),
        TextButton(
          focusNode: widget.focus,
          onPressed: () {},
          child: const Text('Catalog focus target'),
        ),
      ],
    ),
  );
}

class _Management extends StatefulWidget {
  const _Management({required this.label, required this.onOpen});
  final String label;
  final VoidCallback onOpen;
  @override
  State<_Management> createState() => _ManagementState();
}

class _ManagementState extends State<_Management> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextButton(
        onPressed: () {
          widget.onOpen();
          setState(() => _open = true);
        },
        child: Text(widget.label),
      ),
      if (_open) Text('Loaded ${widget.label}'),
    ],
  );
}

Widget _app({
  required Widget sections,
  Locale locale = const Locale('en'),
  double scale = 1,
}) => MaterialApp(
  locale: locale,
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: ListView(children: [sections]),
      ),
    ),
  ),
);
Future<void> _tap(WidgetTester t, String label) async {
  await t.pumpAndSettle();
  final f = find.text(label);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(
    (Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio)).contains(
      t.getCenter(f),
    ),
    isTrue,
  );
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'catalog draft retained but hidden focus and shortcuts excluded',
    (t) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      var shortcuts = 0;
      var opens = 0;
      await t.pumpWidget(
        _app(
          sections: OwnerWorkspaceSections(
            catalog: _Catalog(focus: focus, onShortcut: () => shortcuts++),
            production: [_Management(label: 'Stations', onOpen: () => opens++)],
            branch: [_Management(label: 'Registers', onOpen: () => opens++)],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Stations'), findsNothing);
      expect(find.text('Registers'), findsNothing);
      await t.enterText(
        find.byKey(const ValueKey('catalog-draft')),
        'Local draft',
      );
      focus.requestFocus();
      await t.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(shortcuts, 1);
      await _tap(t, 'Production');
      expect(find.text('Local draft'), findsNothing);
      expect(focus.hasFocus, isFalse);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(shortcuts, 1);
      await _tap(t, 'Stations');
      expect(find.text('Loaded Stations'), findsOneWidget);
      await _tap(t, 'Branch management');
      expect(find.text('Loaded Stations'), findsNothing);
      expect(find.text('Registers'), findsOneWidget);
      await _tap(t, 'Production');
      expect(find.text('Loaded Stations'), findsNothing);
      expect(opens, 1);
      await _tap(t, 'Catalog');
      expect(find.text('Local draft'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('new workspace key resets section and local draft', (t) async {
    final firstFocus = FocusNode();
    final secondFocus = FocusNode();
    addTearDown(firstFocus.dispose);
    addTearDown(secondFocus.dispose);
    Widget make(String key) => _app(
      sections: OwnerWorkspaceSections(
        key: ValueKey(key),
        catalog: _Catalog(
          focus: key == 'store-a' ? firstFocus : secondFocus,
          onShortcut: () {},
        ),
        production: [const Text('Station management')],
      ),
    );
    await t.pumpWidget(make('store-a'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('catalog-draft')), 'Old draft');
    await _tap(t, 'Production');
    expect(find.text('Station management'), findsOneWidget);
    await t.pumpWidget(make('store-b'));
    await t.pumpAndSettle();
    expect(find.text('Station management'), findsNothing);
    expect(find.text('Old draft'), findsNothing);
    expect(find.byKey(const ValueKey('catalog-draft')), findsOneWidget);
  });
  testWidgets(
    'only available panels exposed and one section needs no chooser',
    (t) async {
      await t.pumpWidget(
        _app(
          sections: const OwnerWorkspaceSections(
            branch: [Text('Register management')],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Register management'), findsOneWidget);
      for (final label in ['Catalog', 'Production', 'Branch management']) {
        expect(find.text(label), findsNothing);
      }
    },
  );
  testWidgets('narrow Lao 200 percent layout wraps all navigation', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      _app(
        locale: const Locale('lo'),
        scale: 2,
        sections: const OwnerWorkspaceSections(
          catalog: Text('Catalog body'),
          production: [Text('Production body')],
          branch: [Text('Branch body')],
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('ເມນູສິນຄ້າ'), findsOneWidget);
    expect(find.text('ຈຸດປຸງອາຫານ'), findsOneWidget);
    expect(find.text('ຈັດການສາຂາ'), findsOneWidget);
    await _tap(t, 'ຈັດການສາຂາ');
    expect(find.text('Branch body'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
