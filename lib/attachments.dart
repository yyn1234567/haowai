import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';

const maxAttachments = 5;
const maxAttachmentBytes = 25 * 1024 * 1024;
final _fileId = RegExp(r'^[0-9a-f]{64}$');

class Attachment {
  const Attachment({required this.id, required this.name, required this.size});
  final String id;
  final String name;
  final int size;
  factory Attachment.fromJson(Map<String, dynamic> json) {
    final file = Attachment(
      id: json['id'] as String,
      name: json['name'] as String,
      size: json['size'] as int,
    );
    if (!_fileId.hasMatch(file.id) ||
        file.name.trim().isEmpty ||
        RegExp(r'[\\/\x00-\x1f]').hasMatch(file.name) ||
        file.size <= 0 ||
        file.size > maxAttachmentBytes) {
      throw const FormatException('附件信息无效');
    }
    return file;
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'size': size};
  @override
  bool operator ==(Object other) =>
      other is Attachment &&
      id == other.id &&
      name == other.name &&
      size == other.size;
  @override
  int get hashCode => Object.hash(id, name, size);
}

final attachmentStore = AttachmentStore();

class AttachmentStore {
  AttachmentStore({Directory? directory}) : _directory = directory;
  static const _channel = MethodChannel('board/files');
  final _downloads = <String, Future<File>>{};
  final _drafts = <Object, Set<String>>{};
  Set<String>? _keep;
  bool _picking = false;
  Timer? _timer;
  Directory? _directory;
  Future<Directory> _dir() async => _directory ??= await Directory(
    '${(await getApplicationSupportDirectory()).path}/attachments',
  ).create(recursive: true);

  Future<File> _local(Attachment item) async {
    if (!_fileId.hasMatch(item.id)) throw const FormatException('附件信息无效');
    return File('${(await _dir()).path}/${item.id}');
  }

  Future<bool> cached(Attachment item) async {
    final file = await _local(item);
    return await file.exists() && await file.length() == item.size;
  }

  void draft(Object owner, Iterable<Attachment>? files) {
    if (files == null) {
      _drafts.remove(owner);
    } else {
      _drafts[owner] = files.map((e) => e.id).toSet();
    }
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (_keep != null) {
      _timer = Timer(const Duration(milliseconds: 350), () => sweep(_keep!));
    }
  }

  void pauseCleanup() {
    _timer?.cancel();
    _keep = null;
  }

  Future<void> sweep(Set<String> keep) async {
    _timer?.cancel();
    _keep = keep;
    if (_picking) return;
    try {
      final dir = await _dir();
      await for (final entry in dir.list(followLinks: false)) {
        if (_picking || !identical(keep, _keep)) return;
        if (entry is Directory &&
            entry.uri.pathSegments.where((s) => s.isNotEmpty).last ==
                'preview') {
          await for (final preview in entry.list(followLinks: false)) {
            if (_picking || !identical(keep, _keep)) return;
            if (preview is! File) continue;
            final id = preview.uri.pathSegments.last.split('.').first;
            if (!_fileId.hasMatch(id) ||
                keep.contains(id) ||
                _drafts.values.any((ids) => ids.contains(id))) {
              continue;
            }
            try {
              await preview.delete();
            } on FileSystemException {
              continue;
            }
          }
        }
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        final id = name.split('.').first;
        if (_downloads.containsKey(id) ||
            (name == id &&
                (keep.contains(id) ||
                    _drafts.values.any((s) => s.contains(id))))) {
          continue;
        }
        try {
          await entry.delete();
        } on FileSystemException {
          continue;
        }
      }
    } catch (_) {}
  }

  Future<List<Attachment>> pick(int remaining) async {
    if (_picking || remaining < 1) return [];
    _picking = true;
    try {
      final result = await _channel.invokeListMethod<dynamic>('pickFiles', {
        'dir': (await _dir()).path,
        'max': remaining,
      });
      if (Platform.isWindows &&
          result != null &&
          result.isNotEmpty &&
          result.first is String) {
        return await _importWindowsFiles(result.cast<String>(), remaining);
      }
      return [
        for (final raw in result ?? [])
          Attachment.fromJson(Map<String, dynamic>.from(raw as Map)),
      ];
    } finally {
      _picking = false;
      _schedule();
    }
  }

  Future<List<Attachment>> _importWindowsFiles(
    List<String> paths,
    int remaining,
  ) async {
    if (paths.length > remaining) throw ApiException('最多可再选择 $remaining 个附件');
    final selected = <String, Attachment>{};
    final directory = await _dir();
    for (final path in paths) {
      final source = File(path);
      final size = await source.length();
      if (size > maxAttachmentBytes) throw ApiException('单个附件不能超过 25 MB');
      if (size == 0) throw ApiException('附件不能为空');
      final temp = File('${directory.path}/pick.tmp');
      try {
        await source.openRead(0, size).pipe(temp.openWrite());
        if (await temp.length() != size) throw ApiException('附件读取失败');
        final id = (await sha256.bind(temp.openRead()).first).toString();
        final item = Attachment(
          id: id,
          name: source.uri.pathSegments.last,
          size: size,
        );
        if (!await cached(item)) await temp.rename((await _local(item)).path);
        selected.putIfAbsent(id, () => item);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    }
    return selected.values.toList();
  }

  Future<HttpClientResponse> _request(
    HttpClient client,
    Api api,
    String method,
    Attachment item, [
    File? file,
  ]) async {
    final req = await client.openUrl(
      method,
      Uri.parse('${api.baseUrl}/api/files/${item.id}'),
    );
    req.followRedirects = false;
    req.headers.set('X-App-Key', kAppKey);
    if (api.memberToken != null) {
      req.headers.set('X-Member-Token', api.memberToken!);
    }
    if (file != null) {
      req.headers.contentType = ContentType.binary;
      req.contentLength = item.size;
      await req.addStream(file.openRead()).timeout(const Duration(minutes: 5));
    }
    final res = await req.close().timeout(const Duration(seconds: 90));
    if (res.statusCode >= 200 && res.statusCode < 300 ||
        method == 'HEAD' && res.statusCode == 404) {
      return res;
    }
    throw ApiException(
      res.statusCode == 404
          ? '附件不存在'
          : res.statusCode == 403
          ? '无权访问附件'
          : '附件传输失败（${res.statusCode}）',
      status: res.statusCode,
    );
  }

  Future<void> uploadAll(List<Attachment> files, {Api? api}) async {
    if (files.isEmpty) return;
    final server = api ?? appApi;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      for (final item in files) {
        final file = await _local(item);
        final check = await _request(client, server, 'HEAD', item);
        await check.drain<void>();
        if (check.statusCode != 404) continue;
        if (!await cached(item)) throw ApiException('附件不存在：${item.name}');
        final response = await _request(client, server, 'PUT', item, file);
        await response.drain<void>().timeout(const Duration(seconds: 30));
      }
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('附件上传失败');
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(Attachment item, void Function(double) progress) =>
      _downloads.putIfAbsent(
        item.id,
        () => _download(item, progress).whenComplete(() {
          _downloads.remove(item.id);
          _schedule();
        }),
      );

  Future<File> _download(
    Attachment item,
    void Function(double) progress,
  ) async {
    final file = await _local(item);
    if (await cached(item)) return file;
    final tmp = File('${file.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final response = await _request(client, appApi, 'GET', item);
      var received = 0;
      final sink = tmp.openWrite();
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 45)).map((bytes) {
            received += bytes.length;
            if (received > item.size) throw ApiException('附件大小不符');
            if (item.size > 0) progress(received / item.size);
            return bytes;
          }),
        );
      } finally {
        await sink.close();
      }
      if (received != item.size ||
          (await sha256.bind(tmp.openRead()).first).toString() != item.id) {
        throw ApiException('附件校验失败');
      }
      return await tmp.rename(file.path);
    } finally {
      client.close(force: true);
      if (await tmp.exists()) await tmp.delete();
    }
  }

  Future<void> open(Attachment item, File file, {required bool save}) async {
    await _channel.invokeMethod<bool>(save ? 'saveFile' : 'openFile', {
      'path': file.path,
      'name': item.name,
    });
  }
}
