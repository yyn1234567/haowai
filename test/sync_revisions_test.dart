import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/sync_metrics.dart';
import 'package:haowai/sync_revisions.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('旧请求完成后合并补拉，补拉失败不能确认新修订', () async {
    final loader = RevisionLoader();
    final old = Completer<bool>();
    final pending = loader.run(() => old.future);
    final refresh = SyncRefresh();
    var calls = 0;
    var success = false;
    Future<void> poll() => refresh.refresh(
      revisions: const SyncRevisions('e', 1, 2, 1),
      server: 's',
      member: 'm',
      groupsReady: true,
      popupsReady: true,
      groups: (target) => loader.run(() async {
        calls++;
        return success;
      }, target: target),
      popups: (_) async => true,
    );
    final first = poll();
    final second = poll();
    expect(calls, 0);
    old.complete(true);
    await pending;
    await Future.wait([first, second]);
    expect(calls, 1);
    success = true;
    await poll();
    await poll();
    expect(calls, 2);
  });

  test('空群也轮询，空闲只请求一次，变更按需拉取，失败重试，兼容旧版', () async {
    var calls = 0;
    var groups = 0;
    var popups = 0;
    var fail = false;
    Map<String, int>? rev = {'groups': 1, 'messages': 1, 'popups': 1};
    final api = Api(
      'https://example.org',
      client: MockClient((req) async {
        calls++;
        expect(req.url.path, '/api/sync');
        return http.Response(
          jsonEncode({
            'epoch': 'a',
            'revs': {},
            'full': {},
            'items': [],
            'revisions': ?rev,
          }),
          200,
        );
      }),
    );
    final refresh = SyncRefresh();
    Future<void> poll() async {
      if (kAppKey.isEmpty) {
        api.syncRevisions = SyncRevisions.parse({
          'epoch': 'a',
          'revisions': rev,
        });
      } else {
        await api.pullAll(cursors: {}, epoch: 'a');
      }
      await refresh.refresh(
        revisions: api.syncRevisions,
        server: api.baseUrl,
        member: 'a',
        groupsReady: true,
        popupsReady: true,
        groups: (_) async {
          groups++;
          return true;
        },
        popups: (_) async {
          popups++;
          return !fail;
        },
      );
    }

    await poll();
    await SyncMetrics.measure(() async {
      await poll();
      if (kAppKey.isNotEmpty) {
        expect(SyncMetrics.current!.requests, 1);
        expect(SyncMetrics.current!.bytes, greaterThan(0));
        expect(SyncMetrics.current!.changed, isFalse);
      }
      return true;
    });
    expect(SyncMetrics.current, isNull);
    if (kAppKey.isNotEmpty) expect(calls, 2);
    expect((groups, popups), (1, 1));
    rev['messages'] = 2;
    await poll();
    expect((groups, popups), (2, 1));
    rev['popups'] = 2;
    fail = true;
    await poll();
    fail = false;
    await poll();
    await poll();
    expect((groups, popups), (2, 3));
    rev = null;
    await poll();
    await poll();
    expect((groups, popups), (4, 5));
  });
}
