import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/edit_page.dart';
import 'package:haowai/model.dart';
import 'package:haowai/theme.dart';

Future<void> _pump(WidgetTester tester, {Block? block}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: EditPage(api: Api('http://127.0.0.1:1'), block: block),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('编辑页时间：默认一个时间点，加号追加一条，减号删除', (tester) async {
    await _pump(tester);
    expect(find.text('时间说明'), findsOneWidget);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
    expect(find.byKey(const ValueKey('add_time')), findsOneWidget);
    expect(find.byKey(const ValueKey('add_link')), findsOneWidget);
    expect(find.byIcon(Icons.remove), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byKey(const ValueKey('add_time')));
    await tester.tap(find.byKey(const ValueKey('add_time')));
    await tester.pump();
    expect(find.text('时间说明1'), findsOneWidget);
    expect(find.text('时间说明2'), findsOneWidget);
    expect(find.byKey(const ValueKey('remove_time_1')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('remove_time_1')));
    await tester.pump();
    expect(find.text('时间说明1'), findsNothing);
    expect(find.byKey(const ValueKey('remove_time_1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('编辑页每行独立切换时间点/时间段', (tester) async {
    await _pump(tester);
    expect(find.byIcon(Icons.schedule), findsOneWidget);
    expect(find.text('点'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('time_type_0')));
    await tester.pump();
    expect(find.byIcon(Icons.schedule), findsNWidgets(2));
    expect(find.text('段'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('time_type_0')));
    await tester.pump();
    expect(find.byIcon(Icons.schedule), findsOneWidget);
  });

  testWidgets('同一条公告可以混合时间点和时间段', (tester) async {
    final start = DateTime(2026, 12, 4, 9);
    final block = Block(
      id: 'x',
      title: '混合时间',
      body: '',
      times: [
        BlockTime(start: start.millisecondsSinceEpoch ~/ 1000, note: '截止'),
        BlockTime(
          start:
              start.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
              1000,
          end:
              start.add(const Duration(hours: 4)).millisecondsSinceEpoch ~/
              1000,
          note: '值班',
        ),
      ],
    );
    await _pump(tester, block: block);
    expect(find.byIcon(Icons.schedule), findsNWidgets(3));
    expect(find.text('点'), findsOneWidget);
    expect(find.text('段'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('两个时间开始时间相同会拒绝保存', (tester) async {
    final block = Block(
      id: 'x',
      title: '重复开始',
      body: '',
      times: const [
        BlockTime(start: 1000, note: '一'),
        BlockTime(start: 1000, note: '二'),
      ],
    );
    await _pump(tester, block: block);
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('有两个时间开始时间相同，请调整'), findsOneWidget);
  });

  testWidgets('正文超过 5000 码点不能保存', (tester) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField).at(0), '大正文');
    // 一个字形簇两个码点，绕过按字形簇计数的 maxLength。
    await tester.enterText(find.byType(TextField).at(1), 'a\u0301' * 2501);
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('内容最多 5000 个字'), findsOneWidget);
  });

  testWidgets('编辑多条时间：编号依次递增', (tester) async {
    final start = DateTime(2026, 12, 4, 9);
    final block = Block(
      id: 'x',
      title: '多时间',
      body: '',
      times: [
        BlockTime(start: start.millisecondsSinceEpoch ~/ 1000, note: '一'),
        BlockTime(
          start:
              start.add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
              1000,
          note: '二',
        ),
      ],
    );
    await _pump(tester, block: block);
    expect(find.text('时间说明1'), findsOneWidget);
    expect(find.text('时间说明2'), findsOneWidget);
    expect(find.text('一'), findsOneWidget);
    expect(find.text('二'), findsOneWidget);
    expect(find.byKey(const ValueKey('add_time')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove_time_1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
