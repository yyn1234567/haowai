import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart'
    show
        SHA256Digest,
        RSAPublicKey,
        RSASigner,
        PublicKeyParameter,
        RSASignature;

import 'model.dart';
import 'release_key.dart';

class InvalidRelease implements Exception {
  const InvalidRelease();

  @override
  String toString() => '更新校验失败';
}

void verifyRelease(UpdateInfo info) {
  final fields = [
    'haowai-v1',
    info.version,
    info.url,
    info.password,
    info.sha256,
    info.windowsUrl,
    info.windowsPassword,
    info.windowsSha256,
    info.website,
    info.notes,
  ];
  final digest = RegExp(r'^[0-9a-f]{64}$');
  if (!digest.hasMatch(info.sha256) ||
      !digest.hasMatch(info.windowsSha256) ||
      info.signature.length != 512) {
    throw const InvalidRelease();
  }
  try {
    final modulus = base64Decode(releaseModulus)
        .fold<BigInt>(BigInt.zero, (n, b) => (n << 8) | BigInt.from(b));
    final key = RSAPublicKey(modulus, BigInt.from(65537));
    final verifier = RSASigner(SHA256Digest(), '0609608648016503040201')
      ..init(false, PublicKeyParameter<RSAPublicKey>(key));
    final data = fields.map((s) => base64Encode(utf8.encode(s))).join('.');
    if (verifier.verifySignature(
      Uint8List.fromList(ascii.encode(data)),
      RSASignature(base64Decode(info.signature)),
    )) {
      return;
    }
  } catch (_) {
    throw const InvalidRelease();
  }
  throw const InvalidRelease();
}

Future<void> verifyInstaller(
  UpdateInfo info,
  File file, {
  required bool windows,
}) async {
  verifyRelease(info);
  try {
    final hash = await sha256.bind(file.openRead()).first;
    if (hash.toString() == (windows ? info.windowsSha256 : info.sha256)) return;
  } on FileSystemException {
    throw const InvalidRelease();
  }
  throw const InvalidRelease();
}
