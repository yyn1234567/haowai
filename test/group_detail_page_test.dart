import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/group_detail_page.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: const GroupDetailPage(groupId: 'public'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    groupStore.reset();
    await accountStore.signIn(
      const Account(
        memberId: 'yyn',
        username: '测试',
        initials: 'yyn',
        token: 'test-token',
      ),
    );
  });

  tearDown(() async {
    groupStore.reset();
    await accountStore.clear();
  });

  testWidgets('公共群被屏蔽后屏蔽开关默认打开且不可修改', (tester) async {
    groupStore.applyRaw({
      'public_blocked': true,
      'groups': [
        {
          'id': 'public',
          'name': '公共群组',
          'kind': 'public',
          'role': 'member',
          'visible': false,
          'members': 3,
        },
      ],
    });
    await _pump(tester);

    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, isTrue);
    expect(tile.onChanged, isNull);
    expect(tile.subtitle, isNull);
    expect(find.text('屏蔽'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('未屏蔽的公共群可以切换屏蔽开关', (tester) async {
    groupStore.applyRaw({
      'public_blocked': false,
      'groups': [
        {
          'id': 'public',
          'name': '公共群组',
          'kind': 'public',
          'role': 'member',
          'visible': true,
          'members': 3,
        },
      ],
    });
    await _pump(tester);

    final tile = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(tile.value, isFalse);
    expect(tile.onChanged, isNotNull);
    expect(tile.subtitle, isNull);
    expect(tester.takeException(), isNull);
  });
}
