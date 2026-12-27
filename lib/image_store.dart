import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'theme.dart';

// 公告图片的本地库
class ImageStore {
  ImageStore._();

  static final instance = ImageStore._();

  static const _maxEntries = 32;
  static const _maxBytes = 48 * 1024 * 1024;
  static const _uploadedKey = 'uploaded_images_v1';
  static const _maxUploaded = 2000;

  // 服务端和客户端都用十六进制文件名；老的 10 位名字继续有效
  static final _nameRe = RegExp(r'^[0-9a-f]{10,32}\.(jpg|png|webp)$');

  final _mem = <String, Uint8List>{};
  final _order = <String>[];
  final _inflight = <String, Future<Uint8List?>>{};
  final Set<String> _uploaded = <String>{};
  Future<void>? _uploadedLoading;
  int _bytes = 0;
  Directory? _dir;

  String _key(Api api, String name) => '${api.baseUrl}|$name';

  Future<void> _ensureUploadedLoaded() => _uploadedLoading ??= _readUploaded();

  Future<void> _readUploaded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_uploadedKey) ?? const [];
      _uploaded.addAll(saved);
      while (_uploaded.length > _maxUploaded) {
        _uploaded.remove(_uploaded.first);
      }
    } catch (_) {}
  }

  Future<bool> isUploaded(Api api, String name) async {
    await _ensureUploadedLoaded();
    return _uploaded.contains(_key(api, name));
  }

  Future<void> markUploaded(Api api, String name) async {
    await _ensureUploadedLoaded();
    if (!_uploaded.add(_key(api, name))) return;
    while (_uploaded.length > _maxUploaded) {
      _uploaded.remove(_uploaded.first);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_uploadedKey, _uploaded.toList());
    } catch (_) {}
  }

  Future<Directory?> _dirOrCreate() async {
    try {
      final cached = _dir;
      if (cached != null) {
        if (await cached.exists()) return cached;
        await cached.create(recursive: true);
        return cached;
      }
      final docs = await (Platform.isWindows
          ? getApplicationSupportDirectory()
          : getApplicationDocumentsDirectory());
      final dir = Directory('${docs.path}${Platform.pathSeparator}images');
      if (!await dir.exists()) await dir.create(recursive: true);
      _dir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  // 把刚选中的图片写进本地库，返回内容哈希文件名
  Future<String> saveLocal(Uint8List bytes) async {
    final name =
        '${sha256.convert(bytes).toString().substring(0, 16)}'
        '${extFor(bytes)}';
    final dir = await _dirOrCreate();
    if (dir == null) throw const FileSystemException('图片目录不可用');
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    if (!await file.exists()) {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
    }
    _put(_key(appApi, name), bytes);
    return name;
  }

  // 只读本地文件；没有就返回 null（用于上传前判断哪些图还没传）
  Future<Uint8List?> readLocal(String name) async {
    if (!_nameRe.hasMatch(name)) return null;
    try {
      final dir = await _dirOrCreate();
      if (dir == null) return null;
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  // 取图片字节：内存 → 本地文件 → 网络。网络失败返回 null
  Future<Uint8List?> get(Api api, String name) {
    final key = _key(api, name);
    final hit = _mem[key];
    if (hit != null) {
      _touch(key);
      return Future.value(hit);
    }
    final running = _inflight[key];
    if (running != null) return running;

    final task = _load(api, name, key);
    _inflight[key] = task;
    return task.whenComplete(() => _inflight.remove(key));
  }

  Future<Uint8List?> _load(Api api, String name, String key) async {
    final safe = _nameRe.hasMatch(name);

    if (safe) {
      final local = await readLocal(name);
      if (local != null) {
        _put(key, local);
        return local;
      }
    }

    Uint8List bytes;
    try {
      bytes = await api.fetchImage(name);
    } catch (_) {
      return null;
    }
    _put(key, bytes);

    if (safe) {
      try {
        final dir = await _dirOrCreate();
        if (dir != null) {
          final file = File('${dir.path}${Platform.pathSeparator}$name');
          if (!await file.exists()) {
            final tmp = File('${file.path}.tmp');
            await tmp.writeAsBytes(bytes, flush: true);
            await tmp.rename(file.path);
          }
        }
      } catch (_) {
        // 写盘失败不影响这次显示
      }
    }
    return bytes;
  }

  // 清理没有被任何未删除公告引用、且超过保护期的本地图片
  Future<int> sweep(
    Set<String> referenced, {
    Duration minAge = const Duration(hours: 24),
    bool Function()? stillValid,
  }) async {
    final dir = await _dirOrCreate();
    if (dir == null) return 0;
    final cutoff = DateTime.now().subtract(minAge);
    var removed = 0;
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.path.split(Platform.pathSeparator).last;
        if (!_nameRe.hasMatch(name)) continue;
        if (referenced.contains(name)) continue;
        final stat = await e.stat();
        if (stat.modified.isAfter(cutoff)) continue;
        if (stillValid != null && !stillValid()) break;
        try {
          await e.delete();
          removed++;
          _evict(_key(appApi, name));
        } catch (_) {}
      }
    } catch (_) {}
    return removed;
  }

  void _put(String key, Uint8List bytes) {
    if (_mem.containsKey(key)) {
      _touch(key);
      return;
    }
    _mem[key] = bytes;
    _order.add(key);
    _bytes += bytes.length;
    while (_order.length > _maxEntries || _bytes > _maxBytes) {
      final old = _order.removeAt(0);
      final removed = _mem.remove(old);
      if (removed != null) _bytes -= removed.length;
    }
  }

  void _touch(String key) {
    if (_order.remove(key)) _order.add(key);
  }

  void _evict(String key) {
    final removed = _mem.remove(key);
    if (removed == null) return;
    _order.remove(key);
    _bytes -= removed.length;
  }

  static String extFor(Uint8List data) {
    if (data.length >= 12 &&
        String.fromCharCodes(data, 0, 4) == 'RIFF' &&
        String.fromCharCodes(data, 8, 12) == 'WEBP') {
      return '.webp';
    }
    if (data.length >= 8 &&
        data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      return '.png';
    }
    return '.jpg';
  }
}

// 从本地库取原始字节，保存到相册/文件时用
Future<Uint8List> loadImageBytes(Api api, String name) async {
  final bytes = await ImageStore.instance.get(api, name);
  if (bytes == null) throw StateError('图片加载失败');
  return bytes;
}

// 先查本地、没有再下载的 ImageProvider
@immutable
class CachedImageProvider extends ImageProvider<CachedImageProvider> {
  const CachedImageProvider(this.api, this.name);

  final Api api;
  final String name;

  @override
  Future<CachedImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CachedImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    CachedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1,
      debugLabel: key.name,
    );
  }

  Future<ui.Codec> _loadAsync(
    CachedImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    final bytes = await ImageStore.instance.get(key.api, key.name);
    if (bytes == null) throw StateError('图片加载失败');
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is CachedImageProvider &&
      other.api.baseUrl == api.baseUrl &&
      other.name == name;

  @override
  int get hashCode => Object.hash(api.baseUrl, name);
}

// 统一图片组件：加载中显示占位块，失败显示破图图标
class CachedImage extends StatelessWidget {
  const CachedImage({
    super.key,
    required this.api,
    required this.name,
    this.fit,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.placeholderHeight,
  });

  final Api api;
  final String name;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;

  final double? placeholderHeight;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    Widget placeholder({bool broken = false}) => Container(
      width: width,
      height: height ?? placeholderHeight,
      color: colors.imagePlaceholder,
      alignment: Alignment.center,
      child: broken
          ? Icon(Icons.broken_image_outlined, size: 22, color: colors.meta)
          : null,
    );

    return Image(
      image: ResizeImage.resizeIfNeeded(
        cacheWidth,
        cacheHeight,
        CachedImageProvider(api, name),
      ),
      fit: fit,
      width: width,
      height: height,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        return placeholder();
      },
      errorBuilder: (context, error, stack) => placeholder(broken: true),
    );
  }
}
