import 'cloud_store.dart';
import 'groups.dart';

class CloudMetadata {
  CloudMetadata(List<GroupInfo> groups) {
    for (var i = 0; i < groups.length; i++) {
      final g = groups[i];
      _order[g.id] = i;
      _names[g.id] = g.name;
      if (!g.isPublic) _private.add(g.id);
    }
  }

  final _order = <String, int>{};
  final _names = <String, String>{};
  final _private = <String>{};

  CloudEntry pickLatest(Iterable<CloudEntry> rows) {
    var best = rows.first;
    for (final row in rows.skip(1)) {
      if (row.updatedAt > best.updatedAt) {
        best = row;
      } else if (row.updatedAt == best.updatedAt) {
        final bestPrivate = _private.contains(best.groupId);
        final rowPrivate = _private.contains(row.groupId);
        if (rowPrivate != bestPrivate) {
          if (rowPrivate) best = row;
        } else if (row.version > best.version) {
          best = row;
        } else if (row.version == best.version &&
            row.id.compareTo(best.id) < 0) {
          best = row;
        }
      }
    }
    return best;
  }

  List<String> namesOf(Set<String> ids) {
    final ordered = ids.where(_names.containsKey).toList()
      ..sort((a, b) => (_order[a] ?? 0).compareTo(_order[b] ?? 0));
    return [for (final id in ordered) _names[id]!.isEmpty ? id : _names[id]!];
  }

  String _personOf(CloudEntry row) {
    if (row.updatedBy == 'admin') return '';
    final name = row.updatedByName.trim();
    return name.isNotEmpty ? name : row.author.trim();
  }

  // 最新改动：修改过取最新修改行；都是新建取最早一行；没有存活行表示已删除
  ({String person, int time, String action}) changeOf(
    List<CloudEntry> rows,
    List<CloudEntry> liveRows,
  ) {
    if (liveRows.isEmpty) {
      if (rows.isEmpty) return (person: '', time: 0, action: '');
      final last = pickLatest(rows);
      return (person: _personOf(last), time: last.updatedAt, action: '');
    }
    final modified = liveRows
        .where((e) => e.version > 1)
        .toList(growable: false);
    if (modified.isNotEmpty) {
      final row = pickLatest(modified);
      return (person: _personOf(row), time: row.updatedAt, action: '修改');
    }
    var earliest = liveRows.first;
    for (final row in liveRows.skip(1)) {
      if (row.updatedAt < earliest.updatedAt ||
          (row.updatedAt == earliest.updatedAt &&
              (row.version < earliest.version ||
                  (row.version == earliest.version &&
                      row.id.compareTo(earliest.id) < 0)))) {
        earliest = row;
      }
    }
    return (
      person: earliest.author.trim(),
      time: earliest.updatedAt,
      action: '创建',
    );
  }
}
