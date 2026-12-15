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
      const Account(
        memberId: 'yyn',
        username: '测试',
        initials: 'yyn',
        token: 'test-token',
      ),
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

  testWidgets('没有消息时显示空状态，清除按钮仍在', (tester) async {
    groupStore.reset();
    groupStore.applyRaw({'groups': []});
    popupInbox.reset();
    await _pump(tester);

    expect(find.text('暂无消息'), findsOneWidget);
    expect(find.byTooltip('清除消息'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
