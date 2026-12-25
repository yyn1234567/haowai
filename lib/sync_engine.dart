import 'attachments.dart';

import 'dart:math';

import 'package:flutter/foundation.dart';

import 'account.dart';
import 'api.dart';
import 'board_store.dart';
import 'cloud_store.dart';
import 'groups.dart';
import 'hidden_store.dart';
import 'image_store.dart';
import 'limits.dart';
import 'model.dart';
import 'server_config.dart';

// 云端页里公告的显示内容
enum CloudTag { added, modified, conflict, removed }

extension CloudTagView on CloudTag {
  String get label => switch (this) {
    CloudTag.added => '新',
    CloudTag.modified => '改',
    CloudTag.conflict => '冲突',
    CloudTag.removed => '删',
  };
}

// 云端页的一条：云端行 + 本机同一条内容（如果有）
class CloudItem {
  const CloudItem({
    required this.tag,
    required this.entry,
    this.local,
    this.entries = const [],
    this.announcementId = '',
    this.groupIds = const <String>{},
    this.groupNames = const [],
    this.changePerson = '',
    this.changeTime = 0,
    this.changeAction = '',
  });

  final CloudTag tag;
  final CloudEntry entry;

  // 本机同一条的内容；removed 时是保留的本地副本
  final Block? local;

  // 这条公告在所有可见群里的云端行
  final List<CloudEntry> entries;

  final String announcementId;
  final Set<String> groupIds;
  final List<String> groupNames;

  // 最新变动人 / 时间 / 动作（创建、修改），只看可见且存活的行
  final String changePerson;
  final int changeTime;
  final String changeAction;

  String get id => announcementId.isNotEmpty ? announcementId : entry.id;
  Block? get block => entry.block;
  String get groupId => entry.groupId;
  String get groupName => entry.groupName;
}

// 切换服务器后的一次对账结果
class SwitchResult {
  const SwitchResult({this.pulled = 0, this.pushed = 0, this.failed = 0});

  final int pulled;
  final int pushed;
  final int failed;
}

// 本地这条是不是自己发布的（空作者按自己的算）
bool isOwnBlock(StoredBlock e) =>
    e.authorId.isEmpty || e.authorId == accountStore.memberId;

// 同步引擎：按群拉服务端变更进云端镜像、推本机明确要同步的改动
// 一条公告跨群共用一个逻辑 id，每个群服务端各有一行
class SyncEngine extends ChangeNotifier {
  SyncEngine({required this.store, required this.api, required this.cloud});

  final BoardStore store;
  final Api api;
  final CloudStore cloud;

  bool _syncing = false;
  bool _synced = false;
  String? _error;
  int _serverNow = 0;
  Future<void>? _pendingSync;
  String? _cloudItemsKey;
  List<CloudItem>? _cloudItemsCache;
  String? _noticeKey;
  Set<String>? _noticeCache;

  // 同步和改同步范围不能交叉执行：否则删掉的云端行会被旧绑定重新写回去
  // 公告就“游离”在云端了。所有会改云端绑定的操作都排到这一条链上
  Future<void> _chain = Future.value();

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _chain.then((_) => action());
    _chain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  bool get syncing => _syncing;
  bool get synced => _synced;
  String? get error => _error;
  int get serverNow => _serverNow;

  String _keyOfCloud(CloudEntry e) =>
      e.announcementId.isNotEmpty ? e.announcementId : e.id;

  bool _isPrivateGroup(String groupId) {
    final g = groupStore.groupOf(groupId);
    return g != null && !g.isPublic;
  }

  CloudEntry _pickLatest(Iterable<CloudEntry> rows) {
    var best = rows.first;
    for (final row in rows.skip(1)) {
      if (row.updatedAt > best.updatedAt) {
        best = row;
      } else if (row.updatedAt == best.updatedAt) {
        final bestPrivate = _isPrivateGroup(best.groupId);
        final rowPrivate = _isPrivateGroup(row.groupId);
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

  List<String> _namesOf(Set<String> ids) {
    final byId = <String, GroupInfo>{};
    final order = <String, int>{};
    for (var i = 0; i < groupStore.groups.length; i++) {
      final g = groupStore.groups[i];
      byId[g.id] = g;
      order[g.id] = i;
    }
    final ordered = ids.where(byId.containsKey).toList()
      ..sort((a, b) => (order[a] ?? 0).compareTo(order[b] ?? 0));
    return [
      for (final id in ordered) byId[id]!.name.isEmpty ? id : byId[id]!.name,
    ];
  }

  String _personOf(CloudEntry row) {
    if (row.updatedBy == 'admin') return '';
    final name = row.updatedByName.trim();
    return name.isNotEmpty ? name : row.author.trim();
  }

  // 最新改动：修改过取最新修改行；都是新建取最早一行；没有存活行表示已删除
  ({String person, int time, String action}) _changeOf(
    List<CloudEntry> rows,
    List<CloudEntry> liveRows,
  ) {
    if (liveRows.isEmpty) {
      if (rows.isEmpty) return (person: '', time: 0, action: '');
      final last = _pickLatest(rows);
      return (person: _personOf(last), time: last.updatedAt, action: '');
    }
    final modified = liveRows
        .where((e) => e.version > 1)
        .toList(growable: false);
    if (modified.isNotEmpty) {
      final row = _pickLatest(modified);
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

  // ---------- 云端页 ----------

  List<CloudItem> get cloudItems {
    final key = '${store.revision}|${cloud.revision}|${groupStore.revision}';
    final cached = _cloudItemsCache;
    if (cached != null && _cloudItemsKey == key) return cached;
    final items = _buildCloudItems();
    _cloudItemsCache = items;
    _cloudItemsKey = key;
    return items;
  }

  List<CloudItem> _buildCloudItems() {
    final visible = groupStore.visibleIds.toSet();
    final originKeys = <String>{
      for (final e in store.allEntries)
        if (e.originId.isNotEmpty) e.originId,
    };
    final originAnnouncements = <String>{};
    if (originKeys.isNotEmpty) {
      for (final entry in cloud.entries) {
        final key = _keyOfCloud(entry);
        if (originKeys.contains(entry.id) ||
            originKeys.contains(entry.announcementId) ||
            originKeys.contains(key)) {
          originAnnouncements.add(key);
        }
      }
    }
    final byAnnouncement = <String, List<CloudEntry>>{};
    for (final entry in cloud.entries) {
      if (entry.groupId.isNotEmpty && !visible.contains(entry.groupId)) {
        continue;
      }
      byAnnouncement.putIfAbsent(_keyOfCloud(entry), () => []).add(entry);
    }
    final localByAnnouncement = <String, StoredBlock>{};
    for (final e in store.allEntries) {
      final key = e.announcementId.isNotEmpty ? e.announcementId : e.block.id;
      localByAnnouncement.putIfAbsent(key, () => e);
    }

    final items = <CloudItem>[];
    for (final group in byAnnouncement.entries) {
      final key = group.key;
      if (originAnnouncements.contains(key)) continue;
      final rows = group.value;
      final liveRows = rows
          .where((e) => !e.deleted && e.block != null)
          .toList(growable: false);
      final local = localByAnnouncement[key];
      if (local == null) {
        if (liveRows.isEmpty) continue;
        final primary = _pickLatest(liveRows);
        final groupIds = {
          for (final r in liveRows)
            if (r.groupId.isNotEmpty) r.groupId,
        };
        final change = _changeOf(rows, liveRows);
        items.add(
          CloudItem(
            tag: CloudTag.added,
            entry: primary,
            entries: rows,
            announcementId: key,
            groupIds: groupIds,
            groupNames: _namesOf(groupIds),
            changePerson: change.person,
            changeTime: change.time,
            changeAction: change.action,
          ),
        );
        continue;
      }

      final pendingModified = <CloudEntry>[];
      final pendingRemoved = <CloudEntry>[];
      for (final row in rows) {
        final boundId = local.syncIds[row.groupId];
        if (row.deleted) {
          if (boundId == row.id) pendingRemoved.add(row);
          continue;
        }
        if (row.block == null) continue;
        if (boundId == row.id) {
          final known = local.versionFor(row.groupId);
          if (row.version > known && !local.block.sameContent(row.block!)) {
            pendingModified.add(row);
          }
        } else if (boundId == null && !local.block.sameContent(row.block!)) {
          pendingModified.add(row);
        }
      }
      final hasConflict = local.conflictGroups.any(visible.contains);
      CloudTag? tag;
      if ((local.dirty &&
              (pendingModified.isNotEmpty || pendingRemoved.isNotEmpty)) ||
          hasConflict) {
        tag = CloudTag.conflict;
      } else if (pendingModified.isNotEmpty) {
        tag = CloudTag.modified;
      } else if (pendingRemoved.isNotEmpty) {
        tag = CloudTag.removed;
      }
      if (tag == null) continue;

      final liveGroupIds = <String>{
        for (final r in liveRows)
          if (r.groupId.isNotEmpty) r.groupId,
      };
      final groupIds = liveGroupIds.isNotEmpty
          ? liveGroupIds
          : <String>{
              for (final r in rows)
                if (r.groupId.isNotEmpty) r.groupId,
              for (final g in local.syncIds.keys)
                if (visible.contains(g)) g,
            };
      final CloudEntry primary;
      if (pendingModified.isNotEmpty) {
        primary = _pickLatest(pendingModified);
      } else if (pendingRemoved.isNotEmpty) {
        primary = pendingRemoved.first;
      } else {
        primary = _pickLatest(liveRows);
      }
      final change = _changeOf(rows, liveRows);
      items.add(
        CloudItem(
          tag: tag,
          entry: primary,
          local: local.block,
          entries: rows,
          announcementId: key,
          groupIds: groupIds,
          groupNames: _namesOf(groupIds),
          changePerson: change.person,
          changeTime: change.time,
          changeAction: change.action,
        ),
      );
    }

    int rank(CloudTag tag) => switch (tag) {
      CloudTag.conflict => 0,
      CloudTag.modified => 1,
      CloudTag.added => 2,
      CloudTag.removed => 3,
    };
    int startOf(CloudItem item) {
      final b = item.block ?? item.local;
      if (b == null || b.times.isEmpty) return 0;
      return b.times.first.start;
    }

    items.sort((a, b) {
      final r = rank(a.tag).compareTo(rank(b.tag));
      if (r != 0) return r;
      final s = startOf(a).compareTo(startOf(b));
      return s != 0 ? s : a.id.compareTo(b.id);
    });
    return items;
  }

  int get pendingCount =>
      cloudItems.where((e) => !hiddenStore.contains(e.id)).length;

  // 首页公告需要显示黄空圈的本地公告 id
  Set<String> get noticeIds {
    final key = '${store.revision}|${cloud.revision}|${groupStore.revision}';
    final cached = _noticeCache;
    if (cached != null && _noticeKey == key) return cached;
    final ids = <String>{};
    final visible = groupStore.visibleIds.toSet();
    for (final e in store.allEntries) {
      if (e.conflictGroups.any(visible.contains)) ids.add(e.block.id);
      if (e.uploaded && e.dirty) ids.add(e.block.id);
    }
    for (final item in cloudItems) {
      if (item.tag == CloudTag.added) continue;
      final local =
          store.entryForAnnouncement(item.announcementId) ??
          store.entryOf(item.announcementId);
      if (local != null) ids.add(local.block.id);
    }
    final out = Set<String>.unmodifiable(ids);
    _noticeCache = out;
    _noticeKey = key;
    return out;
  }

  // 本机这条现在同步在哪些可见群里
  Set<String> syncGroupsOf(String id) {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return const <String>{};
    final visible = groupStore.visibleIds.toSet();
    return e.groups.where(visible.contains).toSet();
  }

  // ---------- 同步 ----------

  Future<void> sync() async {
    if (!accountStore.online) {
      _error = null;
      notifyListeners();
      return;
    }
    final running = _pendingSync;
    if (running != null) {
      await running;
      return;
    }
    final future = _locked(_syncNow);
    _pendingSync = future;
    try {
      await future;
    } finally {
      if (identical(_pendingSync, future)) _pendingSync = null;
    }
  }

  Future<void> _syncNow() async {
    _syncing = true;
    _error = null;
    notifyListeners();

    String? failure;
    try {
      if (!groupStore.loaded ||
          groupStore.groups.isEmpty ||
          groupStore.error != null) {
        await groupStore.load(force: true);
      }
      if (groupStore.error != null) failure ??= groupStore.error;
      if (groupStore.loaded &&
          groupStore.error == null &&
          groupStore.groups.isNotEmpty) {
        await store.pruneBindings({for (final g in groupStore.groups) g.id});
      }
      final epochAtStart = store.epoch;
      final groups = groupStore.visibleGroups;
      final cursors = {
        for (final g in groups)
          g.id: cloud.verifiedCursor(g.id, store.cursorFor(g.id), epochAtStart),
      };
      final pulls = groups.isEmpty
          ? const <String, PullData>{}
          : await api.pullAll(cursors: cursors, epoch: epochAtStart);
      final cursorUpdates = <String, int>{};
      String? epochUpdate;
      var boardChanged = false;
      for (final g in groups) {
        final data = pulls[g.id];
        if (data == null) continue;
        _serverNow = data.now;
        if (data.full) cloud.removeGroup(g.id);
        cloud.applyPull(g.id, data);
        if (await _applyPulled(g.id, data.items)) boardChanged = true;
        if (data.full) {
          await store.pruneGroupBindings(g.id, {
            for (final item in data.items) item.id,
          });
        }
        cursorUpdates[g.id] = data.rev;
        if (data.epoch.isNotEmpty) epochUpdate = data.epoch;
      }
      if (await _relinkOwnCloud()) boardChanged = true;
      if (store.mergeDuplicateAnnouncements()) boardChanged = true;
      var syncStateChanged = epochUpdate != null && epochUpdate != store.epoch;
      if (!syncStateChanged) {
        for (final e in cursorUpdates.entries) {
          if (store.cursorFor(e.key) != e.value) {
            syncStateChanged = true;
            break;
          }
        }
      }
      if (boardChanged || syncStateChanged) {
        await store.commit(
          cursors: cursorUpdates,
          epoch: epochUpdate,
          notify: boardChanged,
        );
      }
      cloud.pruneTombstones((entry) {
        if (store.entryForAnnouncement(entry.announcementId) != null) {
          return true;
        }
        if (entry.groupId.isNotEmpty &&
            store.entryForRemote(entry.id, entry.groupId) != null) {
          return true;
        }
        return store.entryOf(entry.id) != null;
      });
      await cloud.commit();
      failure ??= await _pushDirty();
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = '$e';
    } finally {
      _error = failure;
      _syncing = false;
      if (failure == null) _synced = true;
      notifyListeners();
    }
  }

  // 拉回来的每条：更新版本、补绑定；远端变化不自动覆盖本机内容
  Future<bool> _applyPulled(String groupId, List<RemoteBlock> items) async {
    var changed = false;
    for (final item in items) {
      final aid = item.announcementId.isNotEmpty
          ? item.announcementId
          : item.id;
      var local = store.entryForRemote(item.id, groupId);
      local ??= store.entryForAnnouncement(aid);
      if (local == null) continue;
      if (aid.isNotEmpty &&
          local.announcementId != aid &&
          (local.announcementId.isEmpty ||
              local.announcementId == local.block.id)) {
        local.announcementId = aid;
        changed = true;
      }
      if (item.deleted) continue;
      if (item.block == null) continue;
      final boundId = local.syncIds[groupId];
      if (boundId == null) {
        if (local.syncIds.containsKey(groupId)) continue;
        final same = local.block.sameContent(item.block!);
        local.syncIds[groupId] = item.id;
        local.syncVersions[groupId] = same ? item.version : 0;
        if (!same && local.dirty) local.conflictGroups.add(groupId);
        if (same) local.conflictGroups.remove(groupId);
        local.localOnly = false;
        changed = true;
        continue;
      }
      if (boundId != item.id) continue;
      final known = local.versionFor(groupId);
      if (item.version <= known) continue;
      if (local.block.sameContent(item.block!)) {
        local.syncVersions[groupId] = item.version;
        local.conflictGroups.remove(groupId);
        changed = true;
        continue;
      }
      if (local.dirty) {
        local.conflictGroups.add(groupId);
        changed = true;
      }
    }
    return changed;
  }

  // 云端有自己发的行、本地却没有绑定：补回绑定
  Future<bool> _relinkOwnCloud() async {
    final me = accountStore.memberId;
    if (me.isEmpty) return false;
    final visible = groupStore.visibleIds.toSet();
    var changed = false;
    for (final entry in cloud.entries) {
      final block = entry.block;
      if (entry.deleted || block == null) continue;
      if (entry.groupId.isNotEmpty && !visible.contains(entry.groupId)) {
        continue;
      }
      if (store.entryForRemote(entry.id, entry.groupId) != null) continue;
      StoredBlock? match;
      final byAnnouncement = store.entryForAnnouncement(entry.announcementId);
      if (byAnnouncement != null && !byAnnouncement.localOnly) {
        match = byAnnouncement;
      }
      if (match != null && match.syncIds.containsKey(entry.groupId)) continue;
      if (match == null) {
        if (entry.authorId != me) continue;
        for (final local in store.allEntries) {
          if (!isOwnBlock(local)) continue;
          if (local.localOnly || local.originId.isNotEmpty) continue;
          if (local.syncIds.isNotEmpty) continue;
          if (!local.block.sameContent(block)) continue;
          match = local;
          break;
        }
      }
      if (match == null) continue;
      final same = match.block.sameContent(block);
      if (entry.announcementId.isNotEmpty) {
        match.announcementId = entry.announcementId;
      }
      match.syncIds[entry.groupId] = entry.id;
      match.syncVersions[entry.groupId] = same ? entry.version : 0;
      if (!same && match.dirty) match.conflictGroups.add(entry.groupId);
      match.localOnly = false;
      changed = true;
    }
    return changed;
  }

  // ---------- 切换服务器 ----------

  Future<SwitchResult> switchServer(String url) {
    if (_syncing) {
      return Future.error(ApiException('正在同步，请稍后再试'));
    }
    return _locked(() => _switchServer(url));
  }

  Future<SwitchResult> _switchServer(String url) async {
    final oldUrl = api.baseUrl;
    try {
      api.setBaseUrl(url);
      await api.health();
      await serverConfig.set(url);
      await store.resetSyncState();
      await store.clearSyncBindings();
      cloud.clear();
      await cloud.commit();
      groupStore.reset();
      _synced = false;
      _error = null;
      return const SwitchResult();
    } catch (e) {
      api.setBaseUrl(oldUrl);
      throw e is ApiException ? e : ApiException('$e');
    }
  }

  // ---------- 推本机改动 ----------

  Future<String?> _pushDirty() async {
    final dirty = store.dirtyEntries;
    if (dirty.isEmpty) return null;
    String? failure;
    for (final e in dirty) {
      try {
        await _pushEntry(e);
      } on ApiException catch (err) {
        failure ??= err.message;
      } catch (e) {
        failure ??= '$e';
      }
    }
    await store.commit();
    await cloud.commit();
    return failure;
  }

  // 把一条本机公告的内容推到它同步的可见群；每个群独立比对版本
  Future<bool> _pushEntry(StoredBlock entry, {Set<String>? onlyGroups}) async {
    final sent = entry.block;
    final sentAt = entry.updatedAt;
    final invalid = validateBlock(sent);
    if (invalid != null) throw ApiException(invalid);
    final visible = groupStore.visibleIds.toSet();
    final all = entry.bindings;
    final bindings = all
        .where(
          (b) =>
              visible.contains(b.groupId) &&
              !entry.conflictGroups.contains(b.groupId) &&
              (onlyGroups == null || onlyGroups.contains(b.groupId)),
        )
        .toList(growable: false);
    if (bindings.isEmpty) return false;
    final requireLocal = bindings.every((b) => b.version == 0);
    try {
      await attachmentStore.uploadAll(sent.attachments, api: api);
      await _ensureImages(sent, requireLocal: requireLocal);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('图片上传失败');
    }

    String? firstError;
    var confirmed = 0;
    for (final b in bindings) {
      if (entry.syncIds[b.groupId] != b.remoteId) continue;
      PutOutcome out;
      try {
        out = await api.putBlock(
          sent,
          remoteId: b.remoteId,
          groupId: b.groupId,
          baseVersion: b.version,
          updatedAt: sentAt,
          updatedBy: entry.updatedBy,
          originId: entry.originId,
          announcementId: entry.announcementId,
        );
      } on ApiException catch (e) {
        firstError ??= e.message;
        continue;
      }
      if (entry.syncIds[b.groupId] != b.remoteId) continue;
      if (!out.conflict) {
        confirmed++;
        entry.syncVersions[b.groupId] = out.version;
        entry.conflictGroups.remove(b.groupId);
        final item = out.item;
        if (item != null) {
          cloud.putRemote(item);
        } else {
          final existing = cloud.entryOf(b.remoteId);
          cloud.putRemote(
            RemoteBlock(
              id: b.remoteId,
              announcementId: entry.announcementId,
              block: sent,
              version: out.version,
              updatedAt: sentAt,
              updatedBy: accountStore.memberId,
              updatedByName: accountStore.username,
              createdAt: existing?.createdAt ?? 0,
              deleted: false,
              groupId: b.groupId,
              authorId: entry.authorId.isNotEmpty
                  ? entry.authorId
                  : (existing?.authorId ?? accountStore.memberId),
              author: existing != null && existing.author.isNotEmpty
                  ? existing.author
                  : accountStore.username,
              allowOthers: existing?.allowOthers ?? true,
              originId: entry.originId,
            ),
          );
        }
        continue;
      }
      final item = out.item;
      if (item == null) {
        firstError ??= '同步失败';
        continue;
      }
      cloud.putRemote(item);
      if (item.deleted) {
        entry.conflictGroups.add(b.groupId);
        continue;
      }
      if (item.block != null && item.block!.sameContent(sent)) {
        confirmed++;
        entry.syncVersions[b.groupId] = item.version;
        entry.conflictGroups.remove(b.groupId);
        continue;
      }
      entry.conflictGroups.add(b.groupId);
    }
    if (firstError != null) throw ApiException(firstError);
    final hasConflict = entry.conflictGroups.any(visible.contains);
    if (!hasConflict &&
        entry.updatedAt == sentAt &&
        entry.block.sameContent(sent)) {
      entry.dirty = false;
      return confirmed == all.length;
    }
    return false;
  }

  // 删掉一条公告在所有群里的副本；removeLocal 时连本机一起清掉
  Future<void> _deleteAllRemote(
    StoredBlock entry, {
    required bool removeLocal,
  }) async {
    for (final b in entry.bindings) {
      var base = b.version;
      var done = false;
      for (var attempt = 0; attempt < 4 && !done; attempt++) {
        final out = await api.deleteBlock(
          b.remoteId,
          groupId: b.groupId,
          baseVersion: base,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
          updatedBy: store.deviceId,
        );
        if (!out.conflict) {
          done = true;
          break;
        }
        final item = out.item;
        if (item != null && item.deleted) {
          done = true;
          break;
        }
        if (item == null) break;
        base = item.version;
      }
      if (!done) throw ApiException('删除失败，请稍后重试');
      cloud.forget(b.remoteId);
      entry.syncIds.remove(b.groupId);
      entry.syncVersions.remove(b.groupId);
      entry.conflictGroups.remove(b.groupId);
    }
    if (entry.syncIds.isEmpty) entry.dirty = false;
    if (removeLocal) store.removeEntry(entry.block.id);
  }

  // ---------- 上云 / 同步范围 ----------

  // 把一条本地公告同步到这些群（已勾选但未绑定过的补建云端行，取消的删掉）
  Future<void> setSyncGroups(String id, Set<String> groupIds) =>
      _locked(() => _setSyncGroups(id, groupIds));

  Future<void> _setSyncGroups(String id, Set<String> groupIds) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) throw ApiException('公告不存在');
    final allowed = {
      for (final g in groupStore.groups)
        if (g.visible) g.id,
    };
    final targets = groupIds.where(allowed.contains).toSet();
    final remove = e.groups
        .where((g) => allowed.contains(g) && !targets.contains(g))
        .toList(growable: false);
    for (final g in remove) {
      final remoteId = e.syncIds[g];
      if (remoteId == null || remoteId.isEmpty) {
        e.syncIds.remove(g);
        e.syncVersions.remove(g);
        e.conflictGroups.remove(g);
        continue;
      }
      var base = e.versionFor(g);
      var done = false;
      for (var attempt = 0; attempt < 4 && !done; attempt++) {
        try {
          final out = await api.deleteBlock(
            remoteId,
            groupId: g,
            baseVersion: base,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
            updatedBy: store.deviceId,
          );
          if (!out.conflict) {
            done = true;
            break;
          }
          final item = out.item;
          if (item == null || item.deleted) {
            done = true;
            break;
          }
          base = item.version;
        } on ApiException catch (err) {
          if (err.status == 403) {
            done = true;
            break;
          }
          rethrow;
        }
      }
      if (!done) throw ApiException('取消同步失败，请稍后重试');
      cloud.forget(remoteId);
      e.syncIds.remove(g);
      e.syncVersions.remove(g);
      e.conflictGroups.remove(g);
    }

    final addedGroups = <String>{};
    for (final g in targets) {
      if (e.syncIds.containsKey(g)) continue;
      e.syncIds[g] = _newRemoteId();
      e.syncVersions[g] = 0;
      e.conflictGroups.remove(g);
      e.localOnly = false;
      addedGroups.add(g);
    }
    if (e.syncIds.isEmpty) e.localOnly = true;

    if (e.uploaded) {
      final only = !e.dirty && e.conflictGroups.isEmpty ? addedGroups : null;
      if (only != null && only.isEmpty) {
        await store.commit();
        await cloud.commit();
      } else {
        e.dirty = true;
        await store.commit();
        try {
          await _pushEntry(e, onlyGroups: only);
        } finally {
          await store.commit();
          await cloud.commit();
        }
      }
    } else {
      e.dirty = false;
      e.conflictGroups.clear();
      await store.commit();
      await cloud.commit();
    }
    notifyListeners();
  }

  // 只删云端副本、本机保留：本机这条变成本地独有
  Future<void> deleteCloudOnly(String id) =>
      _locked(() => _deleteCloudOnly(id));

  Future<void> _deleteCloudOnly(String id) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return;
    try {
      await _deleteAllRemote(e, removeLocal: false);
    } finally {
      if (e.syncIds.isEmpty) {
        e.dirty = false;
        e.conflictGroups.clear();
      }
      await store.commit();
      await cloud.commit();
      notifyListeners();
    }
  }

  // 只删本机：云端副本保留
  Future<void> deleteLocalOnly(String id) =>
      _locked(() => _deleteLocalOnly(id));

  Future<void> _deleteLocalOnly(String id) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return;
    store.removeEntry(e.block.id);
    await store.commit();
    notifyListeners();
  }

  // 两端都删：删掉所有云端副本后连本机一起清掉
  Future<void> deleteBoth(String id) => _locked(() => _deleteBoth(id));

  Future<void> _deleteBoth(String id) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return;
    if (!e.uploaded) {
      store.removeEntry(e.block.id);
      await store.commit();
      notifyListeners();
      return;
    }
    try {
      await _deleteAllRemote(e, removeLocal: true);
    } finally {
      await store.commit();
      await cloud.commit();
      notifyListeners();
    }
  }

  // ---------- 云端 → 本机 ----------

  CloudItem? _findItem(String id) {
    for (final item in cloudItems) {
      if (item.id == id || item.entry.id == id) return item;
      if (item.entries.any((e) => e.id == id)) return item;
    }
    return null;
  }

  Future<void> _adoptItem(CloudItem item) async {
    final rows = item.entries
        .where((e) => !e.deleted && e.block != null)
        .toList(growable: false);
    if (rows.isEmpty) return;
    final primary = item.entry.block != null ? item.entry : rows.first;
    store.adoptRemote(_remoteOf(primary));
    final saved =
        store.entryForRemote(primary.id, primary.groupId) ??
        store.entryForAnnouncement(item.announcementId) ??
        store.entryOf(item.announcementId);
    if (saved == null) return;
    saved.dirty = false;
    saved.conflictGroups.clear();
    for (final row in rows) {
      if (row.groupId.isEmpty) continue;
      saved.syncIds[row.groupId] = row.id;
      saved.syncVersions[row.groupId] = row.version;
    }
    if (item.announcementId.isNotEmpty) {
      saved.announcementId = item.announcementId;
    }
    store.mergeDuplicateAnnouncements();
  }

  // 新：接收成只读副本；改：用云端内容覆盖本地副本
  Future<void> adopt(String id) => _locked(() => _adopt(id));

  Future<void> _adopt(String id) async {
    final item = _findItem(id);
    if (item == null) return;
    await _adoptItem(item);
    await store.commit();
    notifyListeners();
  }

  // 转存：把云端这条变成自己的公告，只同步到选中的私有群
  Future<void> adoptTransfer(CloudItem item, String targetGroupId) =>
      _locked(() => _adoptTransfer(item, targetGroupId));

  Future<void> _adoptTransfer(CloudItem item, String targetGroupId) async {
    final entry = item.entry;
    final block = entry.block;
    if (block == null) return;
    final local = store.addLocalCopy(
      block,
      authorId: accountStore.memberId,
      originId: item.id,
    );
    await store.commit();
    try {
      await _setSyncGroups(local.id, {targetGroupId});
    } finally {
      await hiddenStore.hide(item.id);
    }
    notifyListeners();
  }

  // 改：云端版本覆盖我的，我的旧内容另存为一条新的本地公告
  Future<void> adoptKeepMine(String id) => _locked(() => _adoptKeepMine(id));

  Future<void> _adoptKeepMine(String id) async {
    final item = _findItem(id);
    if (item == null) return;
    final local =
        store.entryForRemote(item.entry.id, item.entry.groupId) ??
        store.entryForAnnouncement(item.announcementId);
    final cloud = item.entry.block;
    if (local == null || cloud == null) return _adopt(id);
    final mine = local.block;
    if (mine.sameContent(cloud)) return _adopt(id);
    await _adoptItem(item);
    store.addLocalCopy(mine);
    await store.commit();
    notifyListeners();
  }

  // 冲突：用云端（本机改动留一份冲突副本）
  Future<void> useCloud(String id) => _locked(() => _useCloud(id));

  Future<void> _useCloud(String id) async {
    final item = _findItem(id);
    if (item == null) return;
    final cloud = item.entry.block;
    if (cloud == null) return;
    final local =
        store.entryForRemote(item.entry.id, item.entry.groupId) ??
        store.entryForAnnouncement(item.announcementId);
    if (local != null && !local.block.sameContent(cloud)) {
      await store.addConflictCopy(local.block, reason: '云端版本更新');
    }
    await _adoptItem(item);
    await store.commit();
    notifyListeners();
  }

  // 冲突 / 改：两边分开，本机这份另存为一条本地公告
  Future<void> splitApart(String id) => _locked(() => _splitApart(id));

  Future<void> _splitApart(String id) async {
    final item = _findItem(id);
    if (item == null) return;
    final local =
        store.entryForRemote(item.entry.id, item.entry.groupId) ??
        store.entryForAnnouncement(item.announcementId);
    if (local == null) return;
    final mine = local.block;
    store.removeEntry(local.block.id);
    store.addLocalCopy(mine);
    await store.commit();
    notifyListeners();
  }

  // 云端已删除：删掉本地那份
  Future<void> removeLocal(String id) => _locked(() => _removeLocal(id));

  Future<void> _removeLocal(String id) async {
    final item = _findItem(id);
    final local = item == null
        ? (store.entryOf(id) ?? store.entryForAnnouncement(id))
        : (store.entryForRemote(item.entry.id, item.entry.groupId) ??
              store.entryForAnnouncement(item.announcementId));
    if (local != null) store.removeEntry(local.block.id);
    if (item != null) {
      for (final row in item.entries) {
        if (row.deleted) cloud.forget(row.id);
      }
    } else {
      cloud.forget(id);
    }
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 云端已删除：本机留着，并变成本地独有
  Future<void> keepLocal(String id) => _locked(() => _keepLocal(id));

  Future<void> _keepLocal(String id) async {
    final item = _findItem(id);
    if (item != null) {
      final local = store.entryForAnnouncement(item.announcementId);
      if (local != null) {
        for (final row in item.entries) {
          if (!row.deleted) continue;
          if (local.syncIds[row.groupId] != row.id) continue;
          local.syncIds.remove(row.groupId);
          local.syncVersions.remove(row.groupId);
          local.conflictGroups.remove(row.groupId);
          cloud.forget(row.id);
        }
        if (local.syncIds.isEmpty) {
          local.dirty = false;
          local.conflictGroups.clear();
        }
      }
    } else {
      cloud.forget(id);
    }
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // ---------- 编辑后 ----------

  // 同步修改：本机已更新，把内容推到所有可见的已同步群
  Future<bool> pushEdit(String id) => _locked(() => _pushEdit(id));

  Future<bool> _pushEdit(String id) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return false;
    try {
      await _pushEntry(e);
      await store.commit();
      await cloud.commit();
      notifyListeners();
      return true;
    } on ApiException {
      await store.commit();
      rethrow;
    }
  }

  // 仅云端：本机内容另存为本地公告，云端用新内容
  Future<void> editCloudOnly(String id, Block localBefore) =>
      _locked(() => _editCloudOnly(id, localBefore));

  Future<void> _editCloudOnly(String id, Block localBefore) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return;
    try {
      if (!await _pushEntry(e)) throw ApiException('未全部同步，新稿已保留在本机');
      store.removeEntry(e.block.id);
      store.addLocalCopy(localBefore);
    } finally {
      await store.commit();
      await cloud.commit();
      notifyListeners();
    }
  }

  // 仅本地：本机这份变成本地独有公告，云端保留旧内容
  Future<void> editLocalOnly(String id) => _locked(() => _editLocalOnly(id));

  Future<void> _editLocalOnly(String id) async {
    final e = store.entryOf(id) ?? store.entryForAnnouncement(id);
    if (e == null) return;
    e.syncIds.clear();
    e.syncVersions.clear();
    e.conflictGroups.clear();
    e.dirty = false;
    e.localOnly = true;
    e.announcementId = _newRemoteId();
    await store.commit();
    notifyListeners();
  }

  // ---------- 云端公告直接编辑 ----------

  Future<void> editCloudBlock(
    Block block, {
    required String remoteId,
    required String groupId,
    required int baseVersion,
  }) => _locked(
    () => _editCloudBlock(
      block,
      remoteId: remoteId,
      groupId: groupId,
      baseVersion: baseVersion,
    ),
  );

  Future<void> _editCloudBlock(
    Block block, {
    required String remoteId,
    required String groupId,
    required int baseVersion,
  }) async {
    final invalid = validateBlock(block);
    if (invalid != null) throw ApiException(invalid);
    try {
      await attachmentStore.uploadAll(block.attachments, api: api);
      await _ensureImages(block);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('图片上传失败');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    var base = baseVersion;
    for (var attempt = 0; attempt < 4; attempt++) {
      final out = await api.putBlock(
        block,
        remoteId: remoteId,
        groupId: groupId,
        baseVersion: base,
        updatedAt: now,
        updatedBy: store.deviceId,
      );
      final item = out.item;
      if (!out.conflict) {
        if (item != null) await _adoptCloudEdit(item);
        await store.commit();
        await cloud.commit();
        notifyListeners();
        return;
      }
      if (item == null) throw ApiException('保存失败');
      cloud.putRemote(item);
      if (item.deleted) throw ApiException('这条公告已被删除');
      if (item.block != null && item.block!.sameContent(block)) {
        await _adoptCloudEdit(item);
        await store.commit();
        await cloud.commit();
        notifyListeners();
        return;
      }
      base = item.version;
    }
    throw ApiException('保存失败，请稍后重试');
  }

  Future<void> deleteCloudBlock({
    required String remoteId,
    required String groupId,
    required int baseVersion,
  }) => _locked(
    () => _deleteCloudBlock(
      remoteId: remoteId,
      groupId: groupId,
      baseVersion: baseVersion,
    ),
  );

  // 删除云端公告：一次删掉这条公告在所有可见群的副本
  Future<void> deleteCloudItem(
    String id, {
    String groupId = '',
    int baseVersion = 0,
  }) => _locked(
    () => _deleteCloudItem(id, groupId: groupId, baseVersion: baseVersion),
  );

  Future<void> _deleteCloudItem(
    String id, {
    String groupId = '',
    int baseVersion = 0,
  }) async {
    final item = _findItem(id);
    if (item != null) {
      final alive = item.entries
          .where((e) => !e.deleted && e.block != null)
          .toList(growable: false);
      final dead = item.entries.where((e) => e.deleted).toList(growable: false);
      if (alive.isNotEmpty || dead.isNotEmpty) {
        for (final row in alive) {
          if (row.groupId.isEmpty) continue;
          await _deleteCloudBlock(
            remoteId: row.id,
            groupId: row.groupId,
            baseVersion: row.version,
          );
        }
        for (final row in dead) {
          cloud.forget(row.id);
          final local = row.groupId.isEmpty
              ? null
              : store.entryForRemote(row.id, row.groupId);
          if (local == null) continue;
          local.syncIds.remove(row.groupId);
          local.syncVersions.remove(row.groupId);
          local.conflictGroups.remove(row.groupId);
          if (local.syncIds.isEmpty) {
            local.dirty = false;
            local.originId = '';
          }
        }
        if (dead.isNotEmpty) {
          await store.commit();
          await cloud.commit();
          notifyListeners();
        }
        return;
      }
    }
    CloudEntry? fallback;
    if (groupId.isEmpty) {
      fallback = cloud.entryOf(id);
      if (fallback == null) {
        for (final e in cloud.entries) {
          if (e.announcementId == id) {
            fallback = e;
            break;
          }
        }
      }
    }
    final remoteId = fallback?.id ?? id;
    final targetGroup = groupId.isNotEmpty
        ? groupId
        : (fallback?.groupId ?? '');
    if (targetGroup.isEmpty) throw ApiException('公告不存在');
    final base = fallback != null && fallback.version > baseVersion
        ? fallback.version
        : baseVersion;
    await _deleteCloudBlock(
      remoteId: remoteId,
      groupId: targetGroup,
      baseVersion: base,
    );
  }

  Future<void> _deleteCloudBlock({
    required String remoteId,
    required String groupId,
    required int baseVersion,
  }) async {
    var base = baseVersion;
    for (var attempt = 0; attempt < 4; attempt++) {
      final out = await api.deleteBlock(
        remoteId,
        groupId: groupId,
        baseVersion: base,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        updatedBy: store.deviceId,
      );
      if (!out.conflict) break;
      final item = out.item;
      if (item == null || item.deleted) {
        if (item != null) cloud.putRemote(item);
        break;
      }
      base = item.version;
      if (attempt == 3) throw ApiException('删除失败，请稍后重试');
    }
    cloud.forget(remoteId);
    final local = store.entryForRemote(remoteId, groupId);
    if (local != null) {
      local.syncIds.remove(groupId);
      local.syncVersions.remove(groupId);
      local.conflictGroups.remove(groupId);
      if (local.syncIds.isEmpty) {
        local.dirty = false;
        local.originId = '';
      }
    }
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  Future<void> _adoptCloudEdit(RemoteBlock item) async {
    cloud.putRemote(item);
    final local =
        store.entryForRemote(item.id, item.groupId) ??
        store.entryForAnnouncement(item.announcementId);
    if (local != null && item.block != null) {
      store.adoptRemoteContent(local.block.id, item.groupId, item);
    }
  }

  // ---------- 小工具 ----------

  String _newRemoteId() {
    final rand = Random.secure();
    final bytes = List<int>.generate(8, (_) => rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  RemoteBlock _remoteOf(CloudEntry entry) => RemoteBlock(
    id: entry.id,
    announcementId: entry.announcementId.isNotEmpty
        ? entry.announcementId
        : entry.id,
    block: entry.block,
    version: entry.version,
    updatedAt: entry.updatedAt,
    updatedBy: entry.updatedBy,
    deleted: false,
    groupId: entry.groupId,
    authorId: entry.authorId,
    author: entry.author,
    allowOthers: entry.allowOthers,
    originId: entry.originId,
    updatedByName: entry.updatedByName,
    createdAt: entry.createdAt,
  );

  // 先把本地图片按内容哈希传上去；已存在时服务端幂等跳过
  Future<void> _ensureImages(Block block, {bool requireLocal = false}) async {
    final uploads = <Future<void>>[];
    for (final name in block.images) {
      if (await ImageStore.instance.isUploaded(api, name)) continue;
      final bytes = await ImageStore.instance.readLocal(name);
      if (bytes == null) {
        if (requireLocal) {
          throw ApiException('本地图片丢失，无法上传');
        }
        continue;
      }
      uploads.add(
        api
            .putImage(name, bytes)
            .then((_) => ImageStore.instance.markUploaded(api, name)),
      );
    }
    await Future.wait(uploads);
  }
}

final syncEngine = SyncEngine(
  store: boardStore,
  api: appApi,
  cloud: cloudStore,
);
