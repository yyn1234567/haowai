import 'dart:io';
import 'dart:typed_data';

import 'package:board_shared/attachment.dart' show writeAttachment;
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/attachments.dart';
import 'package:haowai/export_txt.dart';
import 'package:haowai/image_store.dart';
import 'package:haowai/model.dart';
import 'package:haowai/settings_page.dart';

Block sample(
  String title,
  List<int> times, [
  List<Attachment> files = const [],
]) => Block(
  id: title,
  title: title,
  body: '出处 正文',
  source: '办公室',
  links: [BlockLink(text: '官网', url: 'https://example.com')],
  times: [for (final t in times) BlockTime(start: t)],
  attachments: files,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('图片目录不可用时保存失败，避免公告引用不存在的图片', () async {
    await expectLater(
      IOOverrides.runZoned(
        () =>
            ImageStore.instance.saveLocal(Uint8List.fromList([255, 216, 255])),
        createDirectory: (_) => throw const FileSystemException(),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
  test('分块写入附件同时校验完整字节，读取失败不返回摘要', () async {
    final dir = await Directory.systemTemp.createTemp('haowai-hash-');
    addTearDown(() => dir.delete(recursive: true));
    final tmp = File('${dir.path}/test.part');
    final bytes = List.generate(131077, (i) => i % 256);
    final id = await writeAttachment(
      Stream.fromIterable([bytes.sublist(0, 1), <int>[], bytes.sublist(1)]),
      tmp,
    );
    expect(id, sha256.convert(bytes).toString());
    expect(await tmp.readAsBytes(), bytes);
    await expectLater(
      writeAttachment(Stream.error(const FileSystemException()), tmp),
      throwsA(isA<FileSystemException>()),
    );
  });
  test('图片原始格式决定上传扩展名', () {
    expect(
      ImageStore.extFor(Uint8List.fromList('RIFF1234WEBP'.codeUnits)),
      '.webp',
    );
    expect(
      ImageStore.extFor(Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10])),
      '.png',
    );
    expect(ImageStore.extFor(Uint8List.fromList([255, 216, 255])), '.jpg');
  });
  final data = [1, 2, 3];
  final item = Attachment(
    id: sha256.convert(data).toString(),
    name: '材料.pdf',
    size: 3,
  );
  test('附件参与同步比较，导入忽略附件标记，复制不转义', () {
    final b = sample('公告', [1800000000], [item]);
    expect(Block.fromJson(b.toJson()).sameContent(b), isTrue);
    expect(sample('公告', [1800000000]).sameContent(b), isFalse);
    final text = buildExportText([b]);
    expect(text, contains('[附件] 材料.pdf'));
    expect(parseExportText(text).single.body, b.body);
    expect(
      buildCopyText([b]),
      startsWith('公告\n出处 正文\n出处 办公室\n官网 https://example.com\n截止时间 '),
    );
    expect(
      () => Attachment.fromJson({
        ...item.toJson(),
        'size': maxAttachmentBytes + 1,
      }),
      throwsFormatException,
    );
    expect(
      () => Attachment.fromJson({...item.toJson(), 'id': '../bad'}),
      throwsFormatException,
    );
  });

  test('文件先查重再上传，保留引用，最后一次删除时清理缓存', () async {
    final dir = await Directory('../../temp').absolute.createTemp('files-');
    addTearDown(() => dir.delete(recursive: true));
    final store = AttachmentStore(directory: dir);
    final file = File('${dir.path}/${item.id}');
    await file.writeAsBytes(data);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    server.listen((request) async {
      calls.add(request.method);
      if (request.method == 'HEAD') {
        request.response.statusCode = calls.length == 1 ? 404 : 200;
      } else {
        expect(await request.expand((e) => e).toList(), data);
      }
      await request.response.close();
    });
    final api = Api('http://127.0.0.1:${server.port}');
    await HttpOverrides.runWithHttpOverrides(
      () => store.uploadAll([item], api: api),
      _LocalHttp(),
    );
    await HttpOverrides.runWithHttpOverrides(
      () => store.uploadAll([item], api: api),
      _LocalHttp(),
    );
    expect(calls, ['HEAD', 'PUT', 'HEAD']);
    await store.sweep({item.id});
    expect(await store.cached(item), isTrue);
    await store.sweep({});
    expect(await store.cached(item), isFalse);
  });
  testWidgets('默认排除过期和仅本地公告，全选与清空，手动选择', (tester) async {
    final blocks = [
      sample('过期', [1]),
      sample('待办', [1, 3]),
      sample('明天', [4]),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExportDialog(blocks: blocks, localOnly: const {'明天'}, now: 2),
        ),
      ),
    );
    List<bool?> values() => tester
        .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .map((e) => e.value)
        .toList();
    expect(values(), [null, false, true, false]);
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(values(), [true, true, true, true]);
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(values(), [false, false, false, false]);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '导出'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('过期'));
    await tester.pump();
    expect(values(), [null, true, false, false]);
  });
}

class _LocalHttp extends HttpOverrides {}
