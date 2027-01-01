import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_backoffice/auth/owner_gateway.dart';
import 'package:pos_backoffice/stations/owner_station_routes.dart';
import 'package:pos_backoffice/stations/owner_station_routes_panel.dart';
import 'package:pos_design_system/pos_design_system.dart'
    show PosBrand, PosLayout, PosTheme;
import 'package:pos_localization/pos_localization.dart';

const _store = (tenantId: 'business', storeId: 'branch');
const _other = (tenantId: 'business', storeId: 'other');
String _id(int n) => '00000000-0000-0000-0000-${n.toString().padLeft(12, '0')}';
Map<String, Object?> _row(int target, int? station, {bool? inherit}) => {
  'target_id': _id(target),
  'station_id': station == null ? null : _id(station),
  'production_required': station != null,
  'version': 2,
  'inherit_category': ?inherit,
};
Map<String, Object?> _fixture() => {
  'stations': [
    {'id': _id(1), 'name': 'Kitchen', 'active': true, 'version': 1},
    {'id': _id(2), 'name': 'Cafe', 'active': false, 'version': 1},
  ],
  'category_routes': [_row(3, 1), _row(4, null)],
  'product_routes': [
    _row(5, 2, inherit: false),
    _row(6, null, inherit: true),
    _row(7, 9, inherit: false),
  ],
};

class _Reader implements OwnerStationRoutesReader {
  var reads = 0;
  var names = 0;
  Future<List<ConfiguredRoute>> Function()? answer;
  Future<String> Function()? nameAnswer;
  @override
  Future<List<ConfiguredRoute>> readStationRoutes() async {
    reads++;
    return answer?.call() ??
        OwnerStationRoutes((_) async => _fixture()).readStationRoutes();
  }

  @override
  Future<String> readRouteTargetName(ConfiguredRoute route) async {
    names++;
    return nameAnswer?.call() ?? 'Current category';
  }
}

Widget _app(_Reader reader, {StoreRef store = _store}) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: PosLocale.supported,
  localizationsDelegates: PosLocale.delegates,
  home: Scaffold(
    body: ListView(
      children: [OwnerStationRoutesPanel(scope: store, reader: reader)],
    ),
  ),
);
Future<void> _tap(WidgetTester t, String label, {bool settle = true}) async {
  await t.pumpAndSettle();
  final f = find.text(label).first;
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
}

void main() {
  test('typed configured routes preserve kinds and target-name path', () async {
    final paths = <String>[];
    final reader = OwnerStationRoutes((path) async {
      paths.add(path);
      return path == '/v1/station-routes'
          ? _fixture()
          : {'id': _id(3), 'name': 'Meals'};
    });
    final rows = await reader.readStationRoutes();
    expect(rows.map((r) => r.kind), [
      ConfiguredRouteKind.station,
      ConfiguredRouteKind.noProduction,
      ConfiguredRouteKind.inactiveStation,
      ConfiguredRouteKind.inheritCategory,
      ConfiguredRouteKind.unresolvedStation,
    ]);
    expect(rows[2].stationName, 'Cafe');
    expect(rows[4].stationId, _id(9));
    expect(await reader.readRouteTargetName(rows.first), 'Meals');
    expect(paths, ['/v1/station-routes', '/v1/categories/${_id(3)}']);
  });
  test(
    'malformed or duplicate rows fail instead of partial snapshot',
    () async {
      for (final bad in [
        {
          ..._fixture(),
          'stations': [
            {'id': _id(0), 'name': 'x', 'active': true, 'version': 1},
          ],
        },
        {
          ..._fixture(),
          'category_routes': [_row(3, 1), _row(3, 2)],
        },
        {
          ..._fixture(),
          'product_routes': [_row(5, 2, inherit: true)],
        },
        {
          ..._fixture(),
          'product_routes': [_row(5, 2)],
        },
        {
          ..._fixture(),
          'category_routes': [
            {..._row(3, 1), 'production_required': false},
          ],
        },
        {
          ..._fixture(),
          'category_routes': [
            {..._row(3, 1), 'version': 0},
          ],
        },
      ]) {
        await expectLater(
          OwnerStationRoutes((_) async => bad).readStationRoutes(),
          throwsA(isA<OwnerAuthFailure>()),
        );
      }
    },
  );
  testWidgets(
    'lazy list shows configured states and name failure is independent',
    (t) async {
      final reader = _Reader();
      await t.pumpWidget(_app(reader));
      await t.pumpAndSettle();
      expect(reader.reads, 0);
      await _tap(t, 'Order routes');
      expect(reader.reads, 1);
      expect(reader.names, 0);
      expect(find.text('Kitchen'), findsWidgets);
      expect(find.text('No production'), findsWidgets);
      expect(find.text('Station inactive'), findsOneWidget);
      expect(find.text('Inherit category'), findsWidgets);
      expect(find.text('Unresolved station'), findsWidgets);
      reader.nameAnswer = () async => throw StateError('unavailable');
      await _tap(t, 'Show target name');
      expect(find.text('Name unavailable · Retry'), findsOneWidget);
      expect(find.text('Station inactive'), findsOneWidget);
      reader.nameAnswer = () async => 'Meals';
      await _tap(t, 'Name unavailable · Retry');
      expect(find.text('Meals'), findsOneWidget);
      expect(reader.names, 2);
      expect(reader.reads, 1);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('immediate refresh failure retries and empty is not error', (
    t,
  ) async {
    final reader = _Reader();
    await t.pumpWidget(_app(reader));
    await _tap(t, 'Order routes');
    reader.answer = () async => throw StateError('unavailable');
    await _tap(t, 'Refresh routes');
    expect(find.text('Retry'), findsOneWidget);
    reader.answer = () async => [];
    await _tap(t, 'Retry');
    expect(find.text('No configured routes'), findsOneWidget);
    expect(reader.reads, 3);
    expect(t.takeException(), isNull);
  });
  testWidgets('scope replacement drops pending read', (t) async {
    final reader = _Reader();
    final late = Completer<List<ConfiguredRoute>>();
    reader.answer = () => late.future;
    await t.pumpWidget(_app(reader));
    await _tap(t, 'Order routes', settle: false);
    expect(reader.reads, 1);
    await t.pumpWidget(_app(reader, store: _other));
    await t.pumpAndSettle();
    late.complete(
      await OwnerStationRoutes((_) async => _fixture()).readStationRoutes(),
    );
    await t.pumpAndSettle();
    expect(find.text('Order routes'), findsOneWidget);
    expect(find.text('Station inactive'), findsNothing);
    expect(reader.reads, 1);
  });
  testWidgets('local paging bounds rows, does not issue extra GET', (t) async {
    final reader = _Reader();
    reader.answer = () async => List.generate(
      11,
      (i) => ConfiguredRoute(
        RouteTargetKind.category,
        _id(i + 1),
        ConfiguredRouteKind.noProduction,
        1,
      ),
    );
    await t.pumpWidget(_app(reader));
    await _tap(t, 'Order routes');
    expect(find.text('Page 1 · 11 routes'), findsOneWidget);
    expect(find.text(_id(11)), findsNothing);
    await _tap(t, 'Next routes');
    expect(find.text('Page 2 · 11 routes'), findsOneWidget);
    expect(find.text(_id(11)), findsOneWidget);
    expect(reader.reads, 1);
  });
  testWidgets('target and destination filters combine without a new read', (
    t,
  ) async {
    final reader = _Reader();
    await t.pumpWidget(_app(reader));
    await _tap(t, 'Order routes');
    final target = t.widget<DropdownButton<String>>(
      find.byKey(const ValueKey('route-target-filter')),
    );
    target.onChanged!('product');
    await t.pumpAndSettle();
    expect(find.text('Page 1 · 3 routes'), findsOneWidget);
    expect(find.text(_id(3)), findsNothing);
    final destination = t.widget<DropdownButton<String>>(
      find.byKey(const ValueKey('route-destination-filter')),
    );
    destination.onChanged!(_id(2));
    await t.pumpAndSettle();
    expect(find.text('Page 1 · 1 routes'), findsOneWidget);
    expect(find.text(_id(5)), findsOneWidget);
    expect(find.text(_id(6)), findsNothing);
    expect(reader.reads, 1);
  });
  testWidgets('enlarged Lao route destinations remain distinguishable', (
    t,
  ) async {
    await t.runAsync(() async {
      final loader = FontLoader('packages/pos_design_system/NotoSansLao')
        ..addFont(
          rootBundle.load(
            'packages/pos_design_system/assets/fonts/NotoSansLao.ttf',
          ),
        );
      await loader.load();
    });
    t.view.physicalSize = const Size(320, 844);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    const prefix = 'ຈຸດປຸງອາຫານພິເສດ ສຳລັບລູກຄ້າຮ້ານອາຫານ';
    const hot = '$prefix ຮ້ອນ';
    const cold = '$prefix ເຢັນ';
    final reader = _Reader()
      ..answer = () => OwnerStationRoutes(
        (_) async => {
          'stations': [
            {'id': _id(1), 'name': hot, 'active': true, 'version': 1},
            {'id': _id(2), 'name': cold, 'active': true, 'version': 1},
          ],
          'category_routes': [_row(3, 1), _row(4, 2)],
          'product_routes': <Object>[],
        },
      ).readStationRoutes();
    const locale = Locale('lo');
    await t.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: PosLocale.supported,
        localizationsDelegates: PosLocale.delegates,
        theme: PosTheme.build(PosBrand.forest, Brightness.light, locale),
        home: Scaffold(
          body: ListView(
            children: [OwnerStationRoutesPanel(scope: _store, reader: reader)],
          ),
        ),
      ),
    );
    await _tap(t, 'ເສັ້ນທາງອໍເດີ');
    final picker = find.byKey(const ValueKey('route-destination-filter'));
    await t.ensureVisible(picker);
    await t.pumpAndSettle();
    await t.tap(picker);
    await t.pumpAndSettle();

    void expectFullLabel(Finder label) {
      expect(label, findsOneWidget);
      final paragraph = t.renderObject<RenderParagraph>(label);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(paragraph.size.height, greaterThan(PosLayout.target));
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMinIntrinsicHeight(paragraph.size.width),
        ),
      );
    }

    Finder menuLabel(String label) => find
        .descendant(
          of: find.byType(DropdownMenuItem<String>),
          matching: find.text(label),
        )
        .hitTestable();
    for (final name in [hot, cold]) {
      final label = menuLabel(name);
      expectFullLabel(label);
      final item = find.ancestor(
        of: label,
        matching: find.byType(DropdownMenuItem<String>),
      );
      expect(t.getSize(item).height, greaterThanOrEqualTo(PosLayout.target));
    }
    await t.tap(menuLabel(cold));
    await t.pumpAndSettle();
    expect(t.widget<DropdownButton<String>>(picker).value, _id(2));
    expect(find.text(_id(4)), findsOneWidget);
    expect(find.text(_id(3)), findsNothing);
    await t.ensureVisible(picker);
    await t.pumpAndSettle();
    expectFullLabel(
      find.descendant(of: picker, matching: find.text(cold)).hitTestable(),
    );
    expect(reader.reads, 1);
    expect(reader.names, 0);
    expect(t.takeException(), isNull);
  });
}
