import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/popup_flow.dart';
import 'package:haowai/popup_inbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePopupApi extends Api {
  _FakePopupApi() : super('http://fake');

  List<PopupItem> items = const [];
  bool failPopups = false;
  bool failRead = false;
  bool failDelete = false;

  @override
  Future<void> deleteMessage(String kind, String id) async {
    if (failDelete) throw ApiException('删除失败');
    items = items.where((p) => p.id != id).toList();
  }

  int popupCalls = 0;
  bool? inboxFlag;
  String? deviceUsed;
  final List<String> readIds = [];

  @override
  Future<List<PopupItem>> popups({
    required String device,
    bool inbox = false,
  }) async {
    popupCalls++;
    inboxFlag = inbox;
    deviceUsed = device;
    if (failPopups) throw ApiException('无法连接服务器');
    return items;
  }

  @override
  Future<void> markPopupRead(String id, {required String device}) async {
    readIds.add(id);
    if (failRead) throw ApiException('无法连接服务器');
  }
}

PopupItem _popup(
  String id,
  int createdAt, {
  String kind = 'important',
  bool read = false,
  String body = '正文',
}) =>
    PopupItem(id: id, body: body, kind: kind, createdAt: createdAt, read: read);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    popupReads.resetForTest();
    popupInbox.reset();
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
  });

  tearDown(() async {
    popupInbox.reset();
    popupReads.resetForTest();
    await accountStore.clear();
  });

  test('弹窗内容相同不重复通知，修改正文或已读状态仍通知', () async {
    final api = _FakePopupApi();
    final inbox = PopupInbox(api, () => 'device-1');
    var changes = 0;
    inbox.addListener(() => changes++);
    for (final item in [
      _popup('p', 1),
      _popup('p', 1),
      _popup('p', 1, body: '新'),
      _popup('p', 1, body: '新', read: true),
    ]) {
      api.items = [item];
      await inbox.load(force: true);
    }
    expect(changes, 3);
    expect(inbox.unreadCount, 0);
  });

  test('只保留重要弹窗，按创建时间倒序，读取已读状态', () async {
    final api = _FakePopupApi()
      ..items = [
        _popup('p-normal', 50, kind: 'normal', body: '普通'),
        _popup('p-old', 100, body: '早'),
        _popup('p-new', 300, body: '晚'),
        _popup('p-mid', 200, body: '中'),
      ];
    final inbox = PopupInbox(api, () => 'device-1');

    await inbox.load(force: true);

    expect(api.inboxFlag, isTrue);
    expect(api.deviceUsed, 'device-1');
    expect(inbox.items.map((e) => e.id), ['p-new', 'p-mid', 'p-old']);
    expect(inbox.unreadCount, 3);
    expect(inbox.loaded, isTrue);

    // 已加载后不重复请求，force 才重新拉取
    await inbox.load();
    expect(api.popupCalls, 1);
    await inbox.load(force: true);
    expect(api.popupCalls, 2);
  });

  test('本地已读记录会反映到弹窗列表', () async {
    SharedPreferences.setMockInitialValues({
      'popup_read_v1': ['p-read'],
    });
    final api = _FakePopupApi()
      ..items = [_popup('p-read', 100), _popup('p-unread', 200)];
    final inbox = PopupInbox(api, () => 'device-1');

    await inbox.load(force: true);

    expect(inbox.items.firstWhere((e) => e.id == 'p-read').read, isTrue);
    expect(inbox.items.firstWhere((e) => e.id == 'p-unread').read, isFalse);
    expect(inbox.unreadCount, 1);
  });

  test('加载失败保留旧值', () async {
    final api = _FakePopupApi()..failPopups = true;
    final failing = PopupInbox(api, () => 'device-1');
    failing.setForTest([_popup('p1', 100)]);

    await failing.load(force: true);
    expect(failing.items.single.id, 'p1');
    expect(failing.loaded, isTrue);
  });

  test('离线时不请求并清掉旧列表', () async {
    final api = _FakePopupApi()..items = [_popup('p1', 100)];
    final inbox = PopupInbox(api, () => 'device-1');
    inbox.setForTest([_popup('p1', 100)]);

    await accountStore.enterOffline();
    await inbox.load(force: true);

    expect(api.popupCalls, 0);
    expect(inbox.items, isEmpty);
    expect(inbox.unreadCount, 0);
  });

  test('applyRead 本地标记已读并通知', () async {
    final inbox = PopupInbox(_FakePopupApi(), () => 'device-1');
    inbox.setForTest([_popup('p1', 200), _popup('p2', 100)]);
    var notified = 0;
    inbox.addListener(() => notified++);

    inbox.applyRead('p1');
    expect(inbox.items.first.read, isTrue);
    expect(inbox.unreadCount, 1);
    expect(notified, 1);

    inbox.applyRead('p1');
    inbox.applyRead('missing');
    expect(notified, 1);
  });

  test('recordPopupRead 标记本地并上报，成功后确认', () async {
    final api = _FakePopupApi();
    final item = _popup('p1', 100);
    popupInbox.setForTest([item]);

    await recordPopupRead(item, api: api, device: 'device-1');

    expect(popupReads.isRead('p1'), isTrue);
    expect(popupReads.isAcked('p1'), isTrue);
    expect(popupInbox.items.single.read, isTrue);
    expect(popupInbox.unreadCount, 0);
    expect(api.readIds, ['p1']);
  });

  test('recordPopupRead 上报失败静默，之后补报且不重复上报', () async {
    final api = _FakePopupApi()..failRead = true;
    final item = _popup('p1', 100);
    popupInbox.setForTest([item]);

    await recordPopupRead(item, api: api, device: 'device-1');
    expect(popupReads.isRead('p1'), isTrue);
    expect(popupReads.isAcked('p1'), isFalse);
    expect(popupInbox.items.single.read, isTrue);

    api.failRead = false;
    await popupReads.flush(api, 'device-1');
    expect(popupReads.isAcked('p1'), isTrue);
    expect(api.readIds, ['p1', 'p1']);

    await recordPopupRead(item, api: api, device: 'device-1');
    expect(api.readIds, ['p1', 'p1']);
  });

  test('多端收藏的普通弹窗与重要弹窗共存，单删后刷新不恢复', () async {
    final api = _FakePopupApi()
      ..items = [
        _popup('p-normal', 50, kind: 'normal'),
        PopupItem.fromJson({
          'id': 'p-saved',
          'kind': 'normal',
          'saved': true,
          'read': true,
          'body': '收藏内容',
          'created_at': 200,
        }),
        _popup('p-important', 100),
      ];
    final inbox = PopupInbox(api, () => 'device-2');
    await inbox.load();
    expect(inbox.items.map((p) => p.id), ['p-saved', 'p-important']);
    expect(inbox.items.first.saved, isTrue);
    expect(inbox.unreadCount, 1);
    api.failDelete = true;
    await expectLater(
      inbox.delete(inbox.items.first),
      throwsA(isA<ApiException>()),
    );
    expect(inbox.items, hasLength(2));
    api.failDelete = false;
    await inbox.delete(inbox.items.first);
    expect(inbox.items.single.id, 'p-important');
    await inbox.load(force: true);
    expect(inbox.items.single.id, 'p-important');
  });
}
