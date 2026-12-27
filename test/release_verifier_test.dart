import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/model.dart';
import 'package:haowai/release_verifier.dart';

void main() {
  final json = jsonDecode(
    File('test/release_fixture.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final info = UpdateInfo.fromJson(json);

  test('PowerShell 发布签名绑定双端链接、摘要和正文', () {
    verifyRelease(info);
    for (final patch in [
      {'signature': ''},
      {'signature': '!' * 512},
      {'version': '3.0.0'},
      {'notes': '其他内容'},
      {
        'windows': {
          ...json['windows'] as Map,
          'url': 'https://example.invalid/other',
        },
      },
      {'sha256': '0' * 64},
    ]) {
      expect(
        () => verifyRelease(UpdateInfo.fromJson({...json, ...patch})),
        throwsA(isA<InvalidRelease>()),
      );
    }
  });

  const signedFile = String.fromEnvironment('SIGNED_MANIFEST');
  if (signedFile.isNotEmpty) {
    test('真实安装包与本机签发的清单匹配', () async {
      final manifest = UpdateInfo.fromJson(
        jsonDecode(File(signedFile).readAsStringSync()),
      );
      await verifyInstaller(
        manifest,
        File('../release/号外-${manifest.version}.apk'),
        windows: false,
      );
      await verifyInstaller(
        manifest,
        File('../release/号外-${manifest.version}-x64.exe'),
        windows: true,
      );
    });
  }

  test('安装前按平台校验文件，拒绝内容变化', () async {
    final file = File('test/release_fixture.json');
    await expectLater(
      verifyInstaller(info, file, windows: true),
      throwsA(isA<InvalidRelease>()),
    );
    await expectLater(
      verifyInstaller(info, file, windows: false),
      throwsA(isA<InvalidRelease>()),
    );
  });
}
