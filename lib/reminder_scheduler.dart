import 'dart:async';

import 'reminder.dart';

class ReminderScheduler {
  ReminderScheduler({
    required this.immediate,
    required this.sync,
    required this.onError,
  });

  final bool immediate;
  final Future<CalendarSyncResult?> Function() sync;
  final void Function(CalendarSyncResult) onError;
  Timer? _timer;
  bool _running = false;
  bool _dirty = false;
  bool _disposed = false;
  int? _lastError;

  void schedule() {
    if (_disposed) return;
    _timer?.cancel();
    if (_running) {
      _dirty = true;
    } else if (immediate) {
      unawaited(_run());
    } else {
      _timer = Timer(const Duration(milliseconds: 500), _run);
    }
  }

  Future<void> _run() async {
    _running = true;
    try {
      final result = await sync();
      if (_disposed || result == null) return;
      if (result.ok) {
        _lastError = null;
      } else if (result.code != _lastError) {
        _lastError = result.code;
        onError(result);
      }
    } finally {
      _running = false;
      if (_dirty) {
        _dirty = false;
        schedule();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
