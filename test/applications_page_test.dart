import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/applications_page.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/popup_flow.dart';
import 'package:haowai/popup_inbox.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MessagesApi extends Api {
  _MessagesApi() : super('http://fake');

  bool failDelete = false;
  bool failGroups = false;
  bool failPopups = false;
  Completer<void>? gate;

  @override
  Future<Map<String, dynamic>> groups() async {
    await gate?.future;
    if (failGroups) throw ApiException('加载失败');
    return {'groups': []};
  }

  @override
  Future<List<PopupItem>> popups({
    required String device,
    bool inbox = false,
  }) async {
    if (failPopups) throw ApiException('加载失败');
    return const [];
  }

  @override
  Future<void> clearMessages() async {}
  final removed = <String>[];

  @override
  Future<void> deleteMessage(String kind, String id) async {
    if (failDelete) throw ApiException('删除失败');
    removed.add('$kind:$id');
  }
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(theme: lightTheme, home: const ApplicationsPage()),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    popupReads.resetForTest();
    popupInbox.reset();
    groupStore.reset();
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
    groupStore.applyRaw({
      'groups': [],
      'invites': [
        {
          'group_id': 'g1',
          'group_name': '群一',
          'inviter': '水墨',
          'created_at': 100,
        },
      ],
      'incoming': [
        {
          'group_id': 'g1',
          'group_name': '群一',
          'member_id': 'nx',
          'username': '聂鑫',
          'created_at': 100,
        },
      ],
      'pending': [
        {'id': 'g2', 'name': '群二', 'kind': 'custom', 'pending': true},
      ],
      'messages': [
        {
          'id': 1,
          'body': '测试同意了你的邀请',
          'group_id': 'g1',
          'group_name': '群一',
          'created_at': 200,
          'read': false,
        },
      ],
    });
    popupInbox.setForTest([
      const PopupItem(
        id: 'p1',
        body: '重要通知正文',
        kind: 'important',
        createdAt: 500,
      ),
    ]);
  });

  tearDown(() async {
    groupStore.apiForTest = null;
    popupInbox.apiForTest = null;
    popupInbox.reset();
    popupReads.resetForTest();
    groupStore.reset();
    await accountStore.clear();
  });

  testWidgets('消息中心按重要弹窗、邀请、申请、待同意、通知排序，并可反复打开重要弹窗', (tester) async {
    await _pump(tester);

    expect(find.text('重要通知正文'), findsOneWidget);
    expect(find.text('重要'), findsOneWidget);
    expect(find.byTooltip('清除消息'), findsOneWidget);
    expect(find.byIcon(Icons.clear_all_rounded), findsOneWidget);
    expect(find.text('水墨邀请你加入群组群一'), findsOneWidget);
    expect(find.text('聂鑫 申请加入'), findsOneWidget);
    expect(find.text('待同意'), findsOneWidget);
    expect(find.text('测试同意了你的邀请'), findsOneWidget);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('重要通知正文') < top('水墨邀请你加入群组群一'), isTrue);
    expect(top('水墨邀请你加入群组群一') < top('聂鑫 申请加入'), isTrue);
    expect(top('聂鑫 申请加入') < top('待同意'), isTrue);
    expect(top('待同意') < top('测试同意了你的邀请'), isTrue);

    final unread = tester.widget<Text>(find.text('重要通知正文'));
    expect(unread.style?.fontWeight, FontWeight.w600);
    expect(popupInbox.unreadCount, 1);

    // 打开重要弹窗，关闭后仍留在消息中心且变成已读
    await tester.tap(find.text('重要通知正文'));
    await tester.pumpAndSettle();
    expect(find.text('确定'), findsOneWidget);
    expect(find.text('重要'), findsNWidgets(2));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(find.text('重要通知正文'), findsOneWidget);
    expect(popupInbox.unreadCount, 0);
    expect(popupInbox.items.single.read, isTrue);
    final read = tester.widget<Text>(find.text('重要通知正文'));
    expect(read.style?.fontWeight, FontWeight.w400);

    // 读过的行仍在，可以再次打开
    await tester.tap(find.text('重要通知正文'));
    await tester.pumpAndSettle();
    expect(find.text('确定'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('重要通知正文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final failGroups in [true, false]) {
    testWidgets('消息中心首次加载与部分失败重试，群组失败 $failGroups', (tester) async {
      groupStore.reset();
      popupInbox.reset();
      final api = _MessagesApi()
        ..gate = Completer<void>()
        ..failGroups = failGroups
        ..failPopups = !failGroups;
      groupStore.apiForTest = popupInbox.apiForTest = api;
      await tester.pumpWidget(
        MaterialApp(theme: lightTheme, home: const ApplicationsPage()),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('暂无消息'), findsNothing);
      api.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('暂无消息'), findsNothing);
      api.failGroups = api.failPopups = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('暂无消息'), findsOneWidget);
    });
  }

  testWidgets('没有消息时显示空状态，清除按钮仍在', (tester) async {
    groupStore.reset();
    groupStore.applyRaw({'groups': []});
    popupInbox.reset();
    groupStore.apiForTest = popupInbox.apiForTest = _MessagesApi();
    await _pump(tester);

    expect(find.text('暂无消息'), findsOneWidget);
    expect(find.byTooltip('清除消息'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('消息均可左滑，单条删除失败保留，重试成功仅删目标通知', (tester) async {
    await _pump(tester);
    final api = _MessagesApi()..failDelete = true;
    groupStore.apiForTest = api;
    expect(find.byType(Dismissible), findsNWidgets(5));
    final text = find.text('测试同意了你的邀请');
    await tester.drag(text, const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(find.text('删除失败'), findsOneWidget);
    expect(text, findsOneWidget);
    api.failDelete = false;
    await tester.drag(text, const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(api.removed, ['message:1']);
    expect(text, findsNothing);
    expect(find.byKey(const ValueKey('message:1')), findsNothing);
    expect(find.text('重要通知正文'), findsOneWidget);
  });

  testWidgets('最新版本可重读、清除后仍保留，单独删除后移除', (tester) async {
    groupStore.applyRaw({
      'release': {'version': '2.3.0', 'notes': '新版内容', 'created_at': 100},
      'messages': [
        {'id': 1, 'body': '普通通知', 'read': true},
      ],
    });
    await _pump(tester);
    final api = _MessagesApi();
    groupStore.apiForTest = api;
    await tester.tap(find.byTooltip('清除消息'));
    await tester.pumpAndSettle();
    expect(find.text('普通通知'), findsNothing);
    expect(find.text('重要通知正文'), findsOneWidget);
    expect(find.text('版本更新 2.3.0'), findsOneWidget);
    await tester.tap(find.text('版本更新 2.3.0'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('版本更新 2.3.0'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(api.removed, ['release:2.3.0']);
    expect(find.text('版本更新 2.3.0'), findsNothing);
    expect(find.text('重要通知正文'), findsOneWidget);
  });

  testWidgets('Windows 可用鼠标单删消息', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme.copyWith(platform: TargetPlatform.windows),
        home: const ApplicationsPage(),
      ),
    );
    await tester.pumpAndSettle();
    final api = _MessagesApi();
    groupStore.apiForTest = api;
    expect(find.byTooltip('删除'), findsNWidgets(5));
    await tester.tap(find.byTooltip('删除').last);
    await tester.pumpAndSettle();
    expect(api.removed, ['message:1']);
    expect(find.byTooltip('删除'), findsNWidgets(4));
    expect(find.text('测试同意了你的邀请'), findsNothing);
  });
}
