import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/sync_revisions.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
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
            if (rev != null) 'revisions': rev,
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
        groups: () async {
          groups++;
          return true;
        },
        popups: () async {
          popups++;
          return !fail;
        },
      );
    }

    await poll();
    await poll();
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
