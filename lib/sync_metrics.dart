import 'dart:async';
import 'dart:developer' as developer;

class SyncMetrics {
  static final _key = Object();
  static SyncMetrics? get current => Zone.current[_key] as SyncMetrics?;
  static final _idle = _Samples();
  static final _changed = _Samples();

  int requests = 0;
  int bytes = 0;
  bool failed = false;
  bool changed = false;
  int unchangedRefreshes = 0;

  static Future<bool> measure(Future<bool> Function() run) async {
    final sample = SyncMetrics();
    final timer = Stopwatch()..start();
    var ok = false;
    try {
      ok = await runZoned(run, zoneValues: {_key: sample});
      return ok;
    } finally {
      if (sample.requests > 0) {
        final active = sample.changed || sample.requests > 1;
        (active ? _changed : _idle).record(
          sample,
          timer.elapsedMilliseconds,
          ok,
          active,
        );
      }
    }
  }
}

class _Samples {
  final _times = <int>[];
  int _requests = 0;
  int _bytes = 0;
  int _errors = 0;
  int _unchangedRefreshes = 0;

  void record(SyncMetrics sample, int elapsed, bool ok, bool active) {
    _times.add(elapsed);
    _requests += sample.requests;
    _unchangedRefreshes += sample.unchangedRefreshes;
    _bytes += sample.bytes;
    if (!ok || sample.failed) _errors++;
    if (_times.length < 100) return;
    _times.sort();
    developer.log(
      'active=$active rounds=100 requests=$_requests responseBytes=$_bytes p95Ms=${_times[94]} failurePercent=$_errors unchangedRefreshes=$_unchangedRefreshes',
      name: 'sync',
    );
    _times.clear();
    _requests = _bytes = _errors = _unchangedRefreshes = 0;
  }
}
