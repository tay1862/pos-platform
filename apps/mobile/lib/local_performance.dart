import 'dart:math' as math;

enum LocalMetric { warmCachedOpen, searchToFrame, tapFeedback }

/// Synthetic QA only. Measurements are event-to-framework post-frame timing,
/// not physical display latency. Keep bounded samples and report actual counts.
class LocalPerformanceProbe {
  LocalPerformanceProbe({required this.enabled, this.maxSamples = 512}) {
    if (maxSamples < 1) throw ArgumentError.value(maxSamples);
  }
  final bool enabled;
  final int maxSamples;
  final _samples = <LocalMetric, List<int>>{};

  void record(LocalMetric metric, Duration duration) {
    if (!enabled || duration.isNegative) return;
    final values = _samples.putIfAbsent(metric, () => <int>[]);
    if (values.length == maxSamples) values.removeAt(0);
    values.add(duration.inMicroseconds);
  }

  ({int count, double p50, double p95, double p99})? summary(
    LocalMetric metric,
  ) {
    final values = _samples[metric];
    if (values == null || values.isEmpty) return null;
    final sorted = List<int>.of(values)..sort();
    double percentile(double fraction) {
      final index = math.max(0, (sorted.length * fraction).ceil() - 1);
      return sorted[index] / 1000;
    }

    return (
      count: sorted.length,
      p50: percentile(.50),
      p95: percentile(.95),
      p99: percentile(.99),
    );
  }

  List<int> samplesUs(LocalMetric metric) =>
      List<int>.unmodifiable(_samples[metric] ?? const <int>[]);

  void reset() => _samples.clear();
}
