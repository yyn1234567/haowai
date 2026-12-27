import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/board_store.dart';
import 'package:haowai/cloud_store.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/hidden_store.dart';
import 'package:haowai/model.dart';
import 'package:haowai/sync_engine.dart';

Block _block(String id, String title) => Block(
  id: id,
  title: title,
  body: '',
  times: const [BlockTime(start: 1000)],
);

class _RetryApi extends Api {
  _RetryApi() : super('https://test.example');

  int calls = 0;
  bool conflictFirst = true;
  final puts = <String>[];
  String? failGroup;
  bool pullFull = true;
  bool nullItem = false;
  String? itemUpdatedBy;
  String? itemUpdatedByName;
  String? itemAuthor;
  int? itemUpdatedAt;
  final List<String> origins = [];
  List<RemoteBlock> pullItems = const [];
  int rev = 0;
  Map<String, int> received = {};

  @override
  Future<Map<String, PullData>> pullAll({
    required Map<String, int> cursors,
    required String epoch,
  }) async {
    received = cursors;
    return {
      for (final group in cursors.keys)
        group: PullData(
          items: pullItems
              .where((e) => e.groupId.isEmpty || e.groupId == group)
              .toList(growable: false),
          rev: rev,
          epoch: '',
          full: pullFull,
          now: 1700000000,
        ),
    };
  }

  @override
  Future<PutOutcome> putBlock(
    Block block, {
    required String remoteId,
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
    String originId = '',
    String announcementId = '',
  }) async {
    calls++;
    puts.add(groupId);
    if (groupId == failGroup) throw ApiException('超时');
    origins.add(originId);
    if (conflictFirst && calls == 1) {
      return PutOutcome(
        conflict: true,
        item: RemoteBlock(
          id: remoteId,
          block: Block(
            id: remoteId,
            title: '云端改过',
            body: '',
            times: const [BlockTime(start: 2000)],
          ),
          version: baseVersion + 1,
          updatedAt: updatedAt + 1,
          updatedBy: 'other',
          deleted: false,
          groupId: groupId,
          authorId: 'yyn',
          author: '测试',
        ),
      );
    }
    final version = baseVersion + 1;
    return PutOutcome(
      conflict: false,
      version: version,
      item: nullItem
          ? null
          : RemoteBlock(
              id: remoteId,
              announcementId: announcementId.isEmpty
                  ? remoteId
                  : announcementId,
              block: block,
              version: version,
              updatedAt: itemUpdatedAt ?? updatedAt,
              updatedBy: itemUpdatedBy ?? updatedBy,
              updatedByName: itemUpdatedByName ?? '',
              createdAt: 123,
              deleted: false,
              groupId: groupId,
              authorId: 'yyn',
              author: itemAuthor ?? '测试',
              originId: originId,
            ),
    );
  }

  final List<String> deletes = [];
  DeleteOutcome Function(String id, String groupId, int version)? onDelete;

  @override
  Future<DeleteOutcome> deleteBlock(
    String id, {
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    deletes.add(id);
    if (onDelete != null) return onDelete!(id, groupId, baseVersion);
    return DeleteOutcome(conflict: false, version: baseVersion + 1);
  }
}

class _FakeGroupsApi extends Api {
  _FakeGroupsApi() : super('http://fake');

  bool online = true;
  int calls = 0;

  @override
  Future<Map<String, dynamic>> groups() async {
    calls++;
    if (!online) throw ApiException('无法连接服务器');
    return {
      'groups': [
        {'id': 'public', 'name': '公共群组', 'kind': 'public', 'visible': true},
        {'id': 'g609', 'name': '609', 'kind': 'custom', 'visible': true},
      ],
    };
  }
}

Future<(BoardStore, CloudStore, SyncEngine)> _engine(
  Directory dir,
  Api api,
) async {
  final store = BoardStore(file: File('${dir.path}/board.json'));
  await store.load();
  final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
  await cloud.load();
  return (store, cloud, SyncEngine(store: store, api: api, cloud: cloud));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
    groupStore.applyRaw({
      'groups': [
        {
          'id': 'public',
          'name': '公共群组',
          'kind': 'public',
          'role': 'member',
          'visible': true,
        },
        {
          'id': 'g609',
          'name': '609',
          'kind': 'custom',
          'role': 'member',
          'visible': true,
        },
      ],
    });
  });

  tearDown(() async {
    await accountStore.clear();
    groupStore.apiForTest = null;
    groupStore.reset();
  });

  test('清理删除记录只保留逻辑公告、同群绑定或本地 ID 匹配的行', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-prune-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final local = await store.create(
      title: '本机',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(local.id, 'public', 'bound', 1);
    await store.setBinding(local.id, 'g609', 'wrong-group', 1);
    store.entryOf(local.id)!.announcementId = 'logical';
    for (final id in ['match', 'bound', local.id, 'wrong-group', 'other']) {
      cloud.putRemote(
        RemoteBlock(
          id: id,
          announcementId: id == 'match' ? 'logical' : 'unrelated',
          block: null,
          version: 2,
          updatedAt: 1000,
          updatedBy: 'other',
          deleted: true,
          groupId: 'public',
        ),
      );
    }
    await engine.sync();
    expect(engine.error, isNull);
    expect(
      cloud.entries.map((e) => e.id),
      unorderedEquals(['match', 'bound', local.id]),
    );
  });

  for (final mode in ['取消同步', '删除两端', '删除云端', '云端单行', '403', '无冲突详情', '已删除']) {
    test('删除保护：$mode', () async {
      final dir = await Directory.systemTemp.createTemp('haowai-delete-');
      addTearDown(() => dir.delete(recursive: true));
      final api = _RetryApi();
      final (store, cloud, engine) = await _engine(dir, api);
      final block = await store.create(
        title: '本机',
        body: '',
        times: const [BlockTime(start: 1000)],
      );
      final single = mode == '云端单行';
      if (!single) await store.setBinding(block.id, 'public', 'r1', 1);
      await store.setBinding(block.id, 'g609', 'r2', 1);
      RemoteBlock row(int version) => RemoteBlock(
        id: 'r2',
        block: _block('r2', version == 1 ? '本机' : '新版本'),
        version: version,
        updatedAt: 1000,
        updatedBy: 'other',
        deleted: version == 2 && mode == '已删除',
        groupId: 'g609',
      );
      cloud.putRemote(row(1));
      api.onDelete = (id, group, version) {
        expect(version, 1);
        if (id == 'r1') return const DeleteOutcome(conflict: false);
        if (mode == '403') throw ApiException('拒绝', status: 403);
        return DeleteOutcome(
          conflict: true,
          item: mode == '无冲突详情' ? null : row(2),
        );
      };
      final action = switch (mode) {
        '删除两端' => engine.deleteBoth(block.id),
        '删除云端' => engine.deleteCloudOnly(block.id),
        '云端单行' => engine.deleteCloudBlock(
          remoteId: 'r2',
          groupId: 'g609',
          baseVersion: 1,
        ),
        _ => engine.setSyncGroups(block.id, {}),
      };
      if (mode == '已删除') {
        await action;
      } else {
        await expectLater(
          action,
          throwsA(
            isA<ApiException>().having(
              (e) => e.status,
              'status',
              mode == '403' ? 403 : 409,
            ),
          ),
        );
      }
      expect(api.deletes, [if (!single) 'r1', 'r2']);
      final (restored, mirror, _) = await _engine(dir, api);
      final entry = restored.entryOf(block.id)!;
      expect(entry.block.title, '本机');
      if (mode == '已删除') {
        expect(entry.syncIds, isEmpty);
        expect(mirror.entryOf('r2'), isNull);
        return;
      }
      expect(entry.syncIds, {'g609': 'r2'});
      expect(entry.versionFor('g609'), 1);
      final conflict = mode != '403' && mode != '无冲突详情';
      expect(entry.conflictGroups.contains('g609'), conflict);
      expect(mirror.entryOf('r2')!.version, conflict ? 2 : 1);
    });
  }

  for (final mode in ['冲突', '部分成功', '无可推送群', '全部成功']) {
    test('仅云端编辑：$mode', () async {
      final dir = await Directory.systemTemp.createTemp('haowai-cloud-edit-');
      addTearDown(() => dir.delete(recursive: true));
      final api = _RetryApi()..conflictFirst = mode != '全部成功';
      final (store, _, engine) = await _engine(dir, api);
      final block = await store.create(
        title: '新稿',
        body: '',
        times: const [BlockTime(start: 1000)],
      );
      await store.setBinding(
        block.id,
        mode == '无可推送群' ? 'hidden' : 'public',
        'r1',
        1,
      );
      if (mode == '部分成功') await store.setBinding(block.id, 'g609', 'r2', 1);
      await store.markDirty(block.id);
      final result = engine.editCloudOnly(block.id, _block(block.id, '旧稿'));
      if (mode == '全部成功') {
        await result;
        expect(store.blocks.single.title, '旧稿');
        return;
      }
      await expectLater(result, throwsA(isA<ApiException>()));
      final (restored, _, _) = await _engine(dir, api);
      expect(restored.blocks.single.title, '新稿');
      final entry = restored.entryOf(block.id)!;
      if (mode != '无可推送群') expect(entry.conflictGroups, contains('public'));
      if (mode == '部分成功') expect(entry.versionFor('g609'), 2);
    });
  }

  test('部分群上传成功后重启只续传失败群，编辑后重新覆盖全部绑定', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-pending-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false
      ..failGroup = 'g609';
    final (store, _, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '稿',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await expectLater(
      engine.setSyncGroups(block.id, {'public', 'g609'}),
      throwsA(isA<ApiException>()),
    );
    final (restored, _, retry) = await _engine(dir, api);
    final entry = restored.entryOf(block.id)!;
    expect(entry.pendingGroups, {'g609'});
    api.failGroup = null;
    await retry.sync();
    expect(api.puts, ['public', 'g609', 'g609']);
    expect(entry.dirty, isFalse);
    await restored.markDirty(block.id);
    await retry.sync();
    expect(api.puts.skip(3), ['public', 'g609']);
  });

  test('仅云端编辑中断后重启续传，原稿留在本机', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-retry-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false
      ..failGroup = 'g609';
    final (store, _, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '原稿',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 1);
    await store.setBinding(block.id, 'g609', 'r2', 2);
    await store.update(
      block.id,
      title: '新稿',
      body: '',
      times: block.times,
      cloudOnly: true,
    );
    await expectLater(
      engine.editCloudOnly(block.id, block),
      throwsA(isA<ApiException>()),
    );
    api.failGroup = null;
    final (restored, _, retry) = await _engine(dir, api);
    expect(restored.resourceBlocks.map((b) => b.title), ['新稿', '原稿']);
    await retry.sync();
    expect(restored.blocks.single.title, '原稿');
    expect(api.puts, ['public', 'g609', 'g609']);
  });

  test('多群删除失败重启保留原始版本，只删未完成群', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-delete-retry-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (store, _, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '稿',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 3);
    await store.setBinding(block.id, 'g609', 'r2', 7);
    api.onDelete = (id, _, _) {
      if (id == 'r2') throw ApiException('超时');
      return const DeleteOutcome(conflict: false);
    };
    await expectLater(
      engine.deleteBoth(block.id),
      throwsA(isA<ApiException>()),
    );
    final (restored, _, retry) = await _engine(dir, api);
    expect(restored.pendingDeletes.keys, ['r2']);
    api.onDelete = (id, _, version) {
      expect(version, 7);
      return const DeleteOutcome(conflict: false);
    };
    await retry.sync();
    expect(restored.pendingDeletes, isEmpty);
    expect(restored.entryOf(block.id), isNull);
    expect(api.deletes, ['r1', 'r2', 'r2']);
  });

  test('在线编辑遇到另一设备修改时不自动提高版本重写', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-edit-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi();
    final (_, cloud, engine) = await _engine(dir, api);
    await expectLater(
      engine.editCloudBlock(
        _block('r1', '新稿'),
        remoteId: 'r1',
        groupId: 'public',
        baseVersion: 2,
      ),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)),
    );
    expect(api.puts, ['public']);
    expect(cloud.entryOf('r1')?.version, 3);
  });

  test('重启时只复用与云端镜像一致的游标', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cursors-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..rev = 5;
    Future<void> restart() async {
      final (_, _, engine) = await _engine(dir, api);
      await engine.sync();
      expect(engine.error, isNull);
    }

    await restart();
    await restart();
    expect(api.received['public'], 5);
    final (store, _, _) = await _engine(dir, api);
    await store.commit(cursors: {'public': 6});
    await restart();
    expect(api.received, {'public': 0, 'g609': 5});
    final file = File('${dir.path}/cloud.json');
    await file.writeAsString('{');
    await restart();
    expect(api.received, {'public': 0, 'g609': 0});
    await file.delete();
    await restart();
    expect(api.received, {'public': 0, 'g609': 0});
  });

  test('推送冲突时保留本机并标记冲突，不自动覆盖', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '本机',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 0);
    await store.markDirty(block.id);

    final api = _RetryApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(engine.error, isNull);
    expect(api.calls, 1);
    expect(store.entryOf(block.id)!.dirty, isTrue);
    expect(store.entryOf(block.id)!.conflictGroups, contains('public'));
    expect(store.entryOf(block.id)!.versionFor('public'), 0);
    expect(store.blocks.single.title, '本机');
    final barrier = await Directory('${dir.path}/board.json.conflicts.json.tmp')
        .create();
    await expectLater(
      engine.useCloud('r1'),
      throwsA(isA<BoardStoreException>()),
    );
    expect(store.blocks.single.title, '本机');
    expect(store.conflicts, isEmpty);
    await barrier.delete();
    await engine.useCloud('r1');
    expect(store.blocks.single.title, '云端改过');
    final reopened = BoardStore(file: File('${dir.path}/board.json'));
    await reopened.load();
    expect(reopened.conflicts.single.block.title, '本机');
    expect(reopened.blocks.single.title, '云端改过');
  });

  test('别人发的公告本地修改后也能推送', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-other-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '收到的',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final entry = store.entryOf(block.id)!;
    entry.authorId = 'other';
    await store.setBinding(block.id, 'public', 'r1', 1);
    await store.markDirty(block.id);

    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false;
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(api.calls, 1);
    expect(store.entryOf(block.id)!.dirty, isFalse);
  });

  test('转存到寝室群后只显示寝室群那条，并把来源 id 传给服务端', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-transfer-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final source = RemoteBlock(
      id: 'pub1',
      block: Block(
        id: 'pub1',
        title: '公共群的公告',
        body: '',
        times: const [BlockTime(start: 3000)],
      ),
      version: 1,
      updatedAt: 100,
      updatedBy: 'srv',
      deleted: false,
      groupId: 'public',
      authorId: 'other',
      author: '别人',
    );
    cloud.putRemote(source);
    final api = _RetryApi()..conflictFirst = false;
    final engine = SyncEngine(store: store, api: api, cloud: cloud);

    expect(engine.cloudItems.single.id, 'pub1');
    await engine.adoptTransfer(engine.cloudItems.single, 'g609');

    expect(api.origins, isNotEmpty);
    expect(api.origins, everyElement('pub1'));
    expect(engine.cloudItems, isEmpty);
    expect(store.blocks.single.title, '公共群的公告');
    final entry = store.entryOf(store.blocks.single.id)!;
    expect(entry.groups, {'g609'});
    expect(entry.originId, 'pub1');
  });

  test('修改同步范围会删掉旧群的云端行，本机公告不会变成云端待接收', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-scope-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '要换群',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 1);
    final api = _RetryApi()..conflictFirst = false;
    final engine = SyncEngine(store: store, api: api, cloud: cloud);

    await engine.setSyncGroups(block.id, {'g609'});

    expect(api.deletes, ['r1']);
    final entry = store.entryOf(block.id)!;
    expect(entry.groups, {'g609'});
    expect(entry.uploaded, isTrue);
    expect(entry.dirty, isFalse);
    // 自己同步出去的公告不会出现在云端待接收列表里
    expect(engine.cloudItems, isEmpty);
  });

  test('本地绑定丢了但云端还有自己的行：按内容补回绑定，不再游离', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-relink-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '丢了绑定',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final remote = RemoteBlock(
      id: 'r9',
      block: block,
      version: 3,
      updatedAt: 100,
      updatedBy: 'srv',
      deleted: false,
      groupId: 'public',
      authorId: 'yyn',
      author: '测试',
    );
    cloud.putRemote(remote);
    final api = _RetryApi()..pullItems = [remote];
    final engine = SyncEngine(store: store, api: api, cloud: cloud);

    await engine.sync();

    final entry = store.entryOf(block.id)!;
    expect(entry.uploaded, isTrue);
    expect(entry.groups, {'public'});
    expect(entry.versionFor('public'), 3);
    expect(engine.cloudItems, isEmpty);
  });

  test('同名公告按完整内容补绑，第二个群复用刚认领的逻辑公告', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-index-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final other = await store.create(
      title: '同名',
      body: '不同正文',
      times: const [BlockTime(start: 1000)],
    );
    final own = await store.create(
      title: '同名',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    for (final group in ['public', 'g609']) {
      cloud.putRemote(
        RemoteBlock(
          id: 'r-$group',
          announcementId: 'aid',
          groupId: group,
          block: _block('r-$group', '同名'),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          authorId: group == 'public' ? 'yyn' : 'other',
        ),
      );
    }
    await engine.sync();
    expect(store.entryOf(other.id)!.uploaded, isFalse);
    expect(store.entryOf(own.id)!.groups, {'public', 'g609'});
    expect(engine.cloudItems, isEmpty);
    expect(engine.noticeIds, isEmpty);
  });

  test('同一条公告在两个群只显示一条，时间相同优先私有群', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-merge-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final pub = RemoteBlock(
      id: 'rpub',
      announcementId: 'aid1',
      block: _block('rpub', '公共内容'),
      version: 1,
      updatedAt: 100,
      updatedBy: 'srv',
      deleted: false,
      groupId: 'public',
      authorId: 'other',
      author: '别人',
    );
    final priv = RemoteBlock(
      id: 'rpriv',
      announcementId: 'aid1',
      block: _block('rpriv', '私有内容'),
      version: 1,
      updatedAt: 100,
      updatedBy: 'srv',
      deleted: false,
      groupId: 'g609',
      authorId: 'other',
      author: '别人',
    );
    final api = _RetryApi()..pullItems = [pub, priv];
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(engine.cloudItems, hasLength(1));
    final item = engine.cloudItems.single;
    expect(item.block!.title, '私有内容');
    expect(item.groupIds, containsAll(['public', 'g609']));

    await engine.adopt(item.id);
    expect(store.blocks, hasLength(1));
    final adopted = store.blocks.single;
    expect(adopted.title, '私有内容');
    expect(store.entryOf(adopted.id)!.groups, {'public', 'g609'});
    expect(engine.cloudItems, isEmpty);
  });

  test('同一条公告新同步了一个群时自动补绑定，不多出显示', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-bind-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '公共内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final entry = store.entryOf(block.id)!;
    entry.announcementId = 'aid1';
    await store.setBinding(block.id, 'public', 'rpub', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'rpub',
        announcementId: 'aid1',
        block: block,
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'public',
        authorId: 'other',
      ),
    );
    final api = _RetryApi()
      ..pullFull = false
      ..pullItems = [
        RemoteBlock(
          id: 'rpriv',
          announcementId: 'aid1',
          block: _block('rpriv', '公共内容'),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'g609',
          authorId: 'other',
        ),
      ];
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(entry.groups, {'public', 'g609'});
    expect(engine.cloudItems, isEmpty);
  });

  test('一个群的副本被删后本机有提示，保留本地只移除那个群', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-sync-removed-');
    addTearDown(() => dir.delete(recursive: true));

    final store = BoardStore(file: File('${dir.path}/board.json'));
    await store.load();
    final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
    await cloud.load();

    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final entry = store.entryOf(block.id)!;
    entry.announcementId = 'aid1';
    await store.setBinding(block.id, 'public', 'rpub', 1);
    await store.setBinding(block.id, 'g609', 'rpriv', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'rpriv',
        announcementId: 'aid1',
        block: block,
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
      ),
    );
    final api = _RetryApi()
      ..pullItems = [
        RemoteBlock(
          id: 'rpub',
          announcementId: 'aid1',
          block: null,
          version: 2,
          updatedAt: 200,
          updatedBy: 'srv',
          deleted: true,
          groupId: 'public',
          authorId: 'other',
        ),
        RemoteBlock(
          id: 'rpriv',
          announcementId: 'aid1',
          block: block,
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'g609',
          authorId: 'other',
        ),
      ];
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(engine.cloudItems.single.tag, CloudTag.removed);
    expect(engine.noticeIds, contains(block.id));

    await engine.keepLocal(engine.cloudItems.single.id);
    expect(entry.groups, {'g609'});
    expect(engine.cloudItems, isEmpty);
  });

  test('云端元信息只统计可见且存活的行：只在私人群、最新修改人、不可见群不影响', () async {
    groupStore.applyRaw({
      'groups': [
        {'id': 'public', 'name': '公共群组', 'kind': 'public', 'visible': true},
        {'id': 'g609', 'name': '609', 'kind': 'custom', 'visible': true},
        {'id': 'g2', 'name': '二群', 'kind': 'custom', 'visible': false},
      ],
    });
    final privOnly = RemoteBlock(
      id: 'rpriv',
      announcementId: 'aid-priv',
      block: _block('rpriv', '私人群公告'),
      version: 1,
      updatedAt: 100,
      updatedBy: 'nx',
      updatedByName: '聂鑫',
      deleted: false,
      groupId: 'g609',
      authorId: 'nx',
      author: '聂鑫',
    );
    final pub = RemoteBlock(
      id: 'rpub',
      announcementId: 'aid-shared',
      block: _block('rpub', '公共旧内容'),
      version: 1,
      updatedAt: 100,
      updatedBy: 'other',
      updatedByName: '别人',
      deleted: false,
      groupId: 'public',
      authorId: 'other',
      author: '别人',
    );
    final privEdited = RemoteBlock(
      id: 'rpriv2',
      announcementId: 'aid-shared',
      block: _block('rpriv2', '私有改过'),
      version: 2,
      updatedAt: 300,
      updatedBy: 'nx',
      updatedByName: '聂鑫',
      deleted: false,
      groupId: 'g609',
      authorId: 'other',
      author: '别人',
    );
    final hiddenEdited = RemoteBlock(
      id: 'rhidden',
      announcementId: 'aid-shared',
      block: _block('rhidden', '不可见群改过'),
      version: 5,
      updatedAt: 900,
      updatedBy: 'hider',
      updatedByName: '不可见的人',
      deleted: false,
      groupId: 'g2',
      authorId: 'other',
      author: '别人',
    );
    final api = _RetryApi()
      ..pullFull = false
      ..pullItems = [privOnly, pub, privEdited, hiddenEdited];
    final dir = await Directory.systemTemp.createTemp('haowai-meta-');
    addTearDown(() => dir.delete(recursive: true));
    final (_, _, engine) = await _engine(dir, api);
    await engine.sync();

    final items = {for (final item in engine.cloudItems) item.id: item};
    expect(items.keys, containsAll(['aid-priv', 'aid-shared']));
    expect(items.keys, isNot(contains('rhidden')));

    final onlyPriv = items['aid-priv']!;
    expect(onlyPriv.groupIds, {'g609'});
    expect(onlyPriv.groupNames, ['609']);
    expect(onlyPriv.changePerson, '聂鑫');
    expect(onlyPriv.changeTime, 100);
    expect(onlyPriv.changeAction, '创建');

    final shared = items['aid-shared']!;
    expect(shared.groupIds, {'public', 'g609'});
    expect(shared.groupNames, ['公共群组', '609']);
    expect(shared.changePerson, '聂鑫');
    expect(shared.changeTime, 300);
    expect(shared.changeAction, '修改');
  });

  test('云端元信息：新建取最早一行，管理员修改不显示人，旧数据回退作者', () async {
    final createdLater = RemoteBlock(
      id: 'r-a-pub',
      announcementId: 'aid-create',
      block: _block('r-a-pub', '甲'),
      version: 1,
      updatedAt: 200,
      updatedBy: 'jia',
      updatedByName: '甲',
      deleted: false,
      groupId: 'public',
      authorId: 'jia',
      author: '甲',
    );
    final createdEarlier = RemoteBlock(
      id: 'r-a-priv',
      announcementId: 'aid-create',
      block: _block('r-a-priv', '乙'),
      version: 1,
      updatedAt: 100,
      updatedBy: 'yi',
      updatedByName: '乙',
      deleted: false,
      groupId: 'g609',
      authorId: 'yi',
      author: '乙',
    );
    final adminEdit = RemoteBlock(
      id: 'r-b',
      announcementId: 'aid-admin',
      block: _block('r-b', '管理员改'),
      version: 2,
      updatedAt: 300,
      updatedBy: 'admin',
      updatedByName: '',
      deleted: false,
      groupId: 'public',
      authorId: 'jia',
      author: '原作者',
    );
    final oldEdit = RemoteBlock(
      id: 'r-c',
      announcementId: 'aid-old',
      block: _block('r-c', '旧数据'),
      version: 3,
      updatedAt: 400,
      updatedBy: 'nx',
      updatedByName: '',
      deleted: false,
      groupId: 'public',
      authorId: 'jia',
      author: '原作者',
    );
    final api = _RetryApi()
      ..pullFull = false
      ..pullItems = [createdLater, createdEarlier, adminEdit, oldEdit];
    final dir = await Directory.systemTemp.createTemp('haowai-meta2-');
    addTearDown(() => dir.delete(recursive: true));
    final (_, _, engine) = await _engine(dir, api);
    await engine.sync();

    final items = {for (final item in engine.cloudItems) item.id: item};
    final created = items['aid-create']!;
    expect(created.groupIds, {'public', 'g609'});
    expect(created.changePerson, '乙');
    expect(created.changeTime, 100);
    expect(created.changeAction, '创建');

    final admin = items['aid-admin']!;
    expect(admin.changePerson, '');
    expect(admin.changeTime, 300);
    expect(admin.changeAction, '修改');

    final old = items['aid-old']!;
    expect(old.changePerson, '原作者');
    expect(old.changeTime, 400);
    expect(old.changeAction, '修改');
  });

  test('一个群副本被删后只显示存活群', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-meta-removed-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final entry = store.entryOf(block.id)!;
    await store.setBinding(block.id, 'public', 'rpub', 1);
    await store.setBinding(block.id, 'g609', 'rpriv', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'rpriv',
        announcementId: block.id,
        block: block,
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        updatedByName: '维护',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );
    cloud.putRemote(
      RemoteBlock(
        id: 'rpub',
        announcementId: block.id,
        block: null,
        version: 2,
        updatedAt: 200,
        updatedBy: 'nx',
        updatedByName: '聂鑫',
        deleted: true,
        groupId: 'public',
        authorId: 'other',
        author: '别人',
      ),
    );

    expect(entry.groups, {'public', 'g609'});
    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.removed);
    expect(item.groupIds, {'g609'});
    expect(item.groupNames, ['609']);
    expect(item.changePerson, '别人');
    expect(engine.noticeIds, contains(block.id));
  });

  test('所有副本都被删时回退到群组与本地绑定，且没有变动动作', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-meta-dead-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'rpub', 1);
    await store.setBinding(block.id, 'g609', 'rpriv', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'rpub',
        announcementId: block.id,
        block: null,
        version: 2,
        updatedAt: 200,
        updatedBy: 'admin',
        updatedByName: '',
        deleted: true,
        groupId: 'public',
        authorId: 'other',
        author: '别人',
      ),
    );
    cloud.putRemote(
      RemoteBlock(
        id: 'rpriv',
        announcementId: block.id,
        block: null,
        version: 3,
        updatedAt: 300,
        updatedBy: 'nx',
        updatedByName: '聂鑫',
        deleted: true,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );

    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.removed);
    expect(item.groupIds, {'public', 'g609'});
    expect(item.groupNames, ['公共群组', '609']);
    expect(item.changePerson, '聂鑫');
    expect(item.changeTime, 300);
    expect(item.changeAction, '');
  });

  test('删除云端公告一次删掉所有可见存活副本并清空本地绑定', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-delete-cloud-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..conflictFirst = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '本机内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 1);
    await store.setBinding(block.id, 'g609', 'r2', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'r1',
        announcementId: block.id,
        block: _block('r1', '云端新版'),
        version: 2,
        updatedAt: 200,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'public',
        authorId: 'other',
        author: '别人',
      ),
    );
    cloud.putRemote(
      RemoteBlock(
        id: 'r2',
        announcementId: block.id,
        block: _block('r2', '云端新版'),
        version: 2,
        updatedAt: 200,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );
    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.modified);
    expect(item.groupIds, {'public', 'g609'});

    await expectLater(
      engine.deleteCloudItem('r2', groupId: 'g609', baseVersion: 1),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)),
    );
    expect(api.deletes, isEmpty);
    await engine.deleteCloudItem(item.entry.id);

    expect(api.deletes.toSet(), {'r1', 'r2'});
    expect(api.deletes, hasLength(2));
    expect(cloud.entryOf('r1'), isNull);
    expect(cloud.entryOf('r2'), isNull);
    expect(engine.cloudItems, isEmpty);
    final entry = store.entryOf(block.id)!;
    expect(entry.syncIds, isEmpty);
    expect(entry.groups, isEmpty);
    expect(entry.dirty, isFalse);
    expect(store.blocks, hasLength(1));
  });

  test('云端新增公告删除一次后从云端页消失', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-delete-added-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..conflictFirst = false;
    final (_, cloud, engine) = await _engine(dir, api);
    cloud.putRemote(
      RemoteBlock(
        id: 'r1',
        announcementId: 'aid-added',
        block: _block('r1', '共享公告'),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'public',
        authorId: 'other',
        author: '别人',
      ),
    );
    cloud.putRemote(
      RemoteBlock(
        id: 'r2',
        announcementId: 'aid-added',
        block: _block('r2', '共享公告'),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );
    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.added);
    expect(item.id, 'aid-added');

    await engine.deleteCloudItem(item.entry.id);

    expect(api.deletes.toSet(), {'r1', 'r2'});
    expect(cloud.entryOf('r1'), isNull);
    expect(cloud.entryOf('r2'), isNull);
    expect(engine.cloudItems, isEmpty);
  });

  test('隐藏的云端公告仍保留在列表里，但不计入数量', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-hidden-count-');
    addTearDown(() => dir.delete(recursive: true));
    addTearDown(hiddenStore.clear);
    final api = _RetryApi()..pullFull = false;
    final (_, cloud, engine) = await _engine(dir, api);
    cloud.putRemote(
      RemoteBlock(
        id: 'r1',
        announcementId: 'aid-hidden',
        block: _block('r1', '隐藏公告'),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );
    await hiddenStore.hide('aid-hidden');

    expect(engine.cloudItems, hasLength(1));
    expect(engine.pendingCount, 0);
  });

  test('删除云端公告同时清掉已删除群的副本和绑定', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-delete-mixed-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..conflictFirst = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'rpub', 1);
    await store.setBinding(block.id, 'g609', 'rpriv', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'rpriv',
        announcementId: block.id,
        block: block,
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
        groupId: 'g609',
        authorId: 'other',
        author: '别人',
      ),
    );
    cloud.putRemote(
      RemoteBlock(
        id: 'rpub',
        announcementId: block.id,
        block: null,
        version: 2,
        updatedAt: 200,
        updatedBy: 'srv',
        deleted: true,
        groupId: 'public',
        authorId: 'other',
        author: '别人',
      ),
    );
    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.removed);

    await engine.deleteCloudItem(item.entry.id);

    expect(api.deletes, ['rpriv']);
    expect(cloud.entryOf('rpub'), isNull);
    expect(cloud.entryOf('rpriv'), isNull);
    expect(engine.cloudItems, isEmpty);
    expect(store.entryOf(block.id)!.syncIds, isEmpty);
  });

  test('找不到云端项时退回单行删除', () async {
    final dir = await Directory.systemTemp.createTemp(
      'haowai-delete-fallback-',
    );
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..conflictFirst = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '本机公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 1);
    cloud.putRemote(
      RemoteBlock(
        id: 'r1',
        announcementId: block.id,
        block: block,
        version: 1,
        updatedAt: 100,
        updatedBy: 'yyn',
        deleted: false,
        groupId: 'public',
        authorId: 'yyn',
        author: '测试',
      ),
    );
    expect(engine.cloudItems, isEmpty);

    await engine.deleteCloudItem('r1');

    expect(api.deletes, ['r1']);
    expect(cloud.entryOf('r1'), isNull);
    expect(store.entryOf(block.id)!.syncIds, isEmpty);
  });

  test('推送成功后用服务端返回的公告更新云端镜像', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-push-item-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..itemUpdatedBy = 'yyn'
      ..itemUpdatedByName = '服务端改名'
      ..itemAuthor = '服务端作者'
      ..itemUpdatedAt = 777;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '本机',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await engine.setSyncGroups(block.id, {'public'});

    final remoteId = store.entryOf(block.id)!.remoteIdFor('public')!;
    final saved = cloud.entryOf(remoteId)!;
    expect(saved.updatedBy, 'yyn');
    expect(saved.updatedByName, '服务端改名');
    expect(saved.author, '服务端作者');
    expect(saved.updatedAt, 777);
    expect(saved.createdAt, 123);
    expect(saved.version, 1);
  });

  test('推送成功但服务端没返回公告时，本地补齐云端镜像', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-push-fallback-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..nullItem = true;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '本机',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await engine.setSyncGroups(block.id, {'public'});

    final remoteId = store.entryOf(block.id)!.remoteIdFor('public')!;
    final saved = cloud.entryOf(remoteId)!;
    expect(saved.updatedBy, 'yyn');
    expect(saved.updatedByName, '测试');
    expect(saved.author, '测试');
    expect(saved.authorId, 'yyn');
    expect(saved.announcementId, block.id);
    expect(saved.version, 1);
    expect(saved.deleted, isFalse);
  });

  test('仅本地修改后同步不会自动认领回云端', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-detach-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '仅本地',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await engine.setSyncGroups(block.id, {'public'});
    final entry = store.entryOf(block.id)!;
    expect(entry.uploaded, isTrue);

    await engine.editLocalOnly(block.id);
    expect(entry.uploaded, isFalse);
    expect(entry.localOnly, isTrue);
    expect(entry.announcementId, isNot(block.id));
    expect(cloud.entries, isNotEmpty);

    await engine.sync();
    expect(entry.uploaded, isFalse);
    expect(entry.groups, isEmpty);
    expect(entry.localOnly, isTrue);
  });

  test('内容相同的云端公告属于别人时不会被认领', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-own-only-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    final block = await store.create(
      title: '相同内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final remote = RemoteBlock(
      id: 'r-other',
      block: block,
      version: 1,
      updatedAt: 100,
      updatedBy: 'srv',
      deleted: false,
      groupId: 'public',
      authorId: 'other',
      author: '别人',
    );
    cloud.putRemote(remote);
    api.pullItems = [remote];

    await engine.sync();

    final entry = store.entryOf(block.id)!;
    expect(entry.uploaded, isFalse);
    expect(entry.syncIds, isEmpty);
  });

  test('空闲同步没有本地变化时不写盘也不通知', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-idle-sync-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()
      ..conflictFirst = false
      ..pullFull = false;
    final (store, cloud, engine) = await _engine(dir, api);
    await engine.sync();
    final storeRevision = store.revision;
    final cloudRevision = cloud.revision;

    await engine.sync();

    expect(store.revision, storeRevision);
    expect(cloud.revision, cloudRevision);
  });

  test('群组上次加载失败后，下一次同步会重新拉群组并恢复', () async {
    final fakeGroups = _FakeGroupsApi();
    groupStore.apiForTest = fakeGroups;
    await groupStore.load(force: true);
    expect(groupStore.groups, hasLength(2));
    expect(groupStore.error, isNull);

    fakeGroups.online = false;
    await groupStore.load(force: true);
    expect(groupStore.groups, hasLength(2));
    expect(groupStore.error, '无法连接服务器');

    fakeGroups.online = true;
    final dir = await Directory.systemTemp.createTemp('haowai-sync-groups-');
    addTearDown(() => dir.delete(recursive: true));
    final api = _RetryApi()..pullFull = false;
    final (_, _, engine) = await _engine(dir, api);
    await engine.sync();

    expect(fakeGroups.calls, 3);
    expect(groupStore.error, isNull);
    expect(engine.error, isNull);
    expect(groupStore.groups, hasLength(2));
  });
}
