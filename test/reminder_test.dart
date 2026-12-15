import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/model.dart';
import 'package:haowai/reminder.dart';
import 'package:shared_preferences/shared_preferences.dart';

Block _block(String id, List<BlockTime> times) =>
    Block(id: id, title: id, body: '', times: times);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('提醒按时间保存，一个时间可以有多个提前量', () async {
    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [
      BlockTime(start: 100000, end: 110000, note: '考试时间'),
      BlockTime(start: 200000, note: '报名截止'),
    ]);

    await store.setLeads('a', 100000, [3600, 86400, 0]);
    await store.setLeads('a', 200000, [0]);

    expect(store.leadsOf('a', 100000), [86400, 3600, 0]);
    expect(store.leadsOf('a', 200000), [0]);
    expect(store.hasReminder('a'), isTrue);

    final items = store.buildSchedule([block], 1000);
    expect(items.length, 2);
    final first = items.firstWhere((e) => e['key'] == 'a#100000');
    final second = items.firstWhere((e) => e['key'] == 'a#200000');
    expect(first['text'], '考试时间');
    expect(first['end'], 110000);
    expect(first['leads'], [0, 60, 1440]);
    expect(first['triggerAt'], 13600);
    expect(second['text'], '报名截止');
    expect(second['end'], 200000);
    expect(second['leads'], [0]);

    // 重开 App 后还在
    final again = ReminderStore();
    await again.load();
    expect(again.leadsOf('a', 100000), [86400, 3600, 0]);
    expect(again.leadsOf('a', 200000), [0]);
  });

  test('时间段传真实结束时间，时间点的结束时间等于开始', () async {
    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [
      BlockTime(start: 100000, end: 160000, note: '活动'),
      BlockTime(start: 200000, note: '截止'),
    ]);
    await store.setLeads('a', 100000, [0]);
    await store.setLeads('a', 200000, [0]);

    final items = store.buildSchedule([block], 1000);
    final ranged = items.firstWhere((e) => e['key'] == 'a#100000');
    final point = items.firstWhere((e) => e['key'] == 'a#200000');
    expect(ranged['start'], 100000);
    expect(ranged['end'], 160000);
    expect(point['start'], 200000);
    expect(point['end'], 200000);
  });

  test('过去的提醒点丢弃，全部都过去时退回开始时提醒', () async {
    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [BlockTime(start: 10000)]);
    await store.setLeads('a', 10000, [3600, 86400]);

    // 1 小时前这个点还在，7 天前已经过去，只留 1 小时前。
    var items = store.buildSchedule([block], 1000);
    expect(items.single['leads'], [60]);
    expect(items.single['triggerAt'], 6400);

    // 两个点都过去了，退回开始时提醒。
    items = store.buildSchedule([block], 9000);
    expect(items.single['leads'], [0]);
    expect(items.single['triggerAt'], 10000);

    // 已经开始的时间不再建日程。
    expect(store.buildSchedule([block], 10000), isEmpty);
  });

  test('自定义提前量按分钟向上取整，过滤规则和日历侧一致', () async {
    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [BlockTime(start: 10000)]);
    await store.setLeads('a', 10000, [90]);

    // 90 秒向上取整成 2 分钟；现在距离开始 100 秒时，2 分钟提醒点已经过去。
    var items = store.buildSchedule([block], 9900);
    expect(items.single['leads'], [0]);
    expect(items.single['triggerAt'], 10000);

    // 距离开始 200 秒时，2 分钟提醒点还在。
    items = store.buildSchedule([block], 9800);
    expect(items.single['leads'], [2]);
    expect(items.single['triggerAt'], 9880);
  });

  test('1.6.0 的追踪迁移成置顶和每个时间的提醒', () async {
    SharedPreferences.setMockInitialValues({
      'tracked_blocks_v1': jsonEncode({'a': 3600, 'b': -1}),
    });
    final store = ReminderStore();
    await store.load();
    expect(store.isPinned('a'), isFalse);

    final blocks = [
      _block('a', const [BlockTime(start: 10000), BlockTime(start: 20000)]),
      _block('b', const [BlockTime(start: 30000)]),
    ];
    await store.attachBlocks(blocks);

    expect(store.isPinned('a'), isTrue);
    expect(store.isPinned('b'), isTrue);
    expect(store.leadsOf('a', 10000), [3600]);
    expect(store.leadsOf('a', 20000), [3600]);
    expect(store.leadsOf('b', 30000), isEmpty);

    final items = store.buildSchedule(blocks, 1000);
    expect(items.map((e) => e['key']), ['a#10000', 'a#20000']);
    expect(items.first['leads'], [60]);
    expect(items.first['text'], '截止时间');
  });

  test('置顶只影响组内顺序，不影响提醒', () async {
    Block b(String id, int start) => _block(id, [BlockTime(start: start)]);
    final ordered = orderForDisplay(
      [b('a', 1000), b('b', 2000), b('c', 3000)],
      0,
      pinned: {'c'},
    );
    expect(ordered.map((e) => e.id).toList(), ['c', 'a', 'b']);

    final store = ReminderStore();
    await store.load();
    await store.setPinned('c', true);
    expect(store.buildSchedule([b('c', 3000)], 0), isEmpty);
  });

  test('提醒说明按单个时间生成', () {
    expect(
      reminderNoticeText(const BlockTime(start: 1), [3600]),
      '将在截止前 1 小时提醒你',
    );
    expect(
      reminderNoticeText(const BlockTime(start: 1, end: 2), [3600, 86400]),
      '将在开始前 1 天、1 小时提醒你',
    );
    expect(
      reminderNoticeText(const BlockTime(start: 1, end: 2), [0]),
      '将在开始时提醒你',
    );
    expect(
      reminderNoticeText(const BlockTime(start: 1, end: 2), [0, 3600]),
      '将在开始时和开始前 1 小时提醒你',
    );
  });

  test('设置里的提醒默认值已清除', () async {
    SharedPreferences.setMockInitialValues({'reminder_default_v1': 3600});
    final store = ReminderStore();
    await store.load();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('reminder_default_v1'), isFalse);
  });

  test('日历同步内容不变时不重复调用原生', () async {
    const channel = MethodChannel('haowai/native');
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'calendarSync') {
            calls++;
            return 2;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [BlockTime(start: 100000)]);
    await store.setLeads('a', 100000, [3600]);

    final first = await store.syncNative([block], 1000);
    expect(first.code, 2);
    expect(first.ok, isTrue);

    final again = await store.syncNative([block], 1000);
    expect(again.code, 2);
    expect(calls, 1);
  });

  test('日历权限失败返回可读原因，且不缓存失败', () async {
    const channel = MethodChannel('haowai/native');
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'calendarSync') {
            calls++;
            return calls == 1 ? -1 : 3;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    final store = ReminderStore();
    await store.load();
    final block = _block('a', const [BlockTime(start: 100000)]);
    await store.setLeads('a', 100000, [3600]);

    final failed = await store.syncNative([block], 1000);
    expect(failed.ok, isFalse);
    expect(failed.message, '日历权限未开启');

    final retried = await store.syncNative([block], 1000);
    expect(retried.code, 3);
    expect(calls, 2);
  });
}
