import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/local_performance.dart';
import 'package:pos_mobile/local_search_benchmark.dart';

void main() {
  test('120 deterministic cases cover multilingual, exact, empty, miss', () {
    for (final size in [157, 5000]) {
      final cases = fixtureSearchCases(size);
      expect(cases, hasLength(120));
      expect(cases.where((c) => c.query.isEmpty && c.expectedCount == size),
          hasLength(12));
      expect(cases.where((c) => c.expectedCount == 0), hasLength(12));
      expect(cases.where((c) => c.expectedCount == 1), hasLength(24));
      final drinks = (size + 2) ~/ 3;
      expect(cases.first.expectedCount, drinks);
      expect(cases[1].expectedCount, size - drinks);
      expect(fixtureSearchCases(size), cases);
    }
    expect(() => fixtureSearchCases(0), throwsArgumentError);
  });

  test('runs samples sequentially and stops on explicit invalid frame', () async {
    var calls = 0;
    final completed = await runFixtureSearchCases(
      fixtureSearchCases(157),
      (_) async {
        calls++;
        return calls < 7;
      },
    );
    expect(calls, 7);
    expect(completed, 6);
  });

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
    final data = jsonDecode(report.export(build: 'test', os: 'Android', mode: 'release'))
        as Map<String, dynamic>;
    expect(data['raw_us'], [1234]);
    expect(data['p95_ms'], 1.234);
    expect(data['complete'], isFalse);
    expect(data['kind'], 'synthetic_automated_search_to_framework_frame');
  });
}
