import 'dart:async';
import 'dart:convert';

import 'local_performance.dart';

/// The fixture names/SKU mirror the synthetic local-store catalog. No
/// restaurant data enters this sequence.
typedef SearchCase = ({String query, int expectedCount});

List<SearchCase> fixtureSearchCases(int fixtureCount) {
  if (fixtureCount != 157 && fixtureCount != 5000) {
    throw ArgumentError.value(fixtureCount, 'fixtureCount');
  }
  final drinks = (fixtureCount + 2) ~/ 3;
  final food = fixtureCount - drinks;
  return List<SearchCase>.unmodifiable([
    for (var round = 0; round < 12; round++) ...[
      (query: 'ກາເຟ', expectedCount: drinks),
      (query: 'Food', expectedCount: food),
      (query: 'กาแฟ', expectedCount: drinks),
      (query: 'ອາຫານ', expectedCount: food),
      (query: 'Coffee', expectedCount: drinks),
      (query: 'อาหาร', expectedCount: food),
      (
        query:
            'FIXTURE-${((round * 137 + 1) % fixtureCount).toString().padLeft(4, '0')}',
        expectedCount: 1,
      ),
      (query: '', expectedCount: fixtureCount),
      (query: 'NO-MATCH-QA-$round', expectedCount: 0),
      (
        query:
            'fixture-${((round * 53 + 2) % fixtureCount).toString().padLeft(4, '0')}',
        expectedCount: 1,
      ),
    ],
  ]);
}

/// Separate automated samples from human tap/search samples. A false return
/// explicitly stops the sequence: never turn a failed/hidden/stale frame into
/// a successful performance sample. The caller performs the real query/render.
Future<int> runFixtureSearchCases(
  List<SearchCase> cases,
  Future<bool> Function(SearchCase) sample,
) async {
  var completed = 0;
  for (final testCase in cases) {
    if (!await sample(testCase)) break;
    completed++;
  }
  return completed;
}

/// Cancels a run for good, including when visibility returns before the
/// pending query or frame finishes. Only one operation is awaited at a time.
class SearchBenchmarkRun {
  SearchBenchmarkRun({this.timeout = const Duration(seconds: 3)});

  final Duration timeout;
  final _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;

  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }

  Future<T?> waitFor<T extends Object>(Future<T> operation) async {
    final result =
        await Future.any<T?>([
          operation,
          _cancelled.future.then<T?>((_) => null),
        ]).timeout(
          timeout,
          onTimeout: () {
            cancel();
            return null;
          },
        );
    return isCancelled ? null : result;
  }
}

class FixtureSearchReport {
  FixtureSearchReport({
    required this.fixtureCount,
    required this.expectedSamples,
    required this.completed,
    required this.probe,
  });

  final int fixtureCount, expectedSamples, completed;
  final LocalPerformanceProbe probe;
  bool get complete =>
      completed == expectedSamples &&
      probe.summary(LocalMetric.searchToFrame)?.count == expectedSamples;

  String export({
    required String build,
    required String os,
    required String mode,
  }) {
    final summary = probe.summary(LocalMetric.searchToFrame);
    return jsonEncode({
      'kind': 'synthetic_automated_search_to_framework_frame',
      'build': build,
      'os': os,
      'mode': mode,
      'fixture_count': fixtureCount,
      'expected_samples': expectedSamples,
      'completed_samples': completed,
      'complete': complete,
      'p50_ms': summary?.p50,
      'p95_ms': summary?.p95,
      'p99_ms': summary?.p99,
      'raw_us': probe.samplesUs(LocalMetric.searchToFrame),
    });
  }
}
