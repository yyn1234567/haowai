import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/account.dart';
import 'package:haowai/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('居中窗口内的标题和指引点击区域对齐', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await accountStore.enterOffline();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1920, 820);
    await tester.pumpWidget(const HaowaiApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byIcon(Icons.account_circle_outlined), findsNothing);
    for (final width in [1920.0, 800.0, 1600.0]) {
      tester.view.physicalSize = Size(width, 820);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final title = tester.getRect(find.text('号外'));
      final hit = find.byWidgetPredicate(
        (w) =>
            w is Positioned &&
            w.width == title.width + 20 &&
            w.height == title.height + 20,
      );
      expect(tester.getCenter(hit), title.center);
    }
    await tester.tapAt(tester.getCenter(find.text('号外')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('设置'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
