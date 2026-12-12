import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/app_dialog.dart';
import 'package:haowai/theme.dart';

void main() {
  testWidgets('带确认按钮的选项弹窗要先选再点确认', (tester) async {
    int? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showAppChoiceDialog<int>(
                    context: context,
                    title: '提醒时间',
                    choices: const [
                      AppChoice(value: 3600, label: '1 小时前'),
                      AppChoice(value: 7200, label: '2 小时前'),
                    ],
                    selected: 3600,
                    confirmLabel: '确定',
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('确定'), findsOneWidget);

    await tester.tap(find.text('2 小时前'));
    await tester.pumpAndSettle();
    expect(result, isNull);

    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(result, 7200);
  });
}
