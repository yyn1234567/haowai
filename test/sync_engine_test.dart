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

class _RetryApi extends Api {
  _RetryApi() : super('https://test.example');

  int calls = 0;

  @override
  Future<PullData> pull({
    required String group,
    required int since,
    required String epoch,
  }) async {
    return const PullData(
      items: [],
      rev: 0,
      epoch: '',
      full: true,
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
  }) async {
    calls++;
    if (calls == 1) {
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
        block: block,
        version: version,
        updatedAt: updatedAt,
        updatedBy: updatedBy,
        deleted: false,
        groupId: groupId,
        authorId: 'yyn',
        author: '测试',
      ),
    );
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
      ],
    });
  });

  tearDown(() async {
    await accountStore.clear();
    groupStore.reset();
  });

  test('推送冲突时用服务端版本号重推，成功后清掉 dirty', () async {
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
    expect(api.calls, 2);
    expect(store.entryOf(block.id)!.dirty, isFalse);
    expect(store.entryOf(block.id)!.versionFor('public'), 2);
    expect(store.blocks.single.title, '本机');
  });

  test('别人发的公告本地不会再被推上去', () async {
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

    final api = _RetryApi();
    final engine = SyncEngine(store: store, api: api, cloud: cloud);
    await engine.sync();

    expect(api.calls, 0);
    expect(store.entryOf(block.id)!.dirty, isFalse);
  });
}
