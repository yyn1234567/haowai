import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/popup_flow.dart';
import 'package:haowai/popup_inbox.dart';
import 'package:haowai/popup_settings.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePopupApi extends Api {
  _FakePopupApi() : super('http://fake');

  List<PopupItem> items = const [];
  final List<String> readIds = [];
  final List<String> savedIds = [];
  bool failSave = false;

  @override
  Future<void> savePopup(String id, {required String device}) async {
    if (failSave) throw ApiException('收藏失败');
    savedIds.add(id);
  }

  @override
  Future<List<PopupItem>> popups({
    required String device,
    bool inbox = false,
  }) async => items;

  @override
  Future<void> markPopupRead(String id, {required String device}) async {
    readIds.add(id);
  }
}

PopupItem _popup(
  String id,
  String body,
  int createdAt, {
  String kind = 'important',
}) => PopupItem(id: id, body: body, kind: kind, createdAt: createdAt);

Future<void> _openPending(WidgetTester tester, _FakePopupApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () =>
                  PopupFlow(api: api, device: 'device-1').showPending(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    popupReads.resetForTest();
    popupInbox.reset();
    await popupSettings.setShowNormal(true);
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
  });

  tearDown(() async {
    await popupSettings.setShowNormal(true);
    popupInbox.reset();
    popupReads.resetForTest();
    await accountStore.clear();
  });

  testWidgets('重要弹窗优先，带重要徽标且点外部不关闭，关闭后记录已读', (tester) async {
    final api = _FakePopupApi()
      ..items = [
        _popup('p-normal1', '普通一', 100, kind: 'normal'),
        _popup('p-important', '重要内容', 200),
        _popup('p-normal2', '普通二', 300, kind: 'normal'),
      ];
    popupInbox.setForTest([api.items[1]]);

    await _openPending(tester, api);

    expect(find.text('重要内容'), findsOneWidget);
    expect(find.text('重要'), findsOneWidget);
    expect(find.text('普通一'), findsNothing);
    expect(find.text('普通二'), findsNothing);

    // 重要弹窗不能点外部关闭
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.text('重要内容'), findsOneWidget);

    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('普通一'), findsOneWidget);
    expect(find.text('重要'), findsNothing);

    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('普通二'), findsOneWidget);

    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(api.readIds, ['p-important', 'p-normal1', 'p-normal2']);
    expect(popupReads.isRead('p-important'), isTrue);
    expect(popupReads.isRead('p-normal1'), isTrue);
    expect(popupReads.isRead('p-normal2'), isTrue);
    expect(popupReads.isAcked('p-important'), isTrue);
    expect(popupInbox.items.single.read, isTrue);
    expect(popupInbox.unreadCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭普通弹窗开关后普通弹窗不弹出，重要弹窗仍显示', (tester) async {
    await popupSettings.setShowNormal(false);
    final api = _FakePopupApi()
      ..items = [_popup('p-normal', '普通一', 100, kind: 'normal')];

    await _openPending(tester, api);

    expect(find.text('普通一'), findsNothing);
    expect(api.readIds, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通弹窗可以点外部关闭', (tester) async {
    final api = _FakePopupApi()
      ..items = [_popup('p-normal', '普通一', 100, kind: 'normal')];

    await _openPending(tester, api);
    expect(find.text('普通一'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text('普通一'), findsNothing);
    expect(popupReads.isRead('p-normal'), isTrue);
    expect(api.readIds, ['p-normal']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通弹窗可重试收藏，收藏后进入消息，不重复提交', (tester) async {
    final api = _FakePopupApi()
      ..items = [_popup('p', '普通公告', 200, kind: 'normal')]
      ..failSave = true;
    await _openPending(tester, api);
    expect(popupInbox.items, isEmpty);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('收藏失败'), findsOneWidget);
    expect(popupInbox.items, isEmpty);
    api.failSave = false;
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);
    expect(find.text('收藏失败'), findsNothing);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(api.savedIds, ['p']);
    expect(api.readIds, isEmpty);
    expect(popupInbox.items.single.saved, isTrue);
    expect(popupInbox.items.single.important, isFalse);
    expect(popupInbox.items.single.read, isTrue);
  });
}
