@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/lanzou.dart';

/// 真实网络测试，默认不跑：
///   flutter test --run-skipped --tags live test/live/lanzou_live_test.dart ^
///     --dart-define=LANZOU_URL=<分享链接> --dart-define=LANZOU_PASS=<提取码>
const lanzouUrl = String.fromEnvironment('LANZOU_URL');
const lanzouPass = String.fromEnvironment('LANZOU_PASS');

void main() {
  test('解析蓝奏云分享页并下载安装包', () async {
    if (lanzouUrl.isEmpty) {
      markTestSkipped('缺少 --dart-define=LANZOU_URL');
      return;
    }
    final resolver = LanzouResolver(log: (m) => print('  [lz] $m'));
    final out = File('${Directory.systemTemp.path}/haowai_lz_test.apk');
    try {
      if (await out.exists()) await out.delete();
      final uri = await resolver.resolve(lanzouUrl, lanzouPass);
      // ignore: avoid_print
      print('DIRECT: $uri');

      var lastPrint = 0;
      await resolver.download(
        uri,
        out,
        onProgress: (r, t) {
          if (r - lastPrint > 8 * 1024 * 1024) {
            lastPrint = r;
            // ignore: avoid_print
            print('  downloaded $r / $t');
          }
        },
        isCancelled: () => false,
      );

      final len = await out.length();
      // ignore: avoid_print
      print('FILE: $len bytes');
      expect(len, greaterThan(1024 * 1024));

      final raf = await out.open();
      final head = await raf.read(2);
      await raf.close();
      expect(head[0], 0x50); // P
      expect(head[1], 0x4B); // K
    } finally {
      resolver.close();
      if (await out.exists()) await out.delete();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
