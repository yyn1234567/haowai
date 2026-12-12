import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'board_store.dart';
import 'cloud_store.dart';
import 'image_store.dart';
import 'limits.dart';
import 'model.dart';
import 'server_config.dart';

// 云端页里一条公告要显示成什么。
enum CloudTag { conflict, modified, added, removed }

extension CloudTagView on CloudTag {
  String get label => switch (this) {
    CloudTag.conflict => '冲突',
    CloudTag.modified => '改',
    CloudTag.added => '新',
    CloudTag.removed => '已删除',
  };
}

// 云端页的一条：云端行 + 本机同 id 的内容（有的话）。
class CloudItem {
  const CloudItem({required this.tag, required this.entry, this.local});

  final CloudTag tag;
  final CloudEntry entry;

  // 本机同 id 的公告内容；removed / added 时可能为空。
  final Block? local;

  String get id => entry.id;
  Block? get block => entry.block;
}

// 用户点“上传/同步修改”的结果：成功、服务器已有不同版本、失败。
enum UploadStatus { uploaded, serverNewer, failed }

class UploadResult {
  const UploadResult._(this.status, {this.message = '', this.server});

  const UploadResult.uploaded() : this._(UploadStatus.uploaded);

  const UploadResult.serverNewer(RemoteBlock server)
    : this._(UploadStatus.serverNewer, server: server);

  const UploadResult.failed(String message)
    : this._(UploadStatus.failed, message: message);

  final UploadStatus status;
  final String message;
  final RemoteBlock? server;

  bool get uploaded => status == UploadStatus.uploaded;
}

// 切换服务器后的一次对账结果。
class SwitchResult {
  const SwitchResult({this.pulled = 0, this.pushed = 0, this.failed = 0});

  final int pulled;
  final int pushed;
  final int failed;
}

// 同步引擎：拉服务端变更进云端镜像、推本机明确要同步的改动。
// 云端内容只有用户点了“加入/覆盖/用我的”才会写进本机。
class SyncEngine extends ChangeNotifier {
  SyncEngine({required this.store, required this.api, required this.cloud});

  final BoardStore store;
  final Api api;
  final CloudStore cloud;

  bool _syncing = false;
  String? _error;
  int _serverNow = 0;

  bool get syncing => _syncing;
  String? get error => _error;
  int get serverNow => _serverNow;

  // ---------- 云端页 ----------

  List<CloudItem> get cloudItems {
    final items = <CloudItem>[];
    for (final entry in cloud.entries) {
      final local = store.entryOf(entry.id);
      if (entry.deleted) {
        if (local == null || local.deleted) continue;
        items.add(
          CloudItem(tag: CloudTag.removed, entry: entry, local: local.block),
        );
        continue;
      }
      final block = entry.block;
      if (block == null) continue;
      // 本机已经删了但墓碑还没推上去：等在跑的同步处理，别当成云端新增。
      if (local != null && local.deleted) continue;
      if (local == null || local.detached) {
        items.add(CloudItem(tag: CloudTag.added, entry: entry));
        continue;
      }
      if (local.version >= entry.version) continue;
      items.add(
        CloudItem(
          tag: local.dirty ? CloudTag.conflict : CloudTag.modified,
          entry: entry,
          local: local.block,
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

  int get pendingCount => cloudItems.length;
  bool get hasPending => pendingCount > 0;

  // 云端是否有这条公告的活行（决定编辑时要不要问同步到哪里）。
  bool isOnCloud(String id) {
    final entry = cloud.entryOf(id);
    return entry != null && !entry.deleted && entry.block != null;
  }

  // ---------- 同步 ----------

  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    _error = null;
    notifyListeners();

    String? failure;
    try {
      final data = await api.pull(since: store.cursor, epoch: store.epoch);
      _serverNow = data.now;
      // 全量（回档/换 epoch）时先清镜像，否则云端已删的条目会以“新增”复活。
      if (data.full) cloud.clear();
      cloud.applyPull(data);
      cloud.pruneTombstones(store.ids);
      // 先落镜像再落游标：中途被杀也不会出现“游标已过、镜像没跟上”。
      await cloud.commit();
      await store.commit(cursor: data.rev, epoch: data.epoch);
      failure = await _pushDirty();
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = '$e';
    }
    _error = failure;
    _syncing = false;
    notifyListeners();
  }

  // ---------- 切换服务器 ----------

  Future<SwitchResult> switchServer(String url) async {
    if (_syncing) throw ApiException('正在同步，请稍后再试');
    _syncing = true;
    _error = null;
    notifyListeners();

    final oldUrl = api.baseUrl;
    var switched = false;
    try {
      api.setBaseUrl(url);
      try {
        await api.health();
      } catch (_) {
        api.setBaseUrl(oldUrl);
        rethrow;
      }

      // 先在新服完整拉一次；拉不到就回滚，本地配置与状态都不动。
      final data = await api.pull(since: 0, epoch: '');
      await serverConfig.set(url);
      switched = true;
      await store.resetSyncState();
      cloud.clear();

      final dirtyIds = {for (final e in store.dirtyEntries) e.block.id};
      var pulled = 0;
      for (final rb in data.items) {
        final existed = store.entryOf(rb.id) != null;
        cloud.putRemote(rb);
        final local = store.entryOf(rb.id);
        if (local != null && !local.dirty && !local.detached && !rb.deleted) {
          // 新服的版本号是另一套坐标系，对齐后云端页才不会误判“无变化”。
          local.version = rb.version;
        }
        if (!existed && !rb.deleted && rb.block != null) pulled++;
      }
      await store.commit(cursor: data.rev, epoch: data.epoch);
      cloud.pruneTombstones(store.ids);
      await cloud.commit();
      _serverNow = data.now;

      final pushFailure = await _pushDirty();
      var pushed = dirtyIds
          .where((id) => store.entryOf(id)?.dirty == false)
          .length;

      // 本机已上传、新服却没有的公告补推上去（图片也要补）。
      final remoteIds = {for (final rb in data.items) rb.id};
      var failed = pushFailure == null ? 0 : 1;
      for (final id in store.ids.toList()) {
        final e = store.entryOf(id);
        if (e == null || !e.uploaded || e.deleted || e.detached) continue;
        if (dirtyIds.contains(id) || remoteIds.contains(id)) continue;
        try {
          await _ensureImages(e.block);
          final out = await api.putBlock(
            e.block,
            baseVersion: 0,
            updatedAt: e.updatedAt,
            updatedBy: e.updatedBy,
          );
          if (out.conflict) {
            failed++;
            continue;
          }
          store.markSynced(id, out.version);
          cloud.notePush(e.block, out.version, e.updatedAt, e.updatedBy);
          pushed++;
        } catch (_) {
          failed++;
        }
      }
      await store.commit();
      await cloud.commit();
      _error = pushFailure;
      return SwitchResult(pulled: pulled, pushed: pushed, failed: failed);
    } catch (e) {
      if (!switched) api.setBaseUrl(oldUrl);
      _error = e is ApiException ? e.message : '$e';
      rethrow;
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  // ---------- 推本机改动 ----------

  Future<String?> _pushDirty() async {
    String? failure;
    var changed = false;
    var conflicts = 0;
    for (final e in store.dirtyEntries) {
      try {
        final pending = e.deleted ? await _pushDelete(e) : await _pushUpdate(e);
        if (pending) conflicts++;
        changed = true;
      } catch (e) {
        failure ??= '$e';
      }
    }
    if (changed) {
      try {
        await store.commit();
        await cloud.commit();
      } catch (e) {
        failure ??= '$e';
      }
    }
    if (failure == null && conflicts > 0) {
      failure = '有 $conflicts 条公告与云端冲突，请到云端页处理';
    }
    return failure;
  }

  // 返回 true 表示这条是冲突、留在本机等用户处理，不能当成同步成功。
  Future<bool> _pushUpdate(StoredBlock e) async {
    final sent = e.block;
    final sentAt = e.updatedAt;
    await _ensureImages(sent);
    final out = await api.putBlock(
      sent,
      baseVersion: e.version,
      updatedAt: sentAt,
      updatedBy: e.updatedBy,
    );
    if (!out.conflict) {
      store.markSyncedIfUnchanged(sent.id, out.version, sent, sentAt);
      cloud.notePush(sent, out.version, sentAt, e.updatedBy);
      return false;
    }
    final item = out.item;
    if (item == null) throw ApiException('同步失败');
    if (item.block != null && item.block!.sameContent(sent)) {
      store.markSyncedIfUnchanged(sent.id, item.version, sent, sentAt);
      cloud.putRemote(item);
      return false;
    }
    // 云端也变了：镜像对齐，本机改动留着，交给云端页按冲突处理。
    cloud.putRemote(item);
    return true;
  }

  Future<bool> _pushDelete(StoredBlock e) async {
    var base = e.version;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        e.block.id,
        baseVersion: base,
        updatedAt: e.updatedAt,
        updatedBy: e.updatedBy,
      );
      if (!out.conflict) {
        store.removeEntry(e.block.id);
        cloud.forget(e.block.id);
        return false;
      }
      final item = out.item;
      if (item == null || item.deleted) {
        store.removeEntry(e.block.id);
        cloud.forget(e.block.id);
        return false;
      }
      base = item.version;
    }
    throw ApiException('删除同步冲突，请稍后重试');
  }

  // ---------- 云端 → 本机 ----------

  // 新：接收；改：覆盖
  Future<void> adopt(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    if (entry == null || block == null) return;
    store.adoptRemote(_remoteOf(entry));
    await store.commit();
    notifyListeners();
  }

  // 改：云端版本覆盖我的，我的旧内容另存为一条新的本地公告
  Future<void> adoptKeepMine(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    final local = store.entryOf(id);
    if (entry == null || block == null || local == null) return;
    if (local.detached) return adopt(id);
    final mine = local.block;
    if (mine.sameContent(block)) return adopt(id);
    store.adoptRemote(_remoteOf(entry));
    store.addLocalCopy(mine);
    await store.commit();
    notifyListeners();
  }

  // 冲突：用云端（本机改动留一份冲突副本）。
  Future<void> useCloud(String id) async {
    final entry = cloud.entryOf(id);
    final block = entry?.block;
    if (entry == null || block == null) return;
    final local = store.entryOf(id);
    if (local != null && !local.detached && !local.block.sameContent(block)) {
      await store.addConflictCopy(local.block, reason: '云端版本更新');
    }
    store.adoptRemote(_remoteOf(entry));
    await store.commit();
    notifyListeners();
  }

  // 冲突：用我的覆盖云端。
  // 冲突：用我的覆盖云端。冲突时必须以云端当前版本为 base，否则永远 409。
  Future<UploadResult> useMine(String id) async {
    final local = store.entryOf(id);
    if (local == null) return const UploadResult.failed('公告不存在');
    final entry = cloud.entryOf(id);
    if (entry == null || entry.block == null) {
      store.touchForUpload(id);
      final result = await upload(id);
      if (result.status == UploadStatus.uploaded) {
        await store.commit();
        notifyListeners();
      }
      return result;
    }
    store.touchForUpload(id);
    return keepLocalUpload(id, _remoteOf(entry));
  }

  // 冲突 / 改：两边分开，本机这份变成独立的本地公告，云端那条留在云端页。
  Future<void> splitApart(String id) async {
    final local = store.entryOf(id);
    if (local == null) return;
    store.removeEntry(id);
    store.addLocalCopy(local.block);
    await store.commit();
    notifyListeners();
  }

  // 云端已删除：删掉本地那份。
  Future<void> removeLocal(String id) async {
    store.removeEntry(id);
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 云端已删除：本机留着，并变成本地独有。
  Future<void> keepLocal(String id) async {
    store.markLocalOnly(id);
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // ---------- 删除 ----------

  // 双端删除：本机留墓碑，随后推上去。
  Future<void> deleteBoth(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    await store.delete(id);
    final failure = await _pushDirty();
    await store.commit();
    notifyListeners();
    if (store.entryOf(id)?.deleted ?? false) {
      throw ApiException(failure ?? '删除同步失败，请稍后重试');
    }
  }

  // 只删云端：服务端删掉，本机这条变成本地独有。
  Future<void> deleteCloudOnly(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    var base = cloud.entryOf(id)?.version ?? e.version;
    var done = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        id,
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
    }
    if (!done) throw ApiException('云端删除失败，请稍后重试');
    store.markLocalOnly(id);
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 云端独有的一条（本机没有副本）：直接从云端删掉。
  Future<void> deleteRemote(String id) async {
    var base = cloud.entryOf(id)?.version ?? 0;
    var done = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        id,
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
    }
    if (!done) throw ApiException('云端删除失败，请稍后重试');
    cloud.forget(id);
    await cloud.commit();
    notifyListeners();
  }

  // 只删本地：云端那条保留，出现在云端页。
  Future<void> deleteLocalOnly(String id) async {
    store.removeEntry(id);
    await store.commit();
    notifyListeners();
  }

  // 还没上传过的本地公告，直接删掉就行。
  Future<void> deleteLocalBlock(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    if (e.uploaded && !e.detached) {
      await deleteLocalOnly(id);
      return;
    }
    store.removeEntry(id);
    await store.commit();
    notifyListeners();
  }

  // ---------- 编辑后选择去向 ----------

  // 同步修改：本机已更新，直接把内容推到云端。
  Future<UploadResult> pushEdit(String id) async {
    final result = await upload(id);
    if (result.status == UploadStatus.uploaded) {
      await store.commit();
      notifyListeners();
    }
    return result;
  }

  // 仅云端：本机内容另存为新的本地公告，云端用新内容（同一个 id）。
  Future<UploadResult> editCloudOnly(String id, Block localBefore) async {
    final result = await upload(id);
    if (result.status != UploadStatus.uploaded) return result;
    store.removeEntry(id);
    store.addLocalCopy(localBefore);
    await store.commit();
    notifyListeners();
    return result;
  }

  // 仅本地：本机这份换成新的本地独有公告，云端保留旧内容。
  Future<void> editLocalOnly(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    final edited = e.block;
    store.removeEntry(id);
    store.addLocalCopy(edited);
    await store.commit();
    notifyListeners();
  }

  // ---------- 手动上传 ----------

  // 把一条本机公告（含图片）上传到服务器。新公告要用户点“上传”。
  Future<UploadResult> upload(String id) async {
    final e = store.entryOf(id);
    if (e == null) return const UploadResult.failed('公告不存在');
    if (e.uploaded && !e.dirty) return const UploadResult.uploaded();

    final sent = e.block;
    final sentAt = e.updatedAt;

    final invalid = validateBlock(sent);
    if (invalid != null) return UploadResult.failed(invalid);

    final requireLocal = !e.uploaded && e.version == 0;

    try {
      await _ensureImages(sent, requireLocal: requireLocal);
    } on ApiException catch (err) {
      return UploadResult.failed(err.message);
    } catch (_) {
      return const UploadResult.failed('图片上传失败');
    }

    var base = e.version;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.putBlock(
        sent,
        baseVersion: base,
        updatedAt: sentAt,
        updatedBy: e.updatedBy,
      );
      if (!out.conflict) {
        store.markUploadedIfUnchanged(id, out.version, sent, sentAt);
        cloud.notePush(sent, out.version, sentAt, e.updatedBy);
        await store.commit();
        await cloud.commit();
        return const UploadResult.uploaded();
      }
      final item = out.item;
      if (item == null) return const UploadResult.failed('上传失败');
      cloud.putRemote(item);
      if (item.deleted) {
        base = item.version;
        continue;
      }
      final remote = item.block;
      if (remote != null && remote.sameContent(sent)) {
        store.markUploadedIfUnchanged(id, item.version, sent, sentAt);
        await store.commit();
        await cloud.commit();
        return const UploadResult.uploaded();
      }
      await cloud.commit();
      return UploadResult.serverNewer(item);
    }
    return const UploadResult.failed('上传失败');
  }

  // 上传冲突时用户选择“使用服务器版本”。
  Future<void> useServerVersion(String id, RemoteBlock server) async {
    store.adoptRemote(server);
    cloud.putRemote(server);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 上传冲突时用户选择“保留本地并覆盖”。
  Future<UploadResult> keepLocalUpload(String id, RemoteBlock server) async {
    final before = store.entryOf(id);
    if (before == null) return const UploadResult.failed('公告不存在');
    store.touchForUpload(id);
    final e = store.entryOf(id) ?? before;
    final sent = e.block;
    final sentAt = e.updatedAt;
    var base = server.version;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.putBlock(
        sent,
        baseVersion: base,
        updatedAt: sentAt,
        updatedBy: e.updatedBy,
      );
      if (!out.conflict) {
        store.markUploadedIfUnchanged(id, out.version, sent, sentAt);
        cloud.notePush(sent, out.version, sentAt, e.updatedBy);
        await store.commit();
        await cloud.commit();
        return const UploadResult.uploaded();
      }
      final item = out.item;
      if (item == null) return const UploadResult.failed('上传失败');
      cloud.putRemote(item);
      if (item.deleted) {
        base = item.version;
        continue;
      }
      final remote = item.block;
      if (remote != null && remote.sameContent(sent)) {
        store.markUploadedIfUnchanged(id, item.version, sent, sentAt);
        await store.commit();
        await cloud.commit();
        return const UploadResult.uploaded();
      }
      await cloud.commit();
      return UploadResult.serverNewer(item);
    }
    return const UploadResult.failed('上传失败');
  }

  RemoteBlock _remoteOf(CloudEntry entry) => RemoteBlock(
    id: entry.id,
    block: entry.block,
    version: entry.version,
    updatedAt: entry.updatedAt,
    updatedBy: entry.updatedBy,
    deleted: false,
  );

  // 先把本地图片按内容哈希传上去；已存在时服务端幂等跳过。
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
