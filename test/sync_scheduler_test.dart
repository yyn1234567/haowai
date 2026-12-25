import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/sync_scheduler.dart';

void main() {
  testWidgets('前台按失败次数退避，成功后恢复四分钟，后台暂停', (tester) async {
    var calls = 0;
    final scheduler = SyncScheduler((_) async => ++calls >= 7);
    await scheduler.request();
    for (final delay in [1, 2, 4, 8, 15, 15, 4]) {
      final before = calls;
      await tester.pump(Duration(seconds: delay * 60 - 1));
      expect(calls, before);
      await tester.pump(const Duration(seconds: 1));
      expect(calls, before + 1);
    }
    scheduler.setForeground(false);
    await tester.pump(const Duration(hours: 1));
    expect(calls, 8);
    scheduler.setForeground(true);
    await scheduler.request(silent: true);
    expect(calls, 9);
    scheduler.dispose();
  });

  testWidgets('并发刷新合并，写后补拉一次，销毁后不再调度', (tester) async {
    final first = Completer<bool>();
    var calls = 0;
    final scheduler = SyncScheduler(
      (_) => ++calls == 1 ? first.future : Future.value(true),
    );
    final pending = Future.wait([
      scheduler.request(),
      scheduler.request(silent: true),
      scheduler.request(afterWrite: true),
      scheduler.request(afterWrite: true),
    ]);
    expect(calls, 1);
    first.complete(true);
    await pending;
    expect(calls, 2);
    scheduler.dispose();
    await tester.pump(const Duration(hours: 1));
    expect(calls, 2);
  });
}
