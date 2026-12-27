import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_local_store/pos_local_store.dart';
import 'package:pos_mobile/local_performance.dart';
import 'package:pos_mobile/local_search_benchmark.dart';

void main() {
  testWidgets('a stalled query times out and a late result is ignored', (
    tester,
  ) async {
    final run = SearchBenchmarkRun(timeout: const Duration(milliseconds: 10));
    final query = Completer<String>();
    final pending = run.waitFor(query.future);
    await tester.pump(const Duration(milliseconds: 10));

    expect(await pending, isNull);
    expect(run.isCancelled, isTrue);
    query.complete('stale results');
    expect(await run.waitFor(Future.value('another result')), isNull);
  });

  testWidgets('cancel releases a pending frame and rejects its late result', (
    tester,
  ) async {
    final run = SearchBenchmarkRun();
    final frame = Completer<Duration>();
    final pending = run.waitFor(frame.future);
    run.cancel();
    await tester.pump();

    expect(await pending, isNull);
    frame.complete(const Duration(milliseconds: 20));
    expect(run.isCancelled, isTrue);
  });

  test('120 deterministic cases cover multilingual, exact, empty, miss', () {
    for (final size in [157, 5000]) {
      final cases = fixtureSearchCases(size);
      expect(cases, hasLength(120));
      expect(
        cases.where((c) => c.query.isEmpty && c.expectedCount == size),
        hasLength(12),
      );
      expect(cases.where((c) => c.expectedCount == 0), hasLength(12));
      expect(cases.where((c) => c.expectedCount == 1), hasLength(24));
      final drinks = (size + 2) ~/ 3;
      expect(cases.first.expectedCount, drinks);
      expect(cases[1].expectedCount, size - drinks);
      expect(fixtureSearchCases(size), cases);
    }
    expect(() => fixtureSearchCases(0), throwsArgumentError);
  });

  test(
    'runs samples sequentially and stops on explicit invalid frame',
    () async {
      var calls = 0;
      final completed = await runFixtureSearchCases(fixtureSearchCases(157), (
        _,
      ) async {
        calls++;
        return calls < 7;
      });
      expect(calls, 7);
      expect(completed, 6);
    },
  );

  test('report distinguishes incomplete, exports exact raw samples', () {
    final probe = LocalPerformanceProbe(enabled: true);
    probe.record(LocalMetric.searchToFrame, const Duration(microseconds: 1234));
    final report = FixtureSearchReport(
      fixtureCount: 157,
      expectedSamples: 120,
      completed: 1,
      probe: probe,
    );
    expect(report.complete, isFalse);
    final data = jsonDecode(
      report.export(build: 'test', os: 'Android', mode: 'release'),
    ) as Map<String, dynamic>;
    expect(data['raw_us'], [1234]);
    expect(data['p95_ms'], 1.234);
    expect(data['complete'], isFalse);
    expect(data['kind'], 'synthetic_automated_search_to_framework_frame');
  });

  test('all 240 cases match the actual native scoped fixture store', () async {
    final temp = await Directory.systemTemp.createTemp('qa-benchmark-cases-');
    final store = SyntheticLocalStore.open(
      File('${temp.path}/fixture.sqlite'),
      LocalScope(
        '31000000-0000-4000-8000-000000000001',
        '31000000-0000-4000-8000-000000000002',
        '31000000-0000-4000-8000-000000000003',
      ),
    );
    try {
      for (final size in [157, 5000]) {
        await store.ensureCatalog(size);
        final completed = await runFixtureSearchCases(
          fixtureSearchCases(size),
          (testCase) async {
            final actual = await store.search(testCase.query);
            expect(
              actual.length,
              testCase.expectedCount,
              reason: testCase.query,
            );
            return true;
          },
        );
        expect(completed, 120);
      }
    } finally {
      await store.close();
      await temp.delete(recursive: true);
    }
  });
}
