import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/local_performance.dart';

void main() {
  test('bounded nearest-rank timing and actual sample count', () {
    final probe = LocalPerformanceProbe(enabled: true, maxSamples: 20);
    for (var i = 1; i <= 20; i++) {
      probe.record(LocalMetric.searchToFrame, Duration(milliseconds: i));
    }
    expect(probe.summary(LocalMetric.searchToFrame), (
      count: 20,
      p50: 10.0,
      p95: 19.0,
      p99: 20.0,
    ));
    probe.record(LocalMetric.searchToFrame, const Duration(milliseconds: 21));
    expect(probe.summary(LocalMetric.searchToFrame)?.p95, 20.0);
    expect(probe.summary(LocalMetric.warmCachedOpen), isNull);
    probe.reset();
    expect(probe.summary(LocalMetric.searchToFrame), isNull);
  });

  test('disabled probe records nothing', () {
    final probe = LocalPerformanceProbe(enabled: false);
    probe.record(LocalMetric.tapFeedback, const Duration(milliseconds: 10));
    expect(probe.summary(LocalMetric.tapFeedback), isNull);
  });
}
