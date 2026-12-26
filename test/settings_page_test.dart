import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/default_actions.dart';
import 'package:haowai/settings_page.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester, {double width = 360}) async {
  tester.view.physicalSize = Size(width, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: SettingsPage(
        api: Api('http://127.0.0.1:1'),
        currentVersion: '1.5.0',
        onCheckUpdate: () async {},
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('haowai/native'), (
          call,
        ) async {
          if (call.method == 'calendarPermission') return false;
          return null;
        });
    await accountStore.signIn(
      const Account(memberId: 'yyn', username: '测试', token: 'test-token'),
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('haowai/native'), null);
    await accountStore.clear();
  });

  testWidgets('设置页分成显示、默认行为、权限、数据和关于', (tester) async {
    await _pump(tester);
    expect(find.text('显示'), findsOneWidget);
    expect(find.text('配对电脑'), findsOneWidget);
    expect(find.text('默认行为'), findsOneWidget);
    expect(find.text('权限'), findsOneWidget);
    expect(find.text('同步'), findsNothing);
    expect(find.text('数据'), findsOneWidget);
    expect(find.text('调试'), findsNothing);

    expect(find.text('正文显示'), findsOneWidget);
    expect(find.text('深色模式'), findsOneWidget);
    expect(find.text('接收普通弹窗'), findsOneWidget);
    expect(find.text('删除操作'), findsNothing);
    expect(find.text('覆盖操作'), findsOneWidget);
    expect(find.text('每次询问'), findsWidgets);
    expect(find.text('提醒默认值'), findsNothing);
    expect(find.text('接收公告'), findsNothing);
    expect(find.text('自动'), findsNothing);
    expect(find.text('日历提醒'), findsOneWidget);
    expect(find.text('导入公告'), findsOneWidget);
    expect(find.text('导出公告'), findsOneWidget);
    expect(find.text('修改端口'), findsNothing);
    expect(find.text('运行日志'), findsNothing);
    expect(find.text('清除缓存'), findsNothing);
    expect(find.text('服务器地址'), findsNothing);
    await tester.scrollUntilVisible(find.text('关于'), 100);
    expect(find.text('关于'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 配对和托盘分栏', (tester) async {
    await _pump(tester, width: 900);
    final labels = ['显示', '操作', '配对手机', '默认行为', '关闭时最小化到托盘', '覆盖操作', '通知提醒'];
    final positions = labels
        .map((text) => tester.getCenter(find.text(text)).dy)
        .toList();
    expect(positions, orderedEquals([...positions]..sort()));
    await accountStore.enterOffline();
    await tester.pumpAndSettle();
    expect(find.text('操作'), findsNothing);
    expect(find.text('关闭时最小化到托盘'), findsOneWidget);
    expect(find.text('覆盖操作'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  testWidgets('覆盖操作可以设成固定落点', (tester) async {
    addTearDown(() => defaultActions.setOverwrite(EditTarget.ask));
    await _pump(tester);
    await tester.tap(find.text('覆盖操作'));
    await tester.pumpAndSettle();
    expect(find.text('同步修改'), findsOneWidget);
    expect(find.text('仅修改云端'), findsOneWidget);
    expect(find.text('仅修改本地'), findsOneWidget);
    await tester.tap(find.text('仅修改本地'));
    await tester.pumpAndSettle();
    expect(defaultActions.overwriteAction, EditTarget.local);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点正文显示弹出选项', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('正文显示'));
    await tester.pumpAndSettle();
    expect(find.text('自动折叠'), findsWidgets);
    expect(find.text('不显示'), findsOneWidget);
    expect(find.text('手动设置'), findsOneWidget);
    expect(find.text('全部展开'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏下导入导出不溢出', (tester) async {
    await _pump(tester, width: 320);
    expect(find.text('导入公告'), findsOneWidget);
    expect(find.text('导出公告'), findsOneWidget);
    expect(find.text('日历提醒'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('离线设置不显示默认行为，日历权限显示去开启', (tester) async {
    await accountStore.enterOffline();
    await _pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('默认行为'), findsNothing);
    expect(find.text('删除操作'), findsNothing);
    expect(find.text('覆盖操作'), findsNothing);
    expect(find.text('接收普通弹窗'), findsNothing);
    expect(find.text('去开启'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
