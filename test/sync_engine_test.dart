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

class _ConflictApi extends Api {
  _ConflictApi() : super('https://test.example');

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
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
    bool allowOthers = true,
  }) async {
    return PutOutcome(
      conflict: true,
      item: RemoteBlock(
        id: block.id,
        block: Block(
          id: block.id,
          title: '云端改过',
          body: '',
          times: const [BlockTime(start: 1000)],
        ),
        version: baseVersion + 1,
        updatedAt: updatedAt + 1,
        updatedBy: 'other',
        deleted: false,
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

  test('推送冲突会报错，而不是当成已同步', () async {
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
    store.markUploaded(block.id, 1);
    await store.setGroup(block.id, 'public');
    await store.update(
      block.id,
      title: '本机改',
      body: '',
      times: const [BlockTime(start: 1000)],
    );
    expect(store.entryOf(block.id)!.dirty, isTrue);

    final engine = SyncEngine(store: store, api: _ConflictApi(), cloud: cloud);
    await engine.sync();

    expect(engine.error, contains('冲突'));
    expect(store.entryOf(block.id)!.dirty, isTrue);
  });
}
