import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/about_page.dart';
import 'package:haowai/account.dart';
import 'package:haowai/api.dart';
import 'package:haowai/server_page.dart';
import 'package:haowai/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: AboutPage(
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
    await accountStore.clear();
  });

  testWidgets('关于页在版本号之后、检查更新之前提供修改端口入口', (tester) async {
    await _pump(tester);

    expect(find.text('v2.0.4'), findsOneWidget);
    expect(find.text('修改端口'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('更新日志'), findsOneWidget);

    final versionY = tester.getTopLeft(find.text('v2.0.4')).dy;
    final serverY = tester.getTopLeft(find.text('修改端口')).dy;
    final checkY = tester.getTopLeft(find.text('检查更新')).dy;
    expect(versionY < serverY, isTrue);
    expect(serverY < checkY, isTrue);

    await tester.tap(find.text('修改端口'));
    await tester.pumpAndSettle();

    expect(find.byType(ServerPage), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('离线时仍显示修改端口，不显示检查更新', (tester) async {
    await accountStore.enterOffline();
    await _pump(tester);

    expect(find.text('修改端口'), findsOneWidget);
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('github仓库'), findsNothing);
    expect(find.text('更新日志'), findsOneWidget);

    await tester.tap(find.text('修改端口'));
    await tester.pumpAndSettle();
    expect(find.byType(ServerPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
