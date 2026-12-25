import 'dart:async';

class SyncScheduler {
  SyncScheduler(this._sync);

  final Future<bool> Function(bool silent) _sync;
  static const _retry = [1, 2, 4, 8, 15];
  int _failures = 0;
  Future<void>? _running;
  Timer? _timer;
  bool _foreground = true;
  bool _disposed = false;

  void setForeground(bool value) {
    _foreground = value;
    if (!value) _timer?.cancel();
  }

  Future<void> request({bool silent = false, bool afterWrite = false}) async {
    if (_disposed || (silent && !_foreground)) return;
    final running = _running;
    if (running != null) {
      await running;
      if (afterWrite) await request();
      return;
    }
    _timer?.cancel();
    if (!silent) _failures = 0;
    final task = _run(silent);
    _running = task;
    try {
      await task;
    } finally {
      _running = null;
    }
  }

  Future<void> _run(bool silent) async {
    var ok = false;
    try {
      ok = await _sync(silent);
    } finally {
      final minutes = ok ? 4 : _retry[_failures];
      if (ok) {
        _failures = 0;
      } else if (_failures < _retry.length - 1) {
        _failures++;
      }
      if (!_disposed && _foreground) {
        _timer = Timer(Duration(minutes: minutes), () => request(silent: true));
      }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
