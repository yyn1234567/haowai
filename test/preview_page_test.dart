import 'dart:convert';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/model.dart';
import 'package:haowai/preview_page.dart';
import 'package:haowai/reminder.dart';
import 'package:haowai/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Block _block({
  int end = 0,
  String body = '正文',
  String timeNote = '',
  String source = '',
  String linkText = '',
  String linkUrl = '',
}) {
  return Block(
    id: 'abc',
    title: '测试公告',
    body: body,
    times: [
      BlockTime(
        start: DateTime(2026, 12, 3, 9).millisecondsSinceEpoch ~/ 1000,
        end: end,
        note: timeNote,
      ),
    ],
    source: source,
    links: linkUrl.isEmpty
        ? const []
        : [BlockLink(text: linkText, url: linkUrl)],
  );
}

Future<void> _pump(
  WidgetTester tester,
  Block block, {
  bool completed = false,
  bool readOnly = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: PreviewPage(
        api: Api('http://127.0.0.1:1'),
        block: block,
        nowSec: DateTime(2026, 12, 2, 15).millisecondsSinceEpoch ~/ 1000,
        completed: completed,
        readOnly: readOnly,
      ),
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await reminderStore.clearAll();
  });

  testWidgets('预览页显示标题、内容、时间说明和时间', (tester) async {
    await _pump(tester, _block());
    expect(find.text('预览公告'), findsOneWidget);
    expect(find.text('测试公告'), findsOneWidget);
    expect(find.text('正文'), findsOneWidget);
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('12-03（明天） 09:00'), findsOneWidget);
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('标记为完成'), findsOneWidget);
    // 正文里不再自动识别链接
    expect(find.text('发现链接'), findsNothing);
  });

  testWidgets('出处和相关链接显示在图片前面', (tester) async {
    await _pump(
      tester,
      _block(source: '609', linkText: '通知', linkUrl: 'https://a.com/x'),
    );
    expect(find.text('出处 609'), findsOneWidget);
    expect(find.textContaining('通知', findRichText: true), findsOneWidget);
    expect(
      find.textContaining('https://a.com/x', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('链接箭头靠最右', (tester) async {
    await _pump(tester, _block(linkText: '通知', linkUrl: 'https://a.com/x'));
    final icon = find.byIcon(Icons.chevron_right);
    final rect = tester.getRect(icon);
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(rect.right, closeTo(width - 22, 1));
  });

  testWidgets('链接说明为空时显示「相关链接」', (tester) async {
    await _pump(tester, _block(linkUrl: 'https://a.com/x'));
    expect(find.textContaining('相关链接', findRichText: true), findsOneWidget);
  });

  testWidgets('时间段显示成一行，正文为空时不显示内容', (tester) async {
    final start = DateTime(2026, 12, 2, 18).millisecondsSinceEpoch ~/ 1000;
    final b = Block(
      id: 'r',
      title: '时间段',
      body: '',
      times: [
        BlockTime(
          start: start,
          end: DateTime(2026, 12, 3, 9).millisecondsSinceEpoch ~/ 1000,
        ),
      ],
    );
    await _pump(tester, b);
    expect(find.text('正文'), findsNothing);
    expect(find.text('时间'), findsOneWidget);
    expect(find.text('12-02（今天） 18:00 ~ 12-03（明天） 09:00'), findsOneWidget);
  });

  testWidgets('自定义时间说明显示在时间前', (tester) async {
    await _pump(tester, _block(timeNote: '报名截止'));
    expect(find.text('报名截止'), findsOneWidget);
    expect(find.text('截止时间'), findsNothing);
  });

  testWidgets('点「相关链接」调系统浏览器', (tester) async {
    const channel = MethodChannel('haowai/native');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'openUrl' ? true : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await _pump(tester, _block(linkUrl: 'https://a.com/x'));
    await tester.tap(find.textContaining('相关链接', findRichText: true));
    await tester.pump();

    expect(
      calls.any(
        (c) =>
            c.method == 'openUrl' &&
            (c.arguments as Map)['url'] == 'https://a.com/x',
      ),
      isTrue,
    );
  });

  testWidgets(
    '公众号文章在 Android 调微信深链，Windows 直接打开原文链接',
    (tester) async {
      const channel = MethodChannel('haowai/native');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'openUrl' ? true : null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'base_resp': {'ret': 0},
            'url': 'weixin://dl/business/?ticket=t1',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );

      await http.runWithClient(() async {
        await _pump(
          tester,
          _block(linkText: '公众号文章', linkUrl: 'https://mp.weixin.qq.com/s/abc'),
        );
        await tester.tap(find.textContaining('公众号文章', findRichText: true));
        await tester.pumpAndSettle();
      }, () => client);

      expect(
        calls
            .where((c) => c.method == 'openUrl')
            .map((c) => Map<String, dynamic>.from(c.arguments as Map))
            .toList(),
        [
          if (defaultTargetPlatform == TargetPlatform.windows)
            {'url': 'https://mp.weixin.qq.com/s/abc'}
          else
            {
              'url': 'weixin://dl/business/?ticket=t1',
              'package': 'com.tencent.mm',
            },
        ],
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('公众号文章换票失败时回退浏览器', (tester) async {
    const channel = MethodChannel('haowai/native');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'openUrl' ? true : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final client = MockClient(
      (_) async => http.Response('{"base_resp":{"ret":-2}}', 200),
    );

    await http.runWithClient(() async {
      await _pump(
        tester,
        _block(linkText: '公众号文章', linkUrl: 'https://mp.weixin.qq.com/s/abc'),
      );
      await tester.tap(find.textContaining('公众号文章', findRichText: true));
      await tester.pumpAndSettle();
    }, () => client);

    expect(
      calls
          .where((c) => c.method == 'openUrl')
          .map((c) => (c.arguments as Map)['url'])
          .toList(),
      ['https://mp.weixin.qq.com/s/abc'],
    );
  });

  testWidgets('底部编辑按钮进入编辑页', (tester) async {
    await _pump(tester, _block());
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('编辑公告'), findsOneWidget);
  });

  testWidgets('底部「标记为完成」回调并返回', (tester) async {
    bool? toggled;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: PreviewPage(
          api: Api('http://127.0.0.1:1'),
          block: _block(),
          nowSec: DateTime(2026, 12, 2, 15).millisecondsSinceEpoch ~/ 1000,
          onToggleCompleted: (v) async => toggled = v,
        ),
      ),
    );
    expect(find.text('标记为完成'), findsOneWidget);
    await tester.tap(find.text('标记为完成'));
    await tester.pumpAndSettle();
    expect(toggled, isTrue);
  });

  testWidgets('已完成的公告显示「标记为未完成」和灰色标签', (tester) async {
    await _pump(tester, _block(), completed: true);
    expect(find.text('标记为未完成'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });

  testWidgets('右上角图钉置顶，时间下显示倒计时', (tester) async {
    await _pump(tester, _block());
    expect(find.byTooltip('置顶'), findsOneWidget);
    expect(find.textContaining('距离截止'), findsNothing);

    await tester.tap(find.byTooltip('置顶'));
    await tester.pump();
    expect(reminderStore.isPinned('abc'), isTrue);
    expect(find.byTooltip('取消置顶'), findsOneWidget);
    expect(find.textContaining('距离截止'), findsOneWidget);
    // 不满一天，倒计时精确到秒
    expect(find.textContaining('秒'), findsOneWidget);
    // 置顶后仍然保留「提醒」按钮
    expect(find.text('提醒'), findsOneWidget);

    await tester.tap(find.byTooltip('取消置顶'));
    await tester.pump();
    expect(reminderStore.isPinned('abc'), isFalse);
    expect(find.text('提醒'), findsOneWidget);
    expect(find.textContaining('距离截止'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('一个时间可以多选提醒，确认后显示提醒说明', (tester) async {
    final start = DateTime(2026, 12, 3, 9).millisecondsSinceEpoch ~/ 1000;
    await _pump(tester, _block());
    await tester.tap(find.text('提醒'));
    await tester.pumpAndSettle();
    expect(find.text('提醒时间'), findsOneWidget);

    await tester.tap(find.text('1 小时前'));
    await tester.tap(find.text('1 天前'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(reminderStore.leadsOf('abc', start), [86400, 3600]);
    expect(find.textContaining('将在截止前 1 天、1 小时提醒你'), findsOneWidget);
    // 设了提醒后，倒计时和提醒说明都显示
    expect(find.textContaining('距离截止'), findsOneWidget);
    expect(find.text('提醒'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('没有置顶也没有提醒时只显示「提醒」按钮', (tester) async {
    await _pump(tester, _block());
    expect(find.text('提醒'), findsOneWidget);
    expect(find.textContaining('距离截止'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('多个时间各自保留一个入口', (tester) async {
    final b = Block(
      id: 'multi',
      title: '多条时间',
      body: '',
      times: [
        BlockTime(
          start: DateTime(2026, 12, 3, 9).millisecondsSinceEpoch ~/ 1000,
          note: '报名截止',
        ),
        BlockTime(
          start: DateTime(2026, 12, 4, 18).millisecondsSinceEpoch ~/ 1000,
          note: '活动开始',
        ),
      ],
    );
    await reminderStore.setLeads('multi', b.times.last.start, [3600]);
    await reminderStore.setPinned('multi', true);
    await _pump(tester, b);

    // 第一个时间置顶后倒计时和「提醒」按钮都在；第二个时间设了提醒，两句话都显示。
    expect(find.textContaining('距离截止'), findsNWidgets(2));
    expect(find.textContaining('将在截止前 1 小时提醒你'), findsOneWidget);
    expect(find.text('提醒'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('只读预览不显示置顶和提醒入口', (tester) async {
    await _pump(tester, _block(), readOnly: true);
    expect(find.byTooltip('置顶'), findsNothing);
    expect(find.text('提醒'), findsNothing);
    expect(find.text('接收'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('只读预览底部操作按钮可点击', (tester) async {
    var received = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: PreviewPage(
          api: Api('http://127.0.0.1:1'),
          block: _block(),
          nowSec: DateTime(2026, 12, 2, 15).millisecondsSinceEpoch ~/ 1000,
          readOnly: true,
          actions: [
            PreviewAction(label: '接收', onPressed: () async => received = true),
          ],
        ),
      ),
    );
    await tester.tap(find.text('接收'));
    await tester.pumpAndSettle();
    expect(received, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('多条时间全部展开', (tester) async {
    final b = Block(
      id: 'multi',
      title: '多条时间',
      body: '',
      times: [
        BlockTime(
          start: DateTime(2026, 12, 3, 9).millisecondsSinceEpoch ~/ 1000,
          note: '报名截止',
        ),
        BlockTime(
          start: DateTime(2026, 12, 4, 18).millisecondsSinceEpoch ~/ 1000,
          note: '活动开始',
        ),
      ],
    );
    await _pump(tester, b);
    expect(find.text('报名截止'), findsOneWidget);
    expect(find.text('活动开始'), findsOneWidget);
    expect(find.text('12-03（明天） 09:00'), findsOneWidget);
    expect(find.text('12-04（后天） 18:00'), findsOneWidget);
  });
}
