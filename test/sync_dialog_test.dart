import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/groups.dart';
import 'package:haowai/sync_dialog.dart';
import 'package:haowai/theme.dart';

GroupInfo _group(String id, String name) =>
    GroupInfo(id: id, name: name, kind: 'custom');

Future<void> _open(
  WidgetTester tester, {
  required Set<String> selected,
  Set<String>? initial,
  String confirmLabel = '更新',
}) async {
  final groups = [_group('a', '群一'), _group('b', '群二')];
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showSyncScopeDialog(
                context,
                title: '同步范围',
                groups: groups,
                selected: selected,
                initial: initial,
                confirmLabel: confirmLabel,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('同步范围未变化时更新按钮置灰，变化后可用', (tester) async {
    await _open(tester, selected: {'a'}, initial: {'a'});
    FilledButton button() =>
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '更新'));
    expect(button().onPressed, isNull);

    await tester.tap(find.text('群二'));
    await tester.pump();
    expect(button().onPressed, isNotNull);

    await tester.tap(find.text('群二'));
    await tester.pump();
    expect(button().onPressed, isNull);
  });

  testWidgets('上传公告弹窗没有初始范围限制，可直接确认', (tester) async {
    await _open(tester, selected: {'a'}, confirmLabel: '同步');
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '同步'),
    );
    expect(button.onPressed, isNotNull);
  });
}
