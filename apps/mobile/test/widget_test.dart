import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_local_store/pos_local_store.dart';
import 'package:pos_mobile/local_sales.dart';
import 'package:pos_mobile/local_search_benchmark.dart';
import 'package:pos_mobile/main.dart';

void main() {
  late Directory dir;
  late LocalSalesSession session;
  late LocalSalesSession largeSession;

  // Native SQLite I/O and isolate lifecycle run in the real test zone. The
  // widget test then reads the actual recovered session snapshot through the
  // app's normal entry point without fake-clock/native-I/O deadlock.
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('pos-app-test-');
    final file = File('${dir.path}/fixture.sqlite');
    final scope = LocalScope(
      '20000000-0000-4000-8000-000000000001',
      '20000000-0000-4000-8000-000000000002',
      '20000000-0000-4000-8000-000000000003',
    );
    const draft = '20000000-0000-4000-8000-000000000004';
    final store = SyntheticLocalStore.open(file, scope);
    try {
      await store.ensureCatalog(157);
      await store.resumeOrCreateDraft(draft);
      final product = (await store.search('fixture-0001')).single;
      await store.addLine(
        draftId: draft,
        lineId: '20000000-0000-4000-8000-000000000005',
        productId: product.id,
        quantity: 2,
      );
      await store.setDraftTarget(draft, newName: 'ທົດລອງ 1');
    } finally {
      await store.close();
    }
    session = await LocalSalesSession.open(
      SyntheticLocalStore.open(file, scope),
      draft,
      157,
    );
    await session.close();
  });

  tearDownAll(() async {
    await dir.delete(recursive: true);
  });

  test('real application session restores the prior native draft', () {
    expect(session.reusedCache, isTrue);
    expect(session.products, hasLength(157));
    expect(session.lines.single.quantity, 2);
    expect(session.lines.single.totalLak, 20200);
    expect(session.target.newName, 'ທົດລອງ 1');
  });

  // Prepare the reopened 5,000-product snapshot outside widget fake time.
  setUpAll(() async {
    final temp = await Directory.systemTemp.createTemp('pos-fixture-switch-');
    try {
      final file = File('${temp.path}/fixture.sqlite');
      final scope = LocalScope(
        '20000000-0000-4000-8000-000000000011',
        '20000000-0000-4000-8000-000000000012',
        '20000000-0000-4000-8000-000000000013',
      );
      const draft = '20000000-0000-4000-8000-000000000014';
      final store = SyntheticLocalStore.open(file, scope);
      try {
        await store.ensureCatalog(157);
        await store.resumeOrCreateDraft(draft);
        final product = (await store.search('fixture-0001')).single;
        await store.addLine(
          draftId: draft,
          lineId: '20000000-0000-4000-8000-000000000015',
          productId: product.id,
          quantity: 2,
        );
        await store.setDraftTarget(draft, newName: 'Fixture switch');
        await store.ensureCatalog(5000);
        expect(await store.catalogCount(), 5000);
      } finally {
        await store.close();
      }
      largeSession = await LocalSalesSession.open(
        SyntheticLocalStore.open(file, scope),
        draft,
        157,
        preserveExistingFixture: true,
      );
      await largeSession.close();
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test('QA fixture switch survives reopening without losing draft', () {
    expect(largeSession.products, hasLength(5000));
    expect(largeSession.reusedCache, isTrue);
    expect(largeSession.lines.single.totalLak, 20200);
    expect(largeSession.target.newName, 'Fixture switch');
  });

  testWidgets('Entry point shows the recovered cached Lao Sales snapshot', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(App(openSalesSession: (_) async => session));
    await tester.pumpAndSettle();
    expect(find.text('Kanghan Valley'), findsOneWidget);
    expect(find.text('ແກລເລີຣີຕົວຢ່າງ'), findsOneWidget);
    expect(find.text('ຮ່າງບິນ ທົດລອງ 1'), findsOneWidget);
    expect(find.text('2 ລາຍການ'), findsOneWidget);
    final cards = find.byType(PosProductCard);
    final viewport = tester.getRect(find.byType(GridView));
    final fullyVisible =
        [
              for (var i = 0; i < cards.evaluate().length; i++)
                tester.getRect(cards.at(i)),
            ]
            .where(
              (rect) =>
                  rect.top >= viewport.top - .1 &&
                  rect.bottom <= viewport.bottom + .1,
            )
            .toList();
    expect(fullyVisible.length, greaterThanOrEqualTo(12));
    final firstTwelve = fullyVisible.take(12).toList();
    expect(firstTwelve.map((r) => r.left.round()).toSet(), hasLength(3));
    expect(firstTwelve.map((r) => r.top.round()).toSet(), hasLength(4));
    expect(firstTwelve.map((r) => r.width.round()).toSet(), hasLength(1));
    expect(firstTwelve.map((r) => r.height.round()).toSet(), hasLength(1));
    expect(find.byType(LocalSalesWorkspace), findsOneWidget);
    expect(find.byTooltip('FND-03 QA timings'), findsNothing);
    expect(find.byTooltip('Stop automated searches'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  group('Automated synthetic Sales QA', () {
    for (final fixtureSize in [157, 5000]) {
      testWidgets(
        'QA completes and copies 120 queries at $fixtureSize products',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );

          final operatorSession = fixtureSize == 157 ? session : largeSession;
          final cases = fixtureSearchCases(fixtureSize);
          expect(cases, hasLength(120));
          final countsByQuery = {
            for (final testCase in cases)
              testCase.query: testCase.expectedCount,
          };
          final queriesAndCounts = <SearchCase>[];
          await tester.pumpWidget(
            App(
              openSalesSession: (_) async => operatorSession,
              enableQaRunner: true,
              qaBenchmarkRead: (_, query) async {
                // The native fixture suite separately verifies real SQLite results.
                final count = countsByQuery[query];
                expect(count, isNotNull, reason: 'Unexpected QA query: $query');
                final products = operatorSession.products.take(count!).toList();
                queriesAndCounts.add((
                  query: query,
                  expectedCount: products.length,
                ));
                return products;
              },
            ),
          );
          await tester.pumpAndSettle();

          final category = find.byType(ChoiceChip).at(1);
          await tester.tap(category);
          await tester.pumpAndSettle();
          expect(tester.widget<ChoiceChip>(category).selected, isTrue);
          final grid = find.byType(GridView);
          final scrollable = find.descendant(
            of: grid,
            matching: find.byType(Scrollable),
          );
          ScrollPosition position() =>
              tester.state<ScrollableState>(scrollable).position;

          position().jumpTo(480);
          await tester.pumpAndSettle();
          final originalOffset = position().pixels;
          expect(originalOffset, greaterThan(0));
          final originalCard = tester
              .widget<PosProductCard>(find.byType(PosProductCard).first)
              .key;
          final draft = find.text('ຮ່າງບິນ ${operatorSession.target.newName}');
          expect(draft, findsOneWidget);

          final timings = find.byTooltip('FND-03 QA timings');
          await tester.tap(timings);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Run 120 automated searches'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          for (var i = 0; i < cases.length; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();

          expect(queriesAndCounts, orderedEquals(cases));
          expect(find.byTooltip('Stop automated searches'), findsNothing);
          expect(find.text('2 ລາຍການ'), findsOneWidget);
          expect(draft, findsOneWidget);
          expect(tester.widget<ChoiceChip>(category).selected, isTrue);
          expect(position().pixels, originalOffset);
          expect(
            tester
                .widget<PosProductCard>(find.byType(PosProductCard).first)
                .key,
            originalCard,
          );

          await tester.tap(timings);
          await tester.pumpAndSettle();
          expect(
            find.text('Automated searches: 120/120 complete'),
            findsOneWidget,
          );
          final copiedReports = <String>[];
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              final arguments = call.arguments as Map<Object?, Object?>;
              copiedReports.add(arguments['text'] as String);
            }
            return null;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              SystemChannels.platform,
              null,
            ),
          );
          final copy = find.text('Copy automated report (raw samples)');
          await tester.ensureVisible(copy);
          await tester.pumpAndSettle();
          await tester.tap(copy.hitTestable());
          await tester.pumpAndSettle();

          expect(copiedReports, hasLength(1));
          final report =
              jsonDecode(copiedReports.single) as Map<String, Object?>;
          expect(
            report['kind'],
            'synthetic_automated_search_to_framework_frame',
          );
          expect(report['mode'], 'debug');
          expect(
            report['build'],
            const String.fromEnvironment(
              'POS_BUILD_SHA',
              defaultValue: 'unrecorded',
            ),
          );
          expect(
            report['os'],
            '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
          );
          expect(report['fixture_count'], fixtureSize);
          expect(report['expected_samples'], 120);
          expect(report['completed_samples'], 120);
          expect(report['complete'], isTrue);
          final raw = report['raw_us'] as List<Object?>;
          expect(raw, hasLength(120));
          expect(raw, everyElement(allOf(isA<int>(), greaterThanOrEqualTo(0))));
          final sorted = raw.cast<int>().toList()..sort();
          // Compare the reported nearest ranks with the samples in this test.
          expect(report['p50_ms'], sorted[59] / 1000);
          expect(report['p95_ms'], sorted[113] / 1000);
          expect(report['p99_ms'], sorted[118] / 1000);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets(
      'QA zero-result frame preserves the scrolled operator catalog',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );

        final cases = fixtureSearchCases(157);
        final pending = Completer<List<CachedProduct>>();
        final reads = <String>[];
        await tester.pumpWidget(
          App(
            openSalesSession: (_) async => session,
            enableQaRunner: true,
            qaBenchmarkRead: (_, query) {
              final testCase = cases[reads.length];
              expect(query, testCase.query);
              reads.add(query);
              return reads.length == 10
                  ? pending.future
                  : Future.value(
                      session.products.take(testCase.expectedCount).toList(),
                    );
            },
          ),
        );
        await tester.pumpAndSettle();

        final category = find.byType(ChoiceChip).at(1);
        await tester.tap(category);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(category).selected, isTrue);

        final grid = find.byType(GridView);
        final scrollable = find.descendant(
          of: grid,
          matching: find.byType(Scrollable),
        );
        ScrollPosition position() =>
            tester.state<ScrollableState>(scrollable).position;

        position().jumpTo(480);
        await tester.pumpAndSettle();
        final originalOffset = position().pixels;
        expect(originalOffset, greaterThan(0));
        final gridRect = tester.getRect(grid);
        final operatorCard = tester
            .widget<PosProductCard>(find.byType(PosProductCard).first)
            .key;

        await tester.tap(find.byTooltip('FND-03 QA timings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Run 120 automated searches'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(grid, findsOneWidget);
        expect(tester.getRect(grid), gridRect);
        expect(position().pixels, 0);

        // Pump the actual Sales frames until the ninth case displays no match
        // and the tenth query is deliberately waiting on the read seam.
        for (var i = 0; i < 20 && reads.length < 10; i++) {
          await tester.pump();
        }
        expect(reads, hasLength(10));
        expect(find.text('ບໍ່ພົບເມນູ'), findsOneWidget);
        expect(grid, findsNothing);
        await tester.tap(find.byTooltip('Stop automated searches'));
        await tester.pumpAndSettle();

        pending.complete([session.products.first]);
        await tester.pumpAndSettle();
        expect(tester.getRect(grid), gridRect);
        expect(position().pixels, originalOffset);
        expect(tester.widget<ChoiceChip>(category).selected, isTrue);
        expect(
          tester.widget<PosProductCard>(find.byType(PosProductCard).first).key,
          operatorCard,
        );
        expect(find.text('2 ລາຍການ'), findsOneWidget);

        await tester.tap(find.byTooltip('FND-03 QA timings'));
        await tester.pumpAndSettle();
        expect(
          find.text('Automated searches: 9/120 INCOMPLETE'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'QA search stops on background, route cover and operator stop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(
          App(openSalesSession: (_) async => session, enableQaRunner: true),
        );
        await tester.pumpAndSettle();

        final sheetButton = find.byTooltip('FND-03 QA timings');
        final start = find.text('Run 120 automated searches');
        final stop = find.byTooltip('Stop automated searches');
        final sales = find.byType(LocalSalesWorkspace);
        final firstCard = find.byType(PosProductCard).first;
        final originalCard = tester.widget<PosProductCard>(firstCard).key;

        Future<void> startRun() async {
          await tester.tap(sheetButton);
          await tester.pumpAndSettle();
          await tester.tap(start);
          await tester.pump();
          expect(stop, findsOneWidget);
        }

        Future<void> checkCancelled() async {
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 450));
          expect(stop, findsNothing);
          expect(tester.widget<PosProductCard>(firstCard).key, originalCard);
          expect(find.text('2 ລາຍການ'), findsOneWidget);
          await tester.tap(sheetButton);
          await tester.pumpAndSettle();
          expect(
            find.text('Automated searches: 0/120 INCOMPLETE'),
            findsOneWidget,
          );
          Navigator.of(tester.element(sales)).pop();
          await tester.pumpAndSettle();
        }

        await startRun();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await checkCancelled();

        await startRun();
        final navigator = Navigator.of(tester.element(sales));
        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Text('Covering QA route'),
            ),
          ),
        );
        navigator.pop();
        await checkCancelled();

        await startRun();
        await tester.tap(stop);
        await checkCancelled();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}
