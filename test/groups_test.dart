import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/groups.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGroupsApi extends Api {
  _FakeGroupsApi() : super('http://fake');

  Map<String, dynamic> groupsRaw = const {};
  bool failGroups = false;
  int groupCalls = 0;
  bool failClear = false;
  int clearCalls = 0;
  final deleted = <String>[];

  @override
  Future<void> deleteMessage(String kind, String id) async {
    deleted.add('$kind:$id');
  }

  @override
  Future<Map<String, dynamic>> groups() async {
    groupCalls++;
    if (failGroups) throw ApiException('群组加载失败');
    return groupsRaw;
  }

  @override
  Future<void> clearMessages() async {
    clearCalls++;
    if (failClear) throw ApiException('清除失败');
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() => groupStore.reset());

  test('空闲刷新保持修订号，错误后即使缓存仍新鲜也立即恢复', () async {
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
    addTearDown(accountStore.clear);
    final api = _FakeGroupsApi()
      ..groupsRaw = {
        'groups': [
          {'id': 'g1', 'name': '群一'},
        ],
      };
    final store = GroupStore(api);
    await store.load();
    final initial = store.revision;
    await store.load(force: true);
    expect(store.revision, initial);
    api.failGroups = true;
    await store.load(force: true);
    expect(store.error, isNotNull);
    expect(store.nameOf('g1'), '群一');
    api.failGroups = false;
    await store.load(force: true, maxAge: const Duration(seconds: 30));
    expect(store.error, isNull);
    expect(store.revision, initial + 2);
    await store.load(force: true, maxAge: const Duration(seconds: 30));
    expect(api.groupCalls, 4);
  });

  test('本地清除后能识别同一份网络数据并刷新缓存', () async {
    final store = GroupStore(_FakeGroupsApi());
    final data = {
      'messages': [
        {'id': 1, 'body': '通知', 'read': false},
      ],
    };
    await store.applySession(data);
    await store.clearMessages();
    final cleared = GroupStore();
    await cleared.loadCache();
    expect(cleared.messages, isEmpty);
    final revision = store.revision;
    await store.applySession(data);
    expect(store.revision, revision + 1);
    final restored = GroupStore();
    await restored.loadCache();
    expect(restored.messages.single.body, '通知');
  });

  test('多个群同时通过申请时合并提示且只显示一次', () {
    const groups = [
      {'id': 'g1', 'name': '群一'},
      {'id': 'g2', 'name': '群二'},
    ];
    groupStore.applyRaw({'pending': groups});
    groupStore.applyRaw({'groups': groups});
    expect(groupStore.takeApprovalMessage(), '群一、群二 已通过你的申请');
    expect(groupStore.takeApprovalMessage(), isNull);
  });

  test('群组解析成员、待处理邀请、通知和创建上限', () {
    groupStore.applyRaw({
      'group_limit': 2,
      'owned_groups': 1,
      'groups': [
        {
          'id': 'g1',
          'name': '群一',
          'kind': 'custom',
          'role': 'owner',
          'visible': true,
          'members': 2,
          'member_list': [
            {'id': 'yyn', 'username': '测试', 'role': 'owner'},
            {'id': 'nx', 'username': '聂鑫', 'role': 'member'},
          ],
          'invites': [
            {
              'member_id': 'wzx',
              'username': '',
              'real_name': '王梓璇',
              'new_member': 1,
              'created_at': 100,
            },
          ],
        },
      ],
      'discover': [
        {'id': 'g2', 'name': '群二', 'kind': 'custom', 'invited': true},
      ],
      'invites': [
        {
          'group_id': 'g2',
          'group_name': '群二',
          'inviter': '测试',
          'created_at': 100,
        },
      ],
      'messages': [
        {
          'id': 1,
          'body': '测试（杨一诺）同意了你的邀请',
          'group_id': 'g1',
          'group_name': '群一',
          'created_at': 200,
          'read': false,
        },
      ],
    });

    expect(groupStore.canCreate, isTrue);
    final group = groupStore.groupOf('g1')!;
    expect(group.memberList.map((e) => e.username), ['测试', '聂鑫']);
    expect(group.memberList.first.isOwner, isTrue);
    expect(group.invites.single.username, '');
    expect(group.invites.single.realName, '王梓璇');
    expect(group.memberNames, ['测试', '聂鑫']);
    expect(groupStore.discover.single.invited, isTrue);
    expect(groupStore.invites.single.inviter, '测试');
    expect(groupStore.messages.single.body, '测试（杨一诺）同意了你的邀请');
    expect(groupStore.messageCount, 2);
  });

  test('批量邀请结果解析三种状态', () {
    final exists = InviteResult.fromJson({
      'name': '杨一诺',
      'status': 'exists',
      'member_id': 'yyn',
      'real_name': '杨一诺',
      'username': 'yyn123',
    });
    final invited = InviteResult.fromJson({
      'name': '聂鑫',
      'status': 'invited',
      'member_id': 'nx',
      'real_name': '聂鑫',
      'username': '',
      'new_member': 1,
    });
    final notFound = InviteResult.fromJson({
      'name': '没有这个人',
      'status': 'not_found',
      'real_name': '没有这个人',
    });
    expect(exists.exists, isTrue);
    expect(exists.memberId, 'yyn');
    expect(invited.invited, isTrue);
    expect(notFound.notFound, isTrue);
    expect(notFound.realName, '没有这个人');
  });

  test('public_blocked 随群组数据解析、写入缓存并在重置时清空', () async {
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
    addTearDown(accountStore.clear);
    final api = _FakeGroupsApi()
      ..groupsRaw = {'groups': [], 'public_blocked': true};
    final store = GroupStore(api);
    await store.load(force: true);
    expect(store.publicBlocked, isTrue);

    final cached = GroupStore();
    await cached.loadCache();
    expect(cached.publicBlocked, isTrue);

    store.reset();
    expect(store.publicBlocked, isFalse);
  });

  test('清除消息只清通知，保留邀请、申请和待同意', () async {
    final api = _FakeGroupsApi();
    final store = GroupStore(api);
    store.applyRaw({
      'groups': [],
      'invites': [
        {
          'group_id': 'g1',
          'group_name': '群一',
          'inviter': '测试',
          'created_at': 100,
        },
      ],
      'incoming': [
        {
          'group_id': 'g1',
          'group_name': '群一',
          'member_id': 'nx',
          'username': '聂鑫',
        },
      ],
      'pending': [
        {'id': 'g2', 'name': '群二', 'kind': 'custom', 'pending': true},
      ],
      'messages': [
        {'id': 1, 'body': '测试同意了你的邀请', 'read': false},
        {'id': 2, 'body': '测试拒绝了你的邀请', 'read': false},
      ],
    });
    expect(store.messages, hasLength(2));
    expect(store.messageCount, 4);

    await store.clearMessages();

    expect(api.clearCalls, 1);
    expect(store.messages, isEmpty);
    expect(store.invites, hasLength(1));
    expect(store.incoming, hasLength(1));
    expect(store.pending, hasLength(1));
    expect(store.messageCount, 2);
  });

  test('清除消息失败时保留本地通知', () async {
    final api = _FakeGroupsApi()..failClear = true;
    final store = GroupStore(api);
    store.applyRaw({
      'groups': [],
      'messages': [
        {'id': 1, 'body': '测试同意了你的邀请', 'read': false},
      ],
    });

    await expectLater(store.clearMessages(), throwsA(isA<ApiException>()));
    expect(store.messages, hasLength(1));
  });

  test('逐条移除待处理项不改变群组关系，缓存更新且新版本可替换旧版本', () async {
    final api = _FakeGroupsApi();
    final store = GroupStore(api);
    store.applyRaw({
      'groups': [
        {'id': 'mine', 'name': '群一'},
      ],
      'discover': [
        {'id': 'other', 'name': '群二', 'invited': true},
      ],
      'invites': [
        {'group_id': 'other', 'created_at': 8},
      ],
      'incoming': [
        {'group_id': 'mine', 'member_id': 'a', 'created_at': 10},
        {'group_id': 'mine', 'member_id': 'b', 'created_at': 11},
      ],
      'pending': [
        {'id': 'third', 'pending': true},
      ],
      'release': {'version': '2.2.2', 'notes': '上一版'},
    });
    expect(store.messageCount, 3);
    await store.deleteInvite(store.invites.single);
    await store.deleteIncoming(store.incoming.first);
    await store.deletePending(store.pending.single);
    expect(store.groups.single.id, 'mine');
    expect(store.discover.single.invited, isTrue);
    expect(store.messageCount, 1);
    final restored = GroupStore(api);
    await restored.loadCache();
    expect(restored.incoming.single.memberId, 'b');
    expect(restored.pending, isEmpty);
    expect(restored.invites, isEmpty);
    expect(restored.release?.version, '2.2.2');
    restored.applyRaw({
      'release': {'version': '2.3.0', 'notes': '新版本'},
    });
    expect(restored.release?.version, '2.3.0');
    await restored.deleteRelease('2.2.2');
    expect(restored.release?.version, '2.3.0');
  });
}
