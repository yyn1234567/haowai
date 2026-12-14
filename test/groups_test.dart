import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/groups.dart';

void main() {
  tearDown(() => groupStore.reset());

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
    expect(group.invites.single.newMember, isTrue);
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
    expect(invited.newMember, isTrue);
    expect(notFound.notFound, isTrue);
    expect(notFound.realName, '没有这个人');
  });
}
