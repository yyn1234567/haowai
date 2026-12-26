import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'lanzou.dart';
import 'model.dart';

// 检查更新 + 下载安装包
class UpdateService {
  UpdateService(this.api);

  final Api api;

  // 启动时清理上次留下的安装包
  static Future<void> cleanupCache() async {
    try {
      final cache = await getTemporaryDirectory();
      final dir = Directory('${cache.path}/update');
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  // 请求最新版本信息（没有发布过就返回 null）
  Future<UpdateInfo?> latest() => api.release();

  // 下载更新包到缓存目录，返回文件。进度通过 onProgress 回调
  Future<File> download(
    UpdateInfo info, {
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final cache = await getTemporaryDirectory();
    final dir = Directory('${cache.path}/update');
    if (!await dir.exists()) await dir.create(recursive: true);

    final safeVersion = info.version.replaceAll(
      RegExp(r'[^0-9A-Za-z._-]'),
      '_',
    );
    final extension = Platform.isWindows ? 'exe' : 'apk';
    final file = File('${dir.path}/haowai-$safeVersion.$extension');
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }

    final resolver = LanzouResolver(log: (m) => debugPrint('lz: $m'));
    try {
      final direct = await resolver.resolve(
        info.downloadUrl,
        info.downloadPassword,
      );
      await resolver.download(
        direct,
        file,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
    } finally {
      resolver.close();
    }

    // APK 是 zip，Windows 安装程序是 PE 文件。两者都用文件头确认下载没有被网页替换。
    final raf = await file.open();
    try {
      final head = await raf.read(2);
      final valid = Platform.isWindows
          ? head.length >= 2 && head[0] == 0x4D && head[1] == 0x5A
          : head.length >= 2 && head[0] == 0x50 && head[1] == 0x4B;
      if (!valid) {
        throw LanzouException('下载到的不是安装包，可能被网络拦截了');
      }
    } finally {
      await raf.close();
    }
    if (await file.length() < 1024 * 1024) {
      throw LanzouException('安装包不完整（只有 ${await file.length()} 字节）');
    }
    return file;
  }
}
