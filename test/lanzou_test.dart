import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/lanzou.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _shareHtml = '''
<html><script>var isngis='abc';</script>
<a onclick="down_load('ajaxfile.php?file=123456')">下载</a></html>
''';

const _challengeHtml = '''
<html><script>var arg1='8F5A7F97F465435F';
document.cookie='acw_sc__v2';</script></html>
''';

http.Response _ajax() => http.Response(
  jsonEncode({'zt': 1, 'dom': 'https://x.lanzb.com', 'url': '/file/?q'}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

MockClient _client(List<http.Response> filePages) {
  var index = 0;
  return MockClient((request) async {
    final url = request.url.toString();
    if (url.startsWith('https://apifile2.woozooo.com/ajaxfile.php')) {
      return _ajax();
    }
    if (url.startsWith('https://x.lanzb.com/')) {
      return filePages[index++];
    }
    return http.Response(
      _shareHtml,
      200,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );
  });
}

void main() {
  for (final head in ['MZ', 'PK']) {
    test('标为 HTML 且文件头跨包的 $head 能解析并完整下载', () async {
      final dir = await Directory.systemTemp.createTemp('haowai-update-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/installer');
      final pages = _client([]);
      addTearDown(pages.close);
      final resolver = LanzouResolver(
        client: MockClient.streaming((request, stream) async {
          if (request.url.host != 'x.lanzb.com') {
            final copy = http.Request(request.method, request.url)
              ..bodyBytes = await stream.toBytes();
            return pages.send(copy);
          }
          return http.StreamedResponse(
            Stream.fromIterable([
              [head.codeUnitAt(0)],
              [head.codeUnitAt(1), 3],
              [4, 5],
            ]),
            200,
            headers: {'content-type': 'text/html'},
            contentLength: 5,
          );
        }),
      );
      addTearDown(resolver.close);
      final uri = await resolver.resolve(
        'https://example.lanzouq.com/test',
        'test',
      );
      await resolver.download(
        uri,
        file,
        onProgress: (_, _) {},
        isCancelled: () => false,
      );
      expect(await file.readAsBytes(), [...head.codeUnits, 3, 4, 5]);
    });
  }

  test('文件页直接返回 EXE 二进制时解析出页面地址', () async {
    final resolver = LanzouResolver(
      client: _client([
        http.Response(
          _challengeHtml,
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
        http.Response.bytes(
          [0x4D, 0x5A, 0x90, 0x00, 0x03],
          200,
          headers: {'content-type': 'application/octet-stream'},
        ),
      ]),
    );
    addTearDown(resolver.close);
    final uri = await resolver.resolve(
      'https://yyn123.lanzouq.com/iSPk24kxushi',
      '2kbz',
    );
    expect(uri.toString(), 'https://x.lanzb.com/file/?q');
  });

  test('文件页以 PK 开头但标为 HTML 时仍解析出页面地址', () async {
    final resolver = LanzouResolver(
      client: _client([
        http.Response.bytes(
          [0x50, 0x4B, 0x03, 0x04, 0x14, 0x00],
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      ]),
    );
    addTearDown(resolver.close);
    final uri = await resolver.resolve(
      'https://yyn123.lanzouq.com/iXebB4kxuuha',
      'fxv7',
    );
    expect(uri.toString(), 'https://x.lanzb.com/file/?q');
  });

  test('普通 HTML 页面解析失败时报结构变化', () async {
    final resolver = LanzouResolver(
      client: _client([
        http.Response(
          '<html><body>没有下载按钮</body></html>',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        ),
      ]),
    );
    addTearDown(resolver.close);
    expect(
      () => resolver.resolve('https://yyn123.lanzouq.com/iSPk24kxushi', '2kbz'),
      throwsA(isA<LanzouException>()),
    );
  });
}
