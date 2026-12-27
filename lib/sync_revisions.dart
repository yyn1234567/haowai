import 'sync_metrics.dart';

class SyncRevisions {
  const SyncRevisions(this.epoch, this.groups, this.messages, this.popups);
  final String epoch;
  final int groups;
  final int messages;
  final int popups;

  static SyncRevisions? parse(Map<String, dynamic> data) {
    final epoch = data['epoch'];
    final raw = data['revisions'];
    if (epoch is! String || epoch.isEmpty || raw is! Map) return null;
    if (raw case {'groups': int g, 'messages': int m, 'popups': int p}) {
      if (g >= 0 && m >= 0 && p >= 0) return SyncRevisions(epoch, g, m, p);
    }
    return null;
  }
}

class RevisionLoader {
  Future<bool>? _running;
  Record? _target;
  int _generation = 0;

  void reset() {
    _generation++;
    _running = null;
    _target = null;
  }

  Future<bool> run(Future<bool> Function() fetch, {Record? target}) async {
    final generation = _generation;
    while (_running != null) {
      final current = _running!;
      if (target == null || target == _target) return current;
      await current;
      if (generation != _generation) return false;
    }
    _target = target;
    final task = _running = fetch();
    try {
      return await task;
    } finally {
      if (identical(_running, task)) {
        _running = null;
        _target = null;
      }
    }
  }

  Future<bool>? get running => _running;
}

class SyncRefresh {
  (String, String, String, int, int)? _groups;
  (String, String, String, int)? _popups;

  Future<void> refresh({
    required SyncRevisions? revisions,
    required String server,
    required String member,
    required Future<bool> Function(Record?) groups,
    required Future<bool> Function(Record?) popups,
    required bool groupsReady,
    required bool popupsReady,
  }) async {
    final r = revisions;
    final g = r == null
        ? null
        : (server, member, r.epoch, r.groups, r.messages);
    final p = r == null ? null : (server, member, r.epoch, r.popups);
    Future<void> loadGroups() async {
      if (!groupsReady || g == null || g != _groups) {
        _groups = null;
        if (await groups(g)) {
          _groups = g;
        } else {
          SyncMetrics.current?.failed = true;
        }
      }
    }

    Future<void> loadPopups() async {
      if (!popupsReady || p == null || p != _popups) {
        _popups = null;
        if (await popups(p)) {
          _popups = p;
        } else {
          SyncMetrics.current?.failed = true;
        }
      }
    }

    await Future.wait([loadGroups(), loadPopups()]);
  }
}
