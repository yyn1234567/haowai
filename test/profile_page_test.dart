import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/popup_flow.dart';
import 'package:haowai/popup_inbox.dart';
import 'package:haowai/profile_page.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: ProfilePage(
        api: Api('http://127.0.0.1:1'),
        currentVersion: '2.0.4',
        onCheckUpdate: () async {},
      ),
    ),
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
      'messages': [
        {
          'id': 1,
          'body': '测试同意了你的邀请',
          'group_id': 'g1',
          'group_name': '群一',
          'read': false,
        },
      ],
    });
    popupInbox.setForTest([
      const PopupItem(
        id: 'p1',
        body: '重要通知',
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

  testWidgets('消息角标包含重要弹窗未读数', (tester) async {
    await _pump(tester);

    expect(find.text('3'), findsOneWidget);

    popupInbox.applyRead('p1');
    await tester.pump();

    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
