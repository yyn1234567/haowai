import 'dart:async';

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
enum CloudTag { conflict, modified, added, removed }

extension CloudTagView on CloudTag {
  String get label => switch (this) {
    CloudTag.conflict => '冲突',
    CloudTag.modified => '有更新',
    CloudTag.added => '待接收',
    CloudTag.removed => '已删除',
  };
}

// 云端页的一条：云端行 + 本机同 id 的内容（有的话）
class CloudItem {
  const CloudItem({required this.tag, required this.entry, this.local});

  final CloudTag tag;
  final CloudEntry entry;

  // 本机同 id 的公告内容；removed / added 时可能为空
  final Block? local;

  String get id => entry.id;
  Block? get block => entry.block;
  String get groupId => entry.groupId;
  String get groupName => entry.groupName;
}

// 用户点“上传/同步修改”的结果：成功、服务器已有不同版本、失败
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

// 切换服务器后的一次对账结果
class SwitchResult {
  const SwitchResult({this.pulled = 0, this.pushed = 0, this.failed = 0});

  final int pulled;
  final int pushed;
  final int failed;
}

// 同步引擎：按群拉服务端变更进云端镜像、推本机明确要同步的改动
// 云端内容只有用户点了“加入/覆盖/用我的”才会写进本机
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
    final visible = groupStore.visibleIds.toSet();
    final me = accountStore.memberId;
    final items = <CloudItem>[];
    for (final entry in cloud.entries) {
      // 关掉可见性的群整组不显示；自己刚提交到别群的副本也不当成“新公告”
      if (entry.groupId.isNotEmpty && !visible.contains(entry.groupId))
        continue;
      if (entry.originId.isNotEmpty && entry.authorId == me) continue;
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
      // 本机已经删了但墓碑还没推上去：等在跑的同步处理，不当成云端新增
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

  int get pendingCount =>
      cloudItems.where((e) => !hiddenStore.contains(e.id)).length;
  bool get hasPending => pendingCount > 0;

  // 云端是否有这条公告的活行（决定编辑时要不要问同步到哪里）
  bool isOnCloud(String id) {
    final entry = cloud.entryOf(id);
    return entry != null && !entry.deleted && entry.block != null;
  }

  // ---------- 同步 ----------

  Future<void> sync() async {
    if (_syncing) return;
    if (!accountStore.online) {
      _error = null;
      notifyListeners();
      return;
    }
    _syncing = true;
    _error = null;
    notifyListeners();

    String? failure;
    try {
      if (!groupStore.loaded || groupStore.groups.isEmpty) {
        await groupStore.load(force: true);
      }
      if (groupStore.error != null) failure ??= groupStore.error;
      final groups = groupStore.visibleGroups;
      for (final g in groups) {
        try {
          final data = await api.pull(
            group: g.id,
            since: store.cursorFor(g.id),
            epoch: store.epoch,
          );
          _serverNow = data.now;
          // 某个群回档/换代只清这个群的镜像，别把其它群一起清掉
          if (data.full) cloud.removeGroup(g.id);
          cloud.applyPull(data);
          await store.commit(cursors: {g.id: data.rev}, epoch: data.epoch);
        } on ApiException catch (e) {
          failure ??= e.message;
        }
      }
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

  // ---------- 切换服务器 ----------
  //
  // 2.0 的成员令牌绑定服务器，切服后必须重新登录；这里只重置同步状态。
  Future<SwitchResult> switchServer(String url) async {
    if (_syncing) throw ApiException('正在同步，请稍后再试');
    final oldUrl = api.baseUrl;
    try {
      api.setBaseUrl(url);
      await api.health();
      await serverConfig.set(url);
      await store.resetSyncState();
      cloud.clear();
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
    var changed = false;
    var conflicts = 0;
    for (final e in store.dirtyEntries) {
      if (e.groupId.isEmpty) continue;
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

  // 返回 true 表示这条是冲突、留在本机等用户处理，不能当成同步成功
  Future<bool> _pushUpdate(StoredBlock e) async {
    final sent = e.block;
    final sentAt = e.updatedAt;
    await _ensureImages(sent);
    final out = await api.putBlock(
      sent,
      groupId: e.groupId,
      baseVersion: e.version,
      updatedAt: sentAt,
      updatedBy: e.updatedBy,
      allowOthers: e.allowOthers,
    );
    if (!out.conflict) {
      store.markSyncedIfUnchanged(sent.id, out.version, sent, sentAt);
      cloud.notePush(
        sent,
        out.version,
        sentAt,
        e.updatedBy,
        groupId: e.groupId,
        authorId: e.authorId,
        author: accountStore.username,
        allowOthers: e.allowOthers,
      );
      return false;
    }
    final item = out.item;
    if (item == null) throw ApiException('同步失败');
    if (item.block != null && item.block!.sameContent(sent)) {
      store.markSyncedIfUnchanged(sent.id, item.version, sent, sentAt);
      cloud.putRemote(item);
      return false;
    }
    // 云端也变了：镜像对齐，本机改动留着，交给云端页按冲突处理
    cloud.putRemote(item);
    return true;
  }

  Future<bool> _pushDelete(StoredBlock e) async {
    var base = e.version;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        e.block.id,
        groupId: e.groupId,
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

  // 冲突：用云端（本机改动留一份冲突副本）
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

  // 冲突：用我的覆盖云端。冲突时必须以云端当前版本为 base，否则永远 409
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

  // 冲突 / 改：两边分开，本机这份变成独立的本地公告，云端那条留在云端页
  Future<void> splitApart(String id) async {
    final local = store.entryOf(id);
    if (local == null) return;
    store.removeEntry(id);
    store.addLocalCopy(local.block);
    await store.commit();
    notifyListeners();
  }

  // 云端已删除：删掉本地那份
  Future<void> removeLocal(String id) async {
    store.removeEntry(id);
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 云端已删除：本机留着，并变成本地独有
  Future<void> keepLocal(String id) async {
    store.markLocalOnly(id);
    cloud.forget(id);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // ---------- 删除 ----------

  // 双端删除：本机留墓碑，随后推上去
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

  // 只删云端：服务端删掉，本机这条变成本地独有
  Future<void> deleteCloudOnly(String id) async {
    final e = store.entryOf(id);
    if (e == null) return;
    final groupId = e.groupId.isNotEmpty
        ? e.groupId
        : (cloud.entryOf(id)?.groupId ?? '');
    if (groupId.isEmpty) {
      store.markLocalOnly(id);
      cloud.forget(id);
      await store.commit();
      await cloud.commit();
      notifyListeners();
      return;
    }
    var base = cloud.entryOf(id)?.version ?? e.version;
    var done = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        id,
        groupId: groupId,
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

  // 云端独有的一条（本机没有副本）：直接从云端删掉
  Future<void> deleteRemote(String id) async {
    final groupId = cloud.entryOf(id)?.groupId ?? '';
    if (groupId.isEmpty) throw ApiException('找不到这条公告的群组');
    var base = cloud.entryOf(id)?.version ?? 0;
    var done = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.deleteBlock(
        id,
        groupId: groupId,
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

  // 只删本地：云端那条保留，出现在云端页
  Future<void> deleteLocalOnly(String id) async {
    store.removeEntry(id);
    await store.commit();
    notifyListeners();
  }

  // 还没上传过的本地公告，直接删掉就行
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

  // 同步修改：本机已更新，直接把内容推到云端
  Future<UploadResult> pushEdit(String id) async {
    final result = await upload(id);
    if (result.status == UploadStatus.uploaded) {
      await store.commit();
      notifyListeners();
    }
    return result;
  }

  // 仅云端：本机内容另存为新的本地公告，云端用新内容（同一个 id）
  Future<UploadResult> editCloudOnly(String id, Block localBefore) async {
    final result = await upload(id);
    if (result.status != UploadStatus.uploaded) return result;
    store.removeEntry(id);
    store.addLocalCopy(localBefore);
    await store.commit();
    notifyListeners();
    return result;
  }

  // 仅本地：本机这份换成新的本地独有公告，云端保留旧内容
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

  // 把一条本机公告（含图片）上传到服务器。groupId 为空时用本机已选的群。
  Future<UploadResult> upload(
    String id, {
    String? groupId,
    bool allowOthers = true,
  }) async {
    final e = store.entryOf(id);
    if (e == null) return const UploadResult.failed('公告不存在');
    if (e.uploaded && !e.dirty) return const UploadResult.uploaded();

    final targetGroup = (groupId ?? e.groupId).trim();
    if (targetGroup.isEmpty) return const UploadResult.failed('请选择群组');
    if (!groupStore.groups.any((g) => g.id == targetGroup)) {
      return const UploadResult.failed('不在这个群组');
    }
    if (e.groupId != targetGroup) {
      await store.setGroup(
        id,
        targetGroup,
        authorId: accountStore.memberId,
        allowOthers: allowOthers,
      );
    } else if (e.allowOthers != allowOthers) {
      await store.setAllowOthers(id, allowOthers, markDirty: false);
    }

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
        groupId: targetGroup,
        baseVersion: base,
        updatedAt: sentAt,
        updatedBy: e.updatedBy,
        allowOthers: e.allowOthers,
      );
      if (!out.conflict) {
        store.markUploadedIfUnchanged(id, out.version, sent, sentAt);
        cloud.notePush(
          sent,
          out.version,
          sentAt,
          e.updatedBy,
          groupId: targetGroup,
          authorId: accountStore.memberId,
          author: accountStore.username,
          allowOthers: e.allowOthers,
        );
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

  // 上传冲突时用户选择“使用服务器版本”
  Future<void> useServerVersion(String id, RemoteBlock server) async {
    store.adoptRemote(server);
    cloud.putRemote(server);
    await store.commit();
    await cloud.commit();
    notifyListeners();
  }

  // 上传冲突时用户选择“保留本地并覆盖”
  Future<UploadResult> keepLocalUpload(String id, RemoteBlock server) async {
    final before = store.entryOf(id);
    if (before == null) return const UploadResult.failed('公告不存在');
    store.touchForUpload(id);
    final e = store.entryOf(id) ?? before;
    final sent = e.block;
    final sentAt = e.updatedAt;
    final groupId = e.groupId.isNotEmpty ? e.groupId : server.groupId;
    if (groupId.isEmpty) return const UploadResult.failed('请选择群组');
    var base = server.version;
    for (var attempt = 0; attempt < 3; attempt++) {
      final out = await api.putBlock(
        sent,
        groupId: groupId,
        baseVersion: base,
        updatedAt: sentAt,
        updatedBy: e.updatedBy,
        allowOthers: e.allowOthers,
      );
      if (!out.conflict) {
        store.markUploadedIfUnchanged(id, out.version, sent, sentAt);
        cloud.notePush(
          sent,
          out.version,
          sentAt,
          e.updatedBy,
          groupId: groupId,
          authorId: accountStore.memberId,
          author: accountStore.username,
          allowOthers: e.allowOthers,
        );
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
