import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/board_store.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/model.dart';
import 'package:haowai/cloud_store.dart';
import 'package:haowai/sync_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class _FakeApi extends Api {
  _FakeApi() : super('http://fake');

  PullData? pullData;
  final List<String> deleted = [];
  final List<int> deleteBases = [];
  final List<String> pushed = [];
  PutOutcome Function(Block block, int baseVersion)? onPut;
  DeleteOutcome Function(String id, int baseVersion)? onDelete;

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
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
    bool allowOthers = true,
  }) async {
    pushed.add(block.id);
    final handler = onPut;
    if (handler != null) return handler(block, baseVersion);
    return PutOutcome(
      conflict: false,
      item: RemoteBlock(
        id: block.id,
        block: block,
        version: baseVersion + 1,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        deleted: false,
      ),
      version: baseVersion + 1,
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
    deleted.add(id);
    deleteBases.add(baseVersion);
    final handler = onDelete;
    if (handler != null) return handler(id, baseVersion);
    return DeleteOutcome(conflict: false, version: baseVersion + 1);
  }
}

Future<CloudStore> _cloud(Directory dir) async {
  final c = CloudStore(file: File('${dir.path}/cloud.json'));
  await c.load();
  return c;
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

    await again.delete(later.id);
    await again.flush();
    final third = await _store(dir);
    expect(third.blocks.map((e) => e.title), ['早']);
  });

  test('1.5 的旧 prefs 不再恢复公告，加载后会被清掉', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-migrate-');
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
          'version': 0,
          'uploaded': false,
          'dirty': false,
          'updatedAt': 0,
          'updatedBy': '',
          'deleted': false,
          'detached': false,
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
        'schema': 6,
        'device': 'future',
        'blocks': <Map<String, dynamic>>[],
      }),
    );

    final store = await _store(dir);
    expect(store.blocks, isEmpty);
    expect(store.saveError, contains('更高版本'));
    expect(store.readOnly, isTrue);
    expect(
      dir.listSync().whereType<File>().any((f) => f.path.contains('.newer-6-')),
      isTrue,
    );

    // 只读模式：不允许创建新数据，避免把可恢复的现场写坏。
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

    // 排除故障后可以重试，错误状态会清掉。
    await blocker.delete();
    await Directory(blocker.path).create();
    await store.retrySave();
    expect(store.saveError, isNull);
  });

  test('删除已上传的公告会留本机墓碑，同步后两端都删掉', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-tombstone-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '共享公告',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setGroup(block.id, 'public');
    store.markUploaded(block.id, 3);
    await store.delete(block.id);

    expect(store.blocks, isEmpty);
    expect(store.entryOf(block.id)!.deleted, isTrue);

    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(api.deleted, [block.id]);
    expect(store.entryOf(block.id), isNull);
  });

  test('上传遇到服务器同 id 不同内容：返回 serverNewer，不动本地', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-upload-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '本地版本',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final api = _FakeApi();
    await store.setGroup(block.id, 'public');
    api.onPut = (b, base) => PutOutcome(
      conflict: true,
      item: RemoteBlock(
        id: b.id,
        block: _b(b.id, '服务器版本', 1000),
        version: 2,
        updatedAt: 999,
        updatedBy: 'srv',
        deleted: false,
      ),
    );

    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    final result = await engine.upload(block.id);

    expect(result.status, UploadStatus.serverNewer);
    expect(store.entryOf(block.id)!.block.title, '本地版本');
    expect(store.isUploaded(block.id), isFalse);

    // 用户选择“保留本地并覆盖”后才写服务器。
    api.onPut = (b, base) => PutOutcome(
      conflict: false,
      version: base + 1,
      item: RemoteBlock(
        id: b.id,
        block: b,
        version: base + 1,
        updatedAt: 1000,
        updatedBy: 'dev',
        deleted: false,
      ),
    );
    final again = await engine.keepLocalUpload(block.id, result.server!);
    expect(again.status, UploadStatus.uploaded);
    expect(store.isUploaded(block.id), isTrue);
    expect(store.entryOf(block.id)!.dirty, isFalse);
  });

  test('编辑期间公告被改过时保存会被拒绝', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-conflict-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final local = await store.create(
      title: '本地',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final seen = store.entryOf(local.id)!.updatedAt;

    await store.update(
      local.id,
      title: '别处先改',
      body: '',
      times: const [BlockTime(start: 1000)],
    );

    await expectLater(
      store.update(
        local.id,
        expectedUpdatedAt: seen,
        title: '我的',
        body: '',
        times: const [BlockTime(start: 1000)],
      ),
      throwsA(isA<BoardConflictException>()),
    );
    expect(store.entryOf(local.id)!.block.title, '别处先改');
  });

  test('拉取只更新云端镜像，不自动改本机；加入后才进“我的”', () async {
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
    expect(engine.cloudItems.single.tag, CloudTag.added);
    expect(engine.cloudItems.single.block!.title, '服务器公告');
    expect(store.cursorFor('public'), 3);

    await engine.adopt('r1');
    expect(store.blocks.single.title, '服务器公告');
    expect(store.isUploaded('r1'), isTrue);
    expect(engine.cloudItems, isEmpty);
  });

  test('云端修改和冲突分得清', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-tag-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '初版',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    store.markUploaded(block.id, 1);
    cloud.putRemote(
      RemoteBlock(
        id: block.id,
        block: _b(block.id, '初版', 1000),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
      ),
    );

    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    expect(engine.cloudItems, isEmpty);

    // 只有云端变了：算“改”
    cloud.putRemote(
      RemoteBlock(
        id: block.id,
        block: _b(block.id, '云端新', 1000),
        version: 2,
        updatedAt: 200,
        updatedBy: 'srv',
        deleted: false,
      ),
    );
    expect(engine.cloudItems.single.tag, CloudTag.modified);

    // 本机也改了：升级成“冲突”
    await store.update(
      block.id,
      title: '本机新',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    expect(engine.cloudItems.single.tag, CloudTag.conflict);

    // 用云端：本机改动留一份冲突副本
    await engine.useCloud(block.id);
    expect(store.entryOf(block.id)!.block.title, '云端新');
    expect(store.conflicts.single.block.title, '本机新');
    expect(engine.cloudItems, isEmpty);
  });

  test('改：覆盖我的 / 另存为新公告', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-keep-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '我的旧版',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    store.markUploaded(block.id, 1);
    cloud.putRemote(
      RemoteBlock(
        id: block.id,
        block: _b(block.id, '云端新版', 2000),
        version: 2,
        updatedAt: 300,
        updatedBy: 'srv',
        deleted: false,
      ),
    );

    final engine = SyncEngine(store: store, api: _FakeApi(), cloud: cloud);
    expect(engine.cloudItems.single.tag, CloudTag.modified);

    await engine.adoptKeepMine(block.id);

    final titles = store.blocks.map((e) => e.title).toList();
    expect(titles, containsAll(['云端新版', '我的旧版']));
    expect(store.entryOf(block.id)!.block.title, '云端新版');
    expect(engine.cloudItems, isEmpty);
  });

  test('仅将修改应用于本地：本机换新公告，云端旧内容进云端页', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-local-only-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '旧内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    store.markUploaded(block.id, 1);
    cloud.putRemote(
      RemoteBlock(
        id: block.id,
        block: _b(block.id, '旧内容', 1000),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
      ),
    );

    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await store.update(
      block.id,
      title: '改过的内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await engine.editLocalOnly(block.id);

    expect(store.entryOf(block.id), isNull);
    expect(store.blocks.single.title, '改过的内容');
    expect(store.blocks.single.id, isNot(block.id));
    expect(api.pushed, isEmpty);

    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.added);
    expect(item.block!.title, '旧内容');
  });

  test('仅将修改应用于云端：云端换新内容，本机保留旧内容', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-cloud-only-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final block = await store.create(
      title: '旧内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    await store.setGroup(block.id, 'public');
    store.markUploaded(block.id, 1);
    cloud.putRemote(
      RemoteBlock(
        id: block.id,
        block: _b(block.id, '旧内容', 1000),
        version: 1,
        updatedAt: 100,
        updatedBy: 'srv',
        deleted: false,
      ),
    );

    final api = _FakeApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    final before = store.entryOf(block.id)!.block;
    await store.update(
      block.id,
      title: '新内容',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final result = await engine.editCloudOnly(block.id, before);

    expect(result.status, UploadStatus.uploaded);
    expect(api.pushed, [block.id]);
    expect(store.entryOf(block.id), isNull);
    expect(store.blocks.single.title, '旧内容');

    final item = engine.cloudItems.single;
    expect(item.tag, CloudTag.added);
    expect(item.block!.title, '新内容');
  });

  test('云端已删除：保留本地变成本地独有，删除本地则清掉', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-removed-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final keep = await store.create(
      title: '留着',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    final drop = await store.create(
      title: '删掉',
      body: '',
      times: const [BlockTime(start: 2000)],
    );
    store.markUploaded(keep.id, 1);
    store.markUploaded(drop.id, 1);
    for (final id in [keep.id, drop.id]) {
      cloud.putRemote(
        RemoteBlock(
          id: id,
          block: null,
          version: 2,
          updatedAt: 999,
          updatedBy: 'srv',
          deleted: true,
        ),
      );
    }

    final engine = SyncEngine(store: store, api: _FakeApi(), cloud: cloud);
    expect(engine.cloudItems.length, 2);
    expect(engine.cloudItems.first.tag, CloudTag.removed);

    await engine.keepLocal(keep.id);
    expect(engine.cloudItems.single.id, drop.id);
    expect(store.entryOf(keep.id)!.detached, isTrue);
    expect(store.entryOf(keep.id)!.uploaded, isFalse);
    expect(store.entryOf(keep.id)!.version, 0);

    await engine.removeLocal(drop.id);
    expect(store.entryOf(drop.id), isNull);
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
      await store.setGroup(b.id, 'public');
      store.markUploaded(b.id, 1);
      cloud.putRemote(
        RemoteBlock(
          id: b.id,
          block: b,
          version: 1,
          updatedAt: 100,
          updatedBy: 'srv',
          deleted: false,
        ),
      );
      return b;
    }

    final both = await shared('双端', 1000);
    await engine.deleteBoth(both.id);
    expect(api.deleted, contains(both.id));
    expect(store.entryOf(both.id), isNull);
    expect(cloud.entryOf(both.id), isNull);

    final cloudOnly = await shared('只删云端', 2000);
    await engine.deleteCloudOnly(cloudOnly.id);
    expect(api.deleted, contains(cloudOnly.id));
    expect(store.entryOf(cloudOnly.id)!.detached, isTrue);
    expect(cloud.entryOf(cloudOnly.id), isNull);
    expect(store.blocks.map((e) => e.title), contains('只删云端'));

    final localOnly = await shared('只删本地', 3000);
    await engine.deleteLocalOnly(localOnly.id);
    expect(store.entryOf(localOnly.id), isNull);
    expect(cloud.entryOf(localOnly.id), isNotNull);
    expect(engine.cloudItems.single.id, localOnly.id);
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
    expect(api.pushed, isEmpty);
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
          deleted: false,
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
  });
}
