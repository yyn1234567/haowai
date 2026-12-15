import 'dart:convert';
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

Block _b(String id, String title, int start, {String body = ''}) => Block(
  id: id,
  title: title,
  body: body,
  times: [BlockTime(start: start)],
);

Future<BoardStore> _store(Directory dir) async {
  final s = BoardStore(file: File('${dir.path}/board.json'));
  await s.load();
  return s;
}

Future<CloudStore> _cloud(Directory dir) async {
  final c = CloudStore(file: File('${dir.path}/cloud.json'));
  await c.load();
  return c;
}

class _FakeApi extends Api {
  _FakeApi() : super('http://fake');

  PullData? pullData;
  final List<String> pushedRemote = [];
  final List<String> pushedGroups = [];
  final List<int> pushedBases = [];
  final List<String> pushedAnnouncements = [];
  final List<String> deletedRemote = [];
  final List<String> deletedGroups = [];
  PutOutcome Function(Block block, String remoteId, int baseVersion)? onPut;
  DeleteOutcome Function(String remoteId, int baseVersion)? onDelete;

  @override
  Future<PullData> pull({
    required String group,
    required int since,
    required String epoch,
  }) async {
    return pullData ??
        const PullData(items: [], rev: 0, epoch: 'e', full: false, now: 1);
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
    pushedRemote.add(remoteId);
    pushedGroups.add(groupId);
    pushedBases.add(baseVersion);
    pushedAnnouncements.add(announcementId);
    final handler = onPut;
    if (handler != null) return handler(block, remoteId, baseVersion);
    final version = baseVersion + 1;
    return PutOutcome(
      conflict: false,
      item: RemoteBlock(
        id: remoteId,
        announcementId: announcementId.isEmpty ? remoteId : announcementId,
        block: block,
        version: version,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        deleted: false,
        groupId: groupId,
        authorId: accountStore.memberId,
        author: accountStore.username,
      ),
      version: version,
    );
  }

  @override
  Future<DeleteOutcome> deleteBlock(
    String id, {
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    deletedRemote.add(id);
    deletedGroups.add(groupId);
    final handler = onDelete;
    if (handler != null) return handler(id, baseVersion);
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
          'members': 3,
        },
        {
          'id': 'g1',
          'name': '群一',
          'kind': 'custom',
          'role': 'member',
          'visible': true,
          'creator': '群主',
          'members': 2,
        },
      ],
    });
  });

  tearDown(() async {
    await accountStore.clear();
    groupStore.reset();
  });

  test('本机新建、排序、删除都落盘，重开还在', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-store-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final later = await store.create(
      title: '晚',
      body: '',
      times: const [BlockTime(start: 3000)],
    );
    await store.create(
      title: '早',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.flush();
    expect(store.blocks.map((e) => e.title), ['早', '晚']);

    final again = await _store(dir);
    expect(again.blocks.map((e) => e.title), ['早', '晚']);
    expect(again.isUploaded(later.id), isFalse);
    expect(again.entryOf(later.id)!.syncIds, isEmpty);

    await again.delete(later.id);
    await again.flush();
    final third = await _store(dir);
    expect(third.blocks.map((e) => e.title), ['早']);
  });

  test('2.0.0 的单群数据迁移成多群绑定；没上传的变成本地公告', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-migrate-');
    addTearDown(() => dir.delete(recursive: true));

    final file = File('${dir.path}/board.json');
    await file.writeAsString(
      jsonEncode({
        'schema': 5,
        'device': 'dev',
        'order': ['aaaaaaaa', 'bbbbbbbb'],
        'blocks': [
          {
            'id': 'aaaaaaaa',
            'title': '已上云',
            'body': '',
            'times': [
              {'start': 1000, 'end': 0, 'note': ''},
            ],
            'images': <String>[],
            'source': '',
            'links': <Map<String, dynamic>>[],
            'version': 3,
            'uploaded': true,
            'dirty': false,
            'updatedAt': 100,
            'updatedBy': 'dev',
            'deleted': false,
            'detached': false,
            'groupId': 'public',
            'authorId': 'yyn',
          },
          {
            'id': 'bbbbbbbb',
            'title': '只在本地',
            'body': '',
            'times': [
              {'start': 2000, 'end': 0, 'note': ''},
            ],
            'images': <String>[],
            'source': '',
            'links': <Map<String, dynamic>>[],
            'version': 0,
            'uploaded': false,
            'dirty': false,
            'updatedAt': 0,
            'updatedBy': '',
            'deleted': false,
            'detached': false,
            'groupId': 'g609',
          },
        ],
      }),
    );

    final store = await _store(dir);
    final synced = store.entryOf('aaaaaaaa')!;
    expect(synced.syncIds, {'public': 'aaaaaaaa'});
    expect(synced.versionFor('public'), 3);
    expect(synced.uploaded, isTrue);
    final local = store.entryOf('bbbbbbbb')!;
    expect(local.syncIds, isEmpty);
    expect(local.uploaded, isFalse);
  });

  test('1.5 的旧 prefs 不再恢复公告，加载后会被清掉', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-legacy-');
    addTearDown(() => dir.delete(recursive: true));

    final cache = jsonEncode({
      'rev': 7,
      'items': [
        {
          'id': '0123456789',
          'title': '旧公告',
          'body': '正文',
          'times': [
            {'start': 1000, 'end': 0, 'note': ''},
          ],
          'images': <String>[],
          'source': '',
          'links': <Map<String, dynamic>>[],
        },
      ],
    });
    SharedPreferences.setMockInitialValues({
      'cache_blocks_v1': cache,
      'local_order_v1': <String>['0123456789'],
    });

    final file = File('${dir.path}/board.json');
    await file.writeAsString(
      jsonEncode({
        'schema': 2,
        'device': 'dev',
        'cursor': 0,
        'epoch': '',
        'order': <String>[],
        'blocks': <Map<String, dynamic>>[],
      }),
    );

    final store = await _store(dir);
    expect(store.blocks, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('cache_blocks_v1'), isFalse);
    expect(prefs.containsKey('local_order_v1'), isFalse);
  });

  test('加载时选最新的可解析文件：新的 .tmp 优先于旧的 board.json', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-latest-');
    addTearDown(() => dir.delete(recursive: true));

    String board(String title) => jsonEncode({
      'schema': 2,
      'device': 'dev',
      'cursor': 0,
      'epoch': '',
      'order': <String>[],
      'blocks': [
        {
          'id': 'aaaaaaaa',
          'title': title,
          'body': '',
          'times': [
            {'start': 1000, 'end': 0, 'note': ''},
          ],
          'images': <String>[],
          'source': '',
          'links': <Map<String, dynamic>>[],
        },
      ],
    });

    final file = File('${dir.path}/board.json');
    final tmp = File('${dir.path}/board.json.tmp');
    final bak = File('${dir.path}/board.json.bak');
    final now = DateTime.now();
    await file.writeAsString(board('旧'));
    await file.setLastModified(now.subtract(const Duration(minutes: 5)));
    await tmp.writeAsString(board('新'));
    await tmp.setLastModified(now);
    await bak.writeAsString('坏数据');

    final store = await _store(dir);
    expect(store.blocks.single.title, '新');
  });

  test('未来 schema 不会被旧版本覆盖，原文件改名保留', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-future-');
    addTearDown(() => dir.delete(recursive: true));

    final file = File('${dir.path}/board.json');
    await file.writeAsString(
      jsonEncode({
        'schema': 8,
        'device': 'future',
        'blocks': <Map<String, dynamic>>[],
      }),
    );

    final store = await _store(dir);
    expect(store.blocks, isEmpty);
    expect(store.saveError, contains('更高版本'));
    expect(store.readOnly, isTrue);
    expect(
      dir.listSync().whereType<File>().any((f) => f.path.contains('.newer-8-')),
      isTrue,
    );

    await expectLater(
      store.create(
        title: '新版本后新建',
        body: '',
        times: const [BlockTime(start: 1000)],
      ),
      throwsA(isA<BoardStoreException>()),
    );
  });

  test('三份文件都读不出来时进入只读，原文件不被覆盖', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-corrupt-');
    addTearDown(() => dir.delete(recursive: true));

    final file = File('${dir.path}/board.json');
    await file.writeAsString('not json at all');
    await File('${file.path}.bak').writeAsString('broken too');

    final store = await _store(dir);
    expect(store.readOnly, isTrue);
    expect(store.blocks, isEmpty);
    expect(store.saveError, contains('损坏'));
    expect(await file.readAsString(), 'not json at all');
  });

  test('磁盘写失败会抛给调用方，并留下可重试的错误', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-fail-');
    addTearDown(() => dir.delete(recursive: true));
    final blocker = File('${dir.path}/blocker');
    await blocker.writeAsString('x');

    final store = BoardStore(file: File('${blocker.path}/board.json'));
    await store.load();
    expect(store.saveError, isNotNull);

    await expectLater(
      store.create(
        title: '写不进去',
        body: '',
        times: const [BlockTime(start: 1000)],
      ),
      throwsA(isA<BoardStoreException>()),
    );
    expect(store.saveErrorSeq, greaterThan(0));

    await blocker.delete();
    await Directory(blocker.path).create();
    await store.retrySave();
    expect(store.saveError, isNull);
  });

  test('删除已同步的公告只删本地，云端副本保留', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-tombstone-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setBinding(block.id, 'public', 'r1', 3);
    await store.setBinding(block.id, 'g1', 'r2', 2);
    await store.delete(block.id);

    expect(store.blocks, isEmpty);
    expect(store.entryOf(block.id), isNull);
    expect(store.deletingEntries, isEmpty);

    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(api.deletedRemote, isEmpty);
    expect(store.blocks, isEmpty);
  });

  test('上云：为每个群建一条云端行，取消同步会删掉那一行', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-publish-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    final block = await store.create(
      title: '上云公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );

    await engine.setSyncGroups(block.id, {'public', 'g1'});
    final entry = store.entryOf(block.id)!;
    expect(entry.groups.length, 2);
    expect(entry.uploaded, isTrue);
    expect(entry.dirty, isFalse);
    expect(api.pushedGroups.toSet(), {'public', 'g1'});
    expect(api.pushedBases, everyElement(0));

    final publicRemote = entry.remoteIdFor('public')!;
    // 取消公共群，只保留群一：公共群那条要删掉
    await engine.setSyncGroups(block.id, {'g1'});
    expect(store.entryOf(block.id)!.groups, {'g1'});
    expect(api.deletedGroups, contains('public'));
    expect(api.deletedRemote, contains(publicRemote));
    expect(cloud.entryOf(publicRemote), isNull);
  });

  test('编辑后同步到所有已绑定的群', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-edit-push-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    final block = await store.create(
      title: '初版',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await engine.setSyncGroups(block.id, {'public', 'g1'});
    final firstVersions = <String, int>{
      for (final g in ['public', 'g1'])
        g: store.entryOf(block.id)!.versionFor(g),
    };

    await store.update(
      block.id,
      title: '改版',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    expect(store.entryOf(block.id)!.dirty, isTrue);
    await engine.sync();

    expect(store.entryOf(block.id)!.dirty, isFalse);
    for (final g in ['public', 'g1']) {
      expect(
        store.entryOf(block.id)!.versionFor(g),
        greaterThan(firstVersions[g]!),
      );
    }
  });

  test('拉取只更新云端镜像，不自动改本机；接收后才进“我的”', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'r1',
          block: _b('r1', '服务器公告', 5000),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'public',
          authorId: 'other',
          author: '别人',
        ),
      ],
      rev: 3,
      epoch: 'e1',
      full: false,
      now: 100,
    );

    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(store.blocks, isEmpty);
    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.added);
    expect(item.block!.title, '服务器公告');
    expect(store.cursorFor('public'), 3);

    await engine.adopt('r1');
    expect(store.blocks.single.title, '服务器公告');
    final adopted = store.entryOf('r1')!;
    expect(adopted.uploaded, isTrue);
    expect(adopted.syncIds, {'public': 'r1'});
    expect(engine.cloudItems, isEmpty);
  });

  test('云端修改显示“改”，接收后对齐版本', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-tag-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'r1',
          block: _b('r1', '初版', 1000),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'public',
          authorId: 'other',
        ),
      ],
      rev: 1,
      epoch: 'e1',
      full: false,
      now: 100,
    );
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();
    await engine.adopt('r1');
    expect(engine.cloudItems, isEmpty);

    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'r1',
          block: _b('r1', '云端新版', 1000),
          version: 2,
          updatedAt: 200,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'public',
          authorId: 'other',
        ),
      ],
      rev: 2,
      epoch: 'e1',
      full: false,
      now: 100,
    );
    await engine.sync();
    expect(engine.cloudItems.single.tag, CloudTag.modified);
    expect(store.entryOf('r1')!.block.title, '初版');

    await engine.adopt('r1');
    expect(store.entryOf('r1')!.block.title, '云端新版');
    expect(store.entryOf('r1')!.versionFor('public'), 2);
    expect(engine.cloudItems, isEmpty);
  });

  test('云端已删除：保留本地变成本地独有，删除本地则清掉', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-removed-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'r1',
          block: _b('r1', '别人发的', 1000),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
          groupId: 'public',
          authorId: 'other',
        ),
      ],
      rev: 1,
      epoch: 'e1',
      full: false,
      now: 100,
    );
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();
    await engine.adopt('r1');

    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'r1',
          block: null,
          version: 2,
          updatedAt: 200,
          updatedBy: 'srv',
          deleted: true,
          groupId: 'public',
          authorId: 'other',
        ),
      ],
      rev: 2,
      epoch: 'e1',
      full: false,
      now: 100,
    );
    await engine.sync();
    expect(engine.cloudItems.single.tag, CloudTag.removed);

    await engine.keepLocal('r1');
    expect(store.entryOf('r1')!.uploaded, isFalse);
    expect(store.blocks.single.title, '别人发的');
    expect(engine.cloudItems, isEmpty);
  });

  test('删除：双端 / 仅云端 / 仅本地', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-delete-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);

    Future<Block> shared(String title, int start) async {
      final b = await store.create(
        title: title,
        body: '',
        times: [BlockTime(start: start)],
      );
      await engine.setSyncGroups(b.id, {'public'});
      return b;
    }

    final both = await shared('双端', 1000);
    await engine.deleteBoth(both.id);
    expect(api.deletedRemote, isNotEmpty);
    expect(store.entryOf(both.id), isNull);

    final cloudOnly = await shared('只删云端', 2000);
    await engine.deleteCloudOnly(cloudOnly.id);
    expect(store.entryOf(cloudOnly.id)!.uploaded, isFalse);
    expect(store.blocks.map((e) => e.title), contains('只删云端'));

    final localOnly = await shared('只删本地', 3000);
    await engine.deleteLocalOnly(localOnly.id);
    expect(store.entryOf(localOnly.id), isNull);
    expect(engine.cloudItems.any((e) => e.tag == CloudTag.added), isTrue);
  });

  test('本地独有公告不会自己上传', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-local-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    await store.create(
      title: '只在本机',
      body: '',
      times: const [BlockTime(start: 1000)],
    );

    final api = _FakeApi();
    await SyncEngine(store: store, api: api, cloud: cloud).sync();
    expect(api.pushedRemote, isEmpty);
    expect(store.blocks.single.title, '只在本机');
  });

  test('云端镜像跨重启保留', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-file-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final api = _FakeApi();
    api.pullData = PullData(
      items: [
        RemoteBlock(
          id: 'persist01',
          block: _b('persist01', '持久公告', 5000),
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          updatedByName: '老王',
          createdAt: 55,
          deleted: false,
          groupId: 'public',
          authorId: 'other',
          author: '别人',
        ),
      ],
      rev: 3,
      epoch: 'e',
      full: true,
      now: 100,
    );
    await SyncEngine(store: store, api: api, cloud: cloud).sync();

    final reopened = CloudStore(file: File('${dir.path}/cloud.json'));
    await reopened.load();
    expect(reopened.entryOf('persist01'), isNotNull);
    expect(reopened.entryOf('persist01')!.block!.title, '持久公告');
    expect(reopened.entryOf('persist01')!.updatedByName, '老王');
    expect(reopened.entryOf('persist01')!.createdAt, 55);
  });
}
