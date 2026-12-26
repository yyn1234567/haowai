import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/attachments.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('board/files');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('Windows 附件多选按内容去重且只回收失效预览', () async {
    final root = await Directory.systemTemp.createTemp('haowai_pick_');
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await root.delete(recursive: true);
    });
    final cache = await Directory('${root.path}/cache').create();
    final store = AttachmentStore(directory: cache);
    final first = await File('${root.path}/第一份.pdf').writeAsString('a');
    final second = await File('${root.path}/第二份.pdf').writeAsString('a');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => [first.path, second.path],
    );
    await expectLater(store.pick(1), throwsA(isA<ApiException>()));
    final file = (await store.pick(2)).single;
    expect(file.name, '第一份.pdf');
    expect(file.id, sha256.convert([97]).toString());
    expect(await store.cached(file), isTrue);
    final previews = await Directory('${cache.path}/preview').create();
    final preview = await first.copy('${previews.path}/${file.id}.pdf');
    await store.sweep({file.id});
    expect(await preview.exists(), isTrue);
    await store.sweep({});
    expect(await preview.exists(), isFalse);
    expect(await store.cached(file), isFalse);
    expect(await first.exists(), isTrue);
  }, skip: !Platform.isWindows);
}
