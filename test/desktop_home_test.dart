import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/desktop_home.dart';
import 'package:haowai/theme.dart';

Widget _app() => MaterialApp(
  theme: lightTheme,
  home: Scaffold(
    body: DesktopHomeLayout(
      leftTitle: '我的',
      rightTitle: '云端',
      rightCount: 12,
      left: const ColoredBox(key: ValueKey('left-content'), color: Colors.red),
      right: const ColoredBox(
        key: ValueKey('right-content'),
        color: Colors.blue,
      ),
    ),
  ),
);

void main() {
  testWidgets('桌面分栏可拖动并保留最小内容宽度', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    final initial = tester.getSize(
      find.byKey(const ValueKey('desktop-left-pane')),
    );
    expect(initial.width, closeTo((1000 - 9) * 0.47, 1));

    await tester.tap(find.byKey(const ValueKey('desktop-split-divider')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final keyboardAdjusted = tester.getSize(
      find.byKey(const ValueKey('desktop-left-pane')),
    );
    expect(keyboardAdjusted.width, greaterThan(initial.width));

    await tester.drag(
      find.byKey(const ValueKey('desktop-split-divider')),
      const Offset(100, 0),
    );
    await tester.pumpAndSettle();
    final dragged = tester.getSize(
      find.byKey(const ValueKey('desktop-left-pane')),
    );
    expect(dragged.width, greaterThan(initial.width + 60));

    await tester.drag(
      find.byKey(const ValueKey('desktop-split-divider')),
      const Offset(-1000, 0),
    );
    await tester.pumpAndSettle();
    final constrained = tester.getSize(
      find.byKey(const ValueKey('desktop-left-pane')),
    );
    expect(constrained.width, greaterThanOrEqualTo(320));
    expect(find.text('12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄布局下两栏等宽并隐藏拖动能力', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 700);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    final left = tester.getSize(
      find.byKey(const ValueKey('desktop-left-pane')),
    );
    final divider = tester.widget<GestureDetector>(
      find.byKey(const ValueKey('desktop-split-divider')),
    );
    expect(left.width, closeTo((600 - 9) / 2, 1));
    expect(divider.onHorizontalDragUpdate, isNull);
    expect(tester.takeException(), isNull);
  });
}
