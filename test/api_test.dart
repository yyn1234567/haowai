import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';

void main() {
  test('连接错误识别', () {
    expect(isConnectionFailure('无法连接服务器'), isTrue);
    expect(isConnectionFailure('连接超时，请检查网络'), isTrue);
    expect(isConnectionFailure('未授权'), isFalse);
    expect(isConnectionFailure('请求失败（500）'), isFalse);
    expect(isConnectionFailure(''), isFalse);
    expect(isConnectionFailure(null), isFalse);
  });

  test('云端公告解析最新变动人、创建时间和作者', () {
    final rb = RemoteBlock.fromJson({
      'id': 'r1',
      'title': '公告',
      'times': [
        {'start': 1000, 'end': 0, 'note': ''},
      ],
      'version': 2,
      'updated_at': 200,
      'updated_by': 'nx',
      'updated_by_name': '聂鑫',
      'created_at': 100,
      'group_id': 'g1',
      'author_id': 'yyn',
      'author': '测试',
    });
    expect(rb.updatedByName, '聂鑫');
    expect(rb.createdAt, 100);
    expect(rb.author, '测试');
    expect(rb.authorId, 'yyn');
    expect(rb.version, 2);

    final old = RemoteBlock.fromJson({
      'id': 'r2',
      'title': '旧公告',
      'times': [],
      'deleted': true,
      'group_id': 'g1',
    });
    expect(old.updatedByName, '');
    expect(old.createdAt, 0);
    expect(old.deleted, isTrue);
  });

  test('弹窗解析已读状态和重要标记', () {
    final normal = PopupItem.fromJson({
      'id': 'p1',
      'body': '普通',
      'kind': 'normal',
      'created_at': 10,
    });
    expect(normal.important, isFalse);
    expect(normal.read, isFalse);
    final read = normal.markedRead();
    expect(read.read, isTrue);
    expect(read.id, 'p1');
    expect(read.body, '普通');
    expect(read.kind, 'normal');
    expect(read.createdAt, 10);
    expect(normal.read, isFalse);

    final important = PopupItem.fromJson({
      'id': 'p2',
      'body': '重要',
      'kind': 'important',
      'created_at': 20,
      'read': true,
    });
    expect(important.important, isTrue);
    expect(important.read, isTrue);
  });
}
