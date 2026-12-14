import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/board_store.dart';
import 'package:haowai/cloud_store.dart';
import 'package:haowai/groups.dart';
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
  bool pullFull = true;
  final List<String> origins = [];
  List<RemoteBlock> pullItems = const [];

  @override
  Future<PullData> pull({
    required String group,
    required int since,
    required String epoch,
  }) async {
    return PullData(
      items: pullItems,
      rev: 0,
      epoch: '',
      full: pullFull,
      now: 1700000000,
    );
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
      item: RemoteBlock(
        id: remoteId,
        announcementId: announcementId.isEmpty ? remoteId : announcementId,
        block: block,
        version: version,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        deleted: false,
        groupId: groupId,
        authorId: 'yyn',
        author: '测试',
        originId: originId,
      ),
    );
  }

  final List<String> deletes = [];

  @override
  Future<DeleteOutcome> deleteBlock(
    String id, {
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    deletes.add(id);
    return DeleteOutcome(conflict: false, version: baseVersion + 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await accountStore.signIn(
      const Account(
        memberId: 'yyn',
        username: '测试',
        initials: 'yyn',
        token: 'test-token',
      ),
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
    groupStore.reset();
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
}
