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

// 云端页里一条公告要显示成什么
enum CloudTag { added, modified, conflict, removed }

extension CloudTagView on CloudTag {
  String get label => switch (this) {
    CloudTag.added => '新',
    CloudTag.modified => '改',
    CloudTag.conflict => '冲突',
    CloudTag.removed => '删',
  };
}

// 云端页的一条：云端行 + 本机同一条内容（有的话）
class CloudItem {
  const CloudItem({required this.tag, required this.entry, this.local});

  final CloudTag tag;
  final CloudEntry entry;

  // 本机同一条的内容；removed 时是保留的本地副本
  final Block? local;

  String get id => entry.id;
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

// 同步引擎：按群拉服务端变更进云端镜像、推本机明确要同步的改动。
// 2020.1 起一条公告可以同时同步到多个群，每个群服务端各有一行。
class SyncEngine extends ChangeNotifier {
  SyncEngine({required this.store, required this.api, required this.cloud});

  final BoardStore store;
  final Api api;
  final CloudStore cloud;

  bool _syncing = false;
  String? _error;
  int _serverNow = 0;

  // 同步和改同步范围不能交叉执行：否则删掉的云端行会被旧绑定重新写回去，
  // 公告就“游离”在云端了。所有会改云端绑定的操作都排到这一条链上。
  Future<void> _chain = Future.value();

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _chain.then((_) => action());
    _chain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  bool get syncing => _syncing;
  String? get error => _error;
  int get serverNow => _serverNow;

  // ---------- 云端页 ----------

  List<CloudItem> get cloudItems {
    final visible = groupStore.visibleIds.toSet();
    // 转存出去的副本带着来源公告 id：同一个公告同时存在于公共群和寝室群时，
    // 只保留寝室群（副本）那一条，避免自己寝室的人看到两条一样的。
    final copies = <String>{
      for (final e in cloud.entries)
        if (!e.deleted && e.originId.isNotEmpty) e.originId,
    };
    final items = <CloudItem>[];
    for (final entry in cloud.entries) {
      if (entry.groupId.isNotEmpty && !visible.contains(entry.groupId)) {
        continue;
      }
      if (copies.contains(entry.id)) continue;
      final local = store.entryForRemote(entry.id, entry.groupId);
      // 自己同步出去的副本不参与“待接收”，它自己会保持同步
      if (local != null && isOwnBlock(local)) continue;
      if (entry.deleted) {
        if (local == null) continue;
        items.add(
          CloudItem(tag: CloudTag.removed, entry: entry, local: local.block),
        );
        continue;
      }
      final block = entry.block;
      if (block == null) continue;
      if (local == null) {
        items.add(CloudItem(tag: CloudTag.added, entry: entry));
        continue;
      }
      if (local.versionFor(entry.groupId) >= entry.version) continue;
      items.add(
        CloudItem(tag: CloudTag.modified, entry: entry, local: local.block),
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
  bool get hasPending => pendingCount > 0;

  // 本机这条现在同步在哪些群里
  Set<String> syncGroupsOf(String id) =>
      store.entryOf(id)?.groups ?? const <String>{};

  // ---------- 同步 ----------

  Future<void> sync() async {
    if (_syncing) return;
    if (!accountStore.online) {
      _error = null;
      notifyListeners();
      return;
    }
    await _locked(_syncNow);
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    _syncing = true;
    _error = null;
    notifyListeners();

    String? failure;
    try {
      if (!groupStore.loaded || groupStore.groups.isEmpty) {
        await groupStore.load(force: true);
      }
      if (groupStore.error != null) failure ??= groupStore.error;
      // 群组没加载成功时绝不能拿空集合去 prune，否则会把全部同步绑定清掉
      if (groupStore.loaded &&
          groupStore.error == null &&
          groupStore.groups.isNotEmpty) {
        // 退出/解散后本机还留着的绑定要清掉
        await store.pruneBindings({for (final g in groupStore.groups) g.id});
      }
      final epochAtStart = store.epoch;
      for (final g in groupStore.visibleGroups) {
        try {
          final data = await api.pull(
            group: g.id,
            since: store.cursorFor(g.id),
            // 用本轮开始时的 epoch：一个群换代后，后面的群也要全量，不能拿新 epoch + 旧游标
            epoch: epochAtStart,
          );
          _serverNow = data.now;
          // 某个群回档/换代只清这个群的镜像，别把其它群一起清掉
          if (data.full) cloud.removeGroup(g.id);
          cloud.applyPull(data);
          await _applyPulled(g.id, data.items);
          if (data.full) {
            await store.pruneGroupBindings(g.id, {
              for (final item in data.items) item.id,
            });
          }
          await store.commit(cursors: {g.id: data.rev}, epoch: data.epoch);
        } on ApiException catch (e) {
          failure ??= e.message;
        }
      }
      // 2.0.1 里改同步范围可能把本地绑定弄丢，公告就“游离”在云端：
      // 内容、作者都对得上时把绑定补回来，别让它一直挂在云端待接收。
      await _relinkOwnCloud();
      cloud.pruneTombstones(store.ids);
      await cloud.commit();
      failure ??= await _pushDirty();
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = '$e';
    }
    _error = failure;
    _syncing = false;
    notifyListeners();
  }

  // 拉回来的每条：更新自己副本的版本；别人的副本保持本地旧版本，留在云端页提示“改”
  Future<void> _applyPulled(String groupId, List<RemoteBlock> items) async {
    for (final item in items) {
      final local = store.entryForRemote(item.id, groupId);
      if (local == null) continue;
      if (item.deleted) {
        if (!isOwnBlock(local)) continue; // 别人的副本被删了，留在云端页处理
        await store.removeBinding(local.block.id, groupId);
        if (local.syncIds.isEmpty) {
          if (local.deleted) {
            store.removeEntry(local.block.id);
          } else {
            local.dirty = false;
          }
        }
        continue;
      }
      if (!isOwnBlock(local)) continue;
      final known = local.versionFor(groupId);
      if (item.version == known) continue;
      if (!local.dirty) {
        store.adoptRemoteContent(local.block.id, groupId, item);
      } else {
        await store.setBindingVersion(local.block.id, groupId, item.version);
      }
    }
  }

  // 云端有自己发的行、本地却没有绑定：按内容找回本地公告补上绑定
  Future<void> _relinkOwnCloud() async {
    final me = accountStore.memberId;
    if (me.isEmpty) return;
    final visible = groupStore.visibleIds.toSet();
    var changed = false;
    for (final entry in cloud.entries) {
      final block = entry.block;
      if (entry.deleted || block == null) continue;
      if (entry.groupId.isNotEmpty && !visible.contains(entry.groupId)) {
        continue;
      }
      if (entry.authorId != me) continue;
      if (store.entryForRemote(entry.id, entry.groupId) != null) continue;
      StoredBlock? match;
      for (final local in store.allEntries) {
        if (local.deleted || !isOwnBlock(local)) continue;
        if (local.syncIds.containsKey(entry.groupId)) continue;
        if (!local.block.sameContent(block)) continue;
        match = local;
        break;
      }
      if (match == null) continue;
      match.syncIds[entry.groupId] = entry.id;
      match.syncVersions[entry.groupId] = entry.version;
      match.dirty = false;
      changed = true;
    }
    if (changed) await store.commit();
  }

  // ---------- 切换服务器 ----------

  Future<SwitchResult> switchServer(String url) async {
    if (_syncing) throw ApiException('正在同步，请稍后再试');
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
      return const SwitchResult();
    } catch (e) {
      api.setBaseUrl(oldUrl);
      throw e is ApiException ? e : ApiException('$e');
    }
  }

  // ---------- 推本机改动 ----------

  Future<String?> _pushDirty() async {
    String? failure;
    for (final e in store.dirtyEntries) {
      if (!isOwnBlock(e)) {
        // 旧版本里别人公告被改过的数据：现在只有作者能改，清掉未推送标记
        e.dirty = false;
        continue;
      }
      try {
        await _pushEntry(e);
      } on ApiException catch (err) {
        failure ??= err.message;
      } catch (e) {
        failure ??= '$e';
      }
    }
    for (final e in store.deletingEntries) {
      if (!isOwnBlock(e)) {
        store.removeEntry(e.block.id);
        continue;
      }
      try {
        await _deleteAllRemote(e, removeLocal: true);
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

  // 把一条本机公告的内容推到它同步的每个群；每个群独立比对版本
  Future<void> _pushEntry(StoredBlock entry) async {
    final sent = entry.block;
    final sentAt = entry.updatedAt;
    final invalid = validateBlock(sent);
    if (invalid != null) throw ApiException(invalid);
    final bindings = entry.bindings;
    if (bindings.isEmpty) return;
    final requireLocal = bindings.every((b) => b.version == 0);
    try {
      await _ensureImages(sent, requireLocal: requireLocal);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('图片上传失败');
    }

    for (final b in bindings) {
      // 等图片上传期间这条群绑定可能被“修改同步范围”删掉了，别把它写回去
      if (entry.syncIds[b.groupId] != b.remoteId) continue;
      var base = b.version;
      var done = false;
      for (var attempt = 0; attempt < 4 && !done; attempt++) {
        if (entry.syncIds[b.groupId] != b.remoteId) break;
        final out = await api.putBlock(
          sent,
          remoteId: b.remoteId,
          groupId: b.groupId,
          baseVersion: base,
          updatedAt: sentAt,
          updatedBy: entry.updatedBy,
          originId: entry.originId,
        );
        if (entry.syncIds[b.groupId] != b.remoteId) break;
        if (!out.conflict) {
          await store.markPushed(
            entry.block.id,
            b.groupId,
            out.version,
            sent,
            sentAt,
            clearDirty: false,
          );
          cloud.putRemote(
            RemoteBlock(
              id: b.remoteId,
              block: sent,
              version: out.version,
              updatedAt: sentAt,
              updatedBy: entry.updatedBy,
              deleted: false,
              groupId: b.groupId,
              authorId: accountStore.memberId,
              author: accountStore.username,
              originId: entry.originId,
            ),
          );
          done = true;
          break;
        }
        final item = out.item;
        if (item == null) throw ApiException('同步失败');
        cloud.putRemote(item);
        if (item.deleted) {
          // 云端已经被删掉：保留本地内容，解除这个群的绑定，绝不把墓碑重新写活
          await store.removeBinding(entry.block.id, b.groupId);
          done = true;
          break;
        }
        if (item.block != null && item.block!.sameContent(sent)) {
          await store.markPushed(
            entry.block.id,
            b.groupId,
            item.version,
            sent,
            sentAt,
            clearDirty: false,
          );
          done = true;
          break;
        }
        // 自己发布的公告：云端被别人（比如管理端）改过也以本机为准
        base = item.version;
      }
      if (!done) throw ApiException('同步失败，请稍后重试');
    }
    // 所有群都推成功、且内容没在推送期间再变，才清 dirty；中途失败留给下一轮重试
    if (entry.updatedAt == sentAt && entry.block.sameContent(sent)) {
      entry.dirty = false;
    }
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
      // 没删成功就不能假装删掉了：保留绑定，下一轮还能重试
      if (!done) throw ApiException('删除失败，请稍后重试');
      cloud.forget(b.remoteId);
      await store.removeBinding(entry.block.id, b.groupId);
    }
    if (removeLocal) store.removeEntry(entry.block.id);
  }

  // ---------- 上云 / 同步范围 ----------

  // 把一条本地公告同步到这些群（已勾选但未绑定过的补建云端行，取消的删掉）
  Future<void> setSyncGroups(String id, Set<String> groupIds) =>
      _locked(() => _setSyncGroups(id, groupIds));

  Future<void> _setSyncGroups(String id, Set<String> groupIds) async {
    final e = store.entryOf(id);
    if (e == null) throw ApiException('公告不存在');
    if (groupIds.isEmpty) throw ApiException('至少选择一个群组');
    final valid = {for (final g in groupStore.groups) g.id};
    final targets = groupIds.where(valid.contains).toSet();
    if (targets.isEmpty) throw ApiException('请选择群组');

    // 取消勾选：删掉对应群里的副本
    for (final g in e.groups.where((g) => !targets.contains(g)).toList()) {
      final remoteId = e.syncIds[g];
      if (remoteId == null || remoteId.isEmpty) {
        await store.removeBinding(id, g);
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
      await store.removeBinding(id, g);
    }

    // 新勾选：先分配服务端 id，内容由后面的推送上传
    for (final g in targets) {
      if (e.syncIds.containsKey(g)) continue;
      await store.setBinding(id, g, _newRemoteId(), 0);
    }

    await store.markDirty(id);
    final entry = store.entryOf(id);
    if (entry != null) {
      await _pushEntry(entry);
      await store.commit();
      await cloud.commit();
    }
    notifyListeners();
  }

  // 只删云端副本、本机保留：本机这条变成本地独有
  Future<void> deleteCloudOnly(String id) =>
      _locked(() => _deleteCloudOnly(id));

  Future<void> _deleteCloudOnly(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    await _deleteAllRemote(e, removeLocal: false);
    if (e.syncIds.isEmpty) {
      e.dirty = false;
      e.deleted = false;
    }
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 只删本机：云端副本保留，重新出现在云端页
  Future<void> deleteLocalOnly(String id) async {
    store.removeEntry(id);
    await store.commit();
    notifyListeners();
  }

  // 本机公告直接删掉；已经同步过的会连云端一起删
  Future<void> deleteBlock(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    if (!e.uploaded) {
      await deleteLocalOnly(id);
      return;
    }
    await deleteBoth(id);
  }

  // 两端都删：本机先留墓碑，推完再清掉；失败的墓碑下次同步继续删
  Future<void> deleteBoth(String id) => _locked(() => _deleteBoth(id));

  Future<void> _deleteBoth(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    if (!e.uploaded) {
      store.removeEntry(id);
      await store.commit();
      notifyListeners();
      return;
    }
    await store.delete(id);
    final failure = await _pushDirty();
    await store.commit();
    await cloud.commit();
    notifyListeners();
    if (store.entryOf(id) != null) {
      throw ApiException(failure ?? '删除同步失败，请稍后重试');
    }
  }

  // ---------- 云端 → 本机 ----------

  // 新：接收成只读副本；改：用云端内容覆盖本地副本
  Future<void> adopt(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    if (entry == null || block == null) return;
    store.adoptRemote(_remoteOf(entry));
    await store.commit();
    notifyListeners();
  }

  // 转存：把云端这条变成自己的公告，只同步到选中的私有群
  Future<void> adoptTransfer(CloudItem item, String targetGroupId) async {
    final entry = item.entry;
    final block = entry.block;
    if (block == null) return;
    final local = store.addLocalCopy(
      block,
      authorId: accountStore.memberId,
      originId: entry.id,
    );
    await store.commit();
    try {
      await setSyncGroups(local.id, {targetGroupId});
    } finally {
      await hiddenStore.hide(entry.id);
    }
    notifyListeners();
  }

  // 改：云端版本覆盖我的，我的旧内容另存为一条新的本地公告
  Future<void> adoptKeepMine(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    final local = entry == null
        ? null
        : store.entryForRemote(entry.id, entry.groupId);
    if (entry == null || block == null || local == null) return adopt(id);
    final mine = local.block;
    if (mine.sameContent(block)) return adopt(id);
    store.adoptRemote(_remoteOf(entry));
    store.addLocalCopy(mine);
    await store.commit();
    notifyListeners();
  }

  // 冲突：用云端（本机改动留一份冲突副本）
  Future<void> useCloud(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    if (entry == null || block == null) return;
    final local = store.entryForRemote(entry.id, entry.groupId);
    if (local != null && !local.block.sameContent(block)) {
      await store.addConflictCopy(local.block, reason: '云端版本更新');
    }
    store.adoptRemote(_remoteOf(entry));
    await store.commit();
    notifyListeners();
  }

  // 冲突 / 改：两边分开，本机这份另存为一条本地公告
  Future<void> splitApart(String id) async {
    final entry = cloud.entryOf(id);
    final local = entry == null
        ? null
        : store.entryForRemote(entry.id, entry.groupId);
    if (entry == null || local == null) return;
    store.removeEntry(local.block.id);
    store.addLocalCopy(local.block);
    await store.commit();
    notifyListeners();
  }

  // 云端已删除：删掉本地那份
  Future<void> removeLocal(String id) async {
    final entry = cloud.entryOf(id);
    if (entry != null) {
      final local = store.entryForRemote(entry.id, entry.groupId);
      if (local != null) store.removeEntry(local.block.id);
    } else {
      store.removeEntry(id);
    }
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 云端已删除：本机留着，并变成本地独有
  Future<void> keepLocal(String id) async {
    final entry = cloud.entryOf(id);
    if (entry != null) {
      final local = store.entryForRemote(entry.id, entry.groupId);
      if (local != null)
        await store.removeBinding(local.block.id, entry.groupId);
    }
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // ---------- 编辑后 ----------

  // 同步修改：本机已更新，把内容推到所有已同步的群
  Future<bool> pushEdit(String id) => _locked(() => _pushEdit(id));

  Future<bool> _pushEdit(String id) async {
    final e = store.entryOf(id);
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
    final e = store.entryOf(id);
    if (e == null) return;
    await _pushEntry(e);
    store.removeEntry(id);
    store.addLocalCopy(localBefore);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 仅本地：本机这份变成本地独有公告，云端保留旧内容
  Future<void> editLocalOnly(String id) => _locked(() => _editLocalOnly(id));

  Future<void> _editLocalOnly(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    e.syncIds.clear();
    e.syncVersions.clear();
    e.dirty = false;
    e.deleted = false;
    await store.commit();
    notifyListeners();
  }

  // ---------- 云端公告直接编辑（所有人都可以改/删别人上传的公告） ----------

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
    // 在线编辑新增的图片也要先传上去；已有的远端图片本地没有时自动跳过
    try {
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
      await store.removeBinding(local.block.id, groupId);
      if (local.syncIds.isEmpty) {
        local.dirty = false;
        local.deleted = false;
        local.originId = '';
      }
    }
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  Future<void> _adoptCloudEdit(RemoteBlock item) async {
    cloud.putRemote(item);
    final local = store.entryForRemote(item.id, item.groupId);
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
  );

  // 先把本地图片按内容哈希传上去；已存在时服务端幂等跳过
  Future<void> _ensureImages(Block block, {bool requireLocal = false}) async {
    for (final name in block.images) {
      final bytes = await ImageStore.instance.readLocal(name);
      if (bytes == null) {
        if (requireLocal) {
          throw ApiException('本地图片丢失，无法上传');
        }
        continue;
      }
      await api.putImage(name, bytes);
    }
  }
}

final syncEngine = SyncEngine(
  store: boardStore,
  api: appApi,
  cloud: cloudStore,
);
