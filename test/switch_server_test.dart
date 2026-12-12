import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/board_store.dart';
import 'package:haowai/cloud_store.dart';
import 'package:haowai/model.dart';
import 'package:haowai/server_config.dart';
import 'package:haowai/sync_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

Block _block(String id, String title, int start) => Block(
  id: id,
  title: title,
  body: '',
  times: [BlockTime(start: start)],
);

RemoteBlock _remote(
  Block block, {
  int version = 1,
  int updatedAt = 1,
  bool deleted = false,
}) => RemoteBlock(
  id: block.id,
  block: deleted ? null : block,
  version: version,
  updatedAt: updatedAt,
  updatedBy: 'other',
  deleted: deleted,
);

class _FakeApi extends Api {
  _FakeApi() : super('http://old.example');

  bool healthFails = false;
  List<RemoteBlock> items = const [];
  int rev = 0;
  String epoch = '';
  bool full = true;
  int pulls = 0;
  final List<({String id, int base})> puts = [];
  void Function()? onPull;

  @override
  Future<HealthInfo> health() async {
    if (healthFails) throw ApiException('无法连接服务器');
    return const HealthInfo(now: 1);
  }

  @override
  Future<PullData> pull({required int since, required String epoch}) async {
    pulls++;
    onPull?.call();
    return PullData(
      items: items,
      rev: rev,
      epoch: this.epoch,
      full: full,
      now: 1,
    );
  }

  @override
  Future<PutOutcome> putBlock(
    Block block, {
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    puts.add((id: block.id, base: baseVersion));
    return PutOutcome(
      conflict: false,
      item: RemoteBlock(
        id: block.id,
        block: block,
        version: 1,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        deleted: false,
      ),
      version: 1,
    );
  }
}

Future<BoardStore> _store(Directory dir) async {
  final store = BoardStore(file: File('${dir.path}/board.json'));
  await store.load();
  return store;
}

Future<CloudStore> _cloud(Directory dir) async {
  final cloud = CloudStore(file: File('${dir.path}/cloud.json'));
  await cloud.load();
  return cloud;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await serverConfig.reset();
  });

  test('先在新服拉全量，成功后再落配置并补推本机独有公告', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-switch-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final a = _block('aaaa1111', 'A', 1000);
    final b = _block('bbbb2222', 'B', 2000);
    store.replaceWithRemote(_remote(a, version: 2, updatedAt: 10));
    store.replaceWithRemote(_remote(b, version: 1, updatedAt: 5));
    await store.commit(cursor: 42, epoch: 'old-epoch');

    final fake = _FakeApi()
      ..items = [_remote(a, version: 2, updatedAt: 10)]
      ..rev = 7
      ..epoch = 'new-epoch';
    fake.onPull = () {
      // 拉取成功之前不动本地游标：失败时能原地回滚。
      expect(store.cursor, 42);
      expect(store.epoch, 'old-epoch');
    };

    final engine = SyncEngine(
      store: store,
      api: fake,
      cloud: await _cloud(dir),
    );
    final result = await engine.switchServer('https://new.example');

    expect(store.cursor, 7);
    expect(store.epoch, 'new-epoch');
    expect(result.pulled, 0);
    expect(result.pushed, 1);
    expect(fake.puts, [(id: 'bbbb2222', base: 0)]);
    expect(store.entryOf('bbbb2222')!.version, 1);
    expect(serverConfig.url, 'https://new.example');
    expect(fake.baseUrl, 'https://new.example');
  });

  test('全量拉取会先清空云端镜像，已删除条目不会复活', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-full-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    cloud.putRemote(_remote(_block('cccc3333', 'C', 3000)));
    await cloud.commit();

    final fake = _FakeApi()
      ..items = [_remote(_block('aaaa1111', 'A', 1000))]
      ..rev = 5
      ..epoch = 'new-epoch'
      ..full = true;

    final engine = SyncEngine(store: store, api: fake, cloud: cloud);
    await engine.sync();

    expect(cloud.entryOf('cccc3333'), isNull);
    expect(cloud.entryOf('aaaa1111'), isNotNull);
    expect(store.cursor, 5);
  });

  test('全量拉把服务端公告放进云端页，不动本机', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-switch-pull-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    final cloud = await _cloud(dir);
    final fresh = _block('cccc3333', 'C', 3000);

    final fake = _FakeApi()
      ..items = [_remote(fresh, version: 1, updatedAt: 20)]
      ..rev = 1
      ..epoch = 'new-epoch';

    final engine = SyncEngine(store: store, api: fake, cloud: cloud);
    final result = await engine.switchServer('https://new.example');

    expect(result.pulled, 1);
    expect(store.entryOf('cccc3333'), isNull);
    expect(engine.cloudItems.single.id, 'cccc3333');
    expect(engine.cloudItems.single.tag, CloudTag.added);
    expect(fake.puts, isEmpty);
  });

  test('探活失败时本地状态和服务器地址都不变', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-switch-fail-');
    addTearDown(() => dir.delete(recursive: true));

    final store = await _store(dir);
    await store.commit(cursor: 42, epoch: 'old-epoch');

    final fake = _FakeApi()..healthFails = true;
    final engine = SyncEngine(
      store: store,
      api: fake,
      cloud: await _cloud(dir),
    );

    await expectLater(
      engine.switchServer('https://new.example'),
      throwsA(isA<ApiException>()),
    );

    expect(store.cursor, 42);
    expect(store.epoch, 'old-epoch');
    expect(fake.pulls, 0);
    expect(fake.baseUrl, 'http://old.example');
    expect(serverConfig.url, ServerConfig.defaultUrl);
  });
}
