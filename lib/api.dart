import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'model.dart';

// 正式包走线上地址；--dart-define=SERVER=... 可在电脑上联调
const kDefaultServer = String.fromEnvironment(
  'SERVER',
  defaultValue: 'https://api.yyn123.cn',
);

// 客户端和服务端共享的访问 key，构建时用 --dart-define=APP_KEY 注入
const kAppKey = String.fromEnvironment('APP_KEY');

// 全局唯一实例；页面也各自持有同一个 baseUrl 的 Api
final appApi = Api(kDefaultServer);

String _imageContentType(String name) {
  if (name.endsWith('.png')) return 'image/png';
  if (name.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

// 接口异常。status 是 HTTP 状态码，401 时用来判断要不要重新输密码
class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;
  final int? status;

  @override
  String toString() => message;
}

// 服务端返回的一条公告（含同步元数据）
class RemoteBlock {
  const RemoteBlock({
    required this.id,
    required this.block,
    required this.version,
    required this.updatedAt,
    required this.updatedBy,
    required this.deleted,
  });

  final String id;
  final Block? block;
  final int version;
  final int updatedAt;
  final String updatedBy;
  final bool deleted;

  factory RemoteBlock.fromJson(Map<String, dynamic> j) {
    final deleted = (j['deleted'] as bool?) ?? false;
    return RemoteBlock(
      id: (j['id'] as String?) ?? '',
      block: deleted ? null : Block.fromJson(j),
      version: (j['version'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      updatedBy: (j['updated_by'] as String?) ?? '',
      deleted: deleted,
    );
  }
}

class PullData {
  const PullData({
    required this.items,
    required this.rev,
    required this.epoch,
    required this.full,
    required this.now,
  });

  final List<RemoteBlock> items;
  final int rev;
  final String epoch;
  final bool full;
  final int now;
}

// 写入结果：conflict=true 时 item 是服务端当前行，由客户端决定谁赢
class PutOutcome {
  const PutOutcome({required this.conflict, this.item, this.version = 0});

  final bool conflict;
  final RemoteBlock? item;
  final int version;
}

class DeleteOutcome {
  const DeleteOutcome({required this.conflict, this.item, this.version = 0});

  final bool conflict;
  final RemoteBlock? item;
  final int version;
}

// 首页弹窗
class PopupItem {
  const PopupItem({
    required this.id,
    required this.body,
    required this.createdAt,
  });

  final String id;
  final String body;
  final int createdAt;

  factory PopupItem.fromJson(Map<String, dynamic> j) => PopupItem(
    id: (j['id'] as String?) ?? '',
    body: (j['body'] as String?) ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
  );
}

// 后端接口
class Api {
  Api(this.baseUrl, {http.Client? client}) : _client = client ?? http.Client();

  // 形如 http://yyn123.cn:8845；运行期可改，见 server_config.dart
  String baseUrl;
  final http.Client _client;

  // 切换服务器只改这个字段，不替换实例：已持有 appApi 的页面和缓存会自动跟上
  void setBaseUrl(String url) {
    baseUrl = url;
  }

  // 临时创建的 Api（比如测速）用完要关掉底层连接池。
  void close() {
    _client.close();
  }

  static const _timeout = Duration(seconds: 12);
  static const _uploadTimeout = Duration(seconds: 30);

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  Map<String, String> _headers({bool json = false}) => {
    'X-App-Key': kAppKey,
    if (json) 'Content-Type': 'application/json; charset=utf-8',
  };

  // 解析响应体，不关心状态码；状态码由调用方判断
  dynamic _body(http.Response r) {
    final text = utf8.decode(r.bodyBytes);
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      if (r.statusCode >= 200 && r.statusCode < 300) {
        throw ApiException('服务器返回了看不懂的内容');
      }
      return null;
    }
  }

  Never _fail(http.Response r, dynamic data) {
    final msg = (data is Map && data['error'] is String)
        ? data['error'] as String
        : '请求失败（${r.statusCode}）';
    throw ApiException(msg, status: r.statusCode);
  }

  bool _ok(http.Response r) => r.statusCode >= 200 && r.statusCode < 300;

  Future<http.Response> _send(
    Future<http.Response> Function() f, {
    Duration timeout = _timeout,
  }) async {
    try {
      return await f().timeout(timeout);
    } on TimeoutException {
      throw ApiException('连接超时，请检查网络');
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException('无法连接服务器');
    }
  }

  // ---------- 公告 ----------

  // 增量拉取；items 里包含墓碑
  Future<PullData> pull({required int since, required String epoch}) async {
    final e = Uri.encodeQueryComponent(epoch);
    final r = await _send(
      () => _client.get(
        _u('/api/blocks?since=$since&epoch=$e'),
        headers: _headers(),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    if (data is! Map<String, dynamic>) {
      throw ApiException('服务器返回了看不懂的内容');
    }
    final raw = (data['items'] as List?) ?? const [];
    final items = raw
        .whereType<Map>()
        .map((e) => RemoteBlock.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    return PullData(
      items: items,
      rev: (data['rev'] as num?)?.toInt() ?? 0,
      epoch: (data['epoch'] as String?) ?? '',
      full: (data['full'] as bool?) ?? false,
      now:
          (data['now'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
  }

  // 按 id 写入；baseVersion 是本地已知的服务端版本，0 表示还没上传过
  Future<PutOutcome> putBlock(
    Block block, {
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    final body = <String, dynamic>{
      ...block.toJson(),
      'base_version': baseVersion,
      'updated_at': updatedAt,
      'updated_by': updatedBy,
    };
    final r = await _send(
      () => _client.put(
        _u('/api/blocks/${block.id}'),
        headers: _headers(json: true),
        body: jsonEncode(body),
      ),
    );
    final data = _body(r);
    RemoteBlock? item;
    if (data is Map && data['item'] is Map) {
      item = RemoteBlock.fromJson(
        Map<String, dynamic>.from(data['item'] as Map),
      );
    }
    if (r.statusCode == 409) {
      return PutOutcome(conflict: true, item: item);
    }
    if (!_ok(r)) _fail(r, data);
    return PutOutcome(
      conflict: false,
      item: item,
      version:
          (item?.version ??
              (data is Map ? (data['version'] as num?)?.toInt() : 0)) ??
          0,
    );
  }

  Future<DeleteOutcome> deleteBlock(
    String id, {
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    final u = _u(
      '/api/blocks/$id?base_version=$baseVersion'
      '&updated_at=$updatedAt&updated_by=${Uri.encodeQueryComponent(updatedBy)}',
    );
    final r = await _send(() => _client.delete(u, headers: _headers()));
    final data = _body(r);
    RemoteBlock? item;
    if (data is Map && data['item'] is Map) {
      item = RemoteBlock.fromJson(
        Map<String, dynamic>.from(data['item'] as Map),
      );
    }
    if (r.statusCode == 409) {
      return DeleteOutcome(conflict: true, item: item);
    }
    if (!_ok(r)) _fail(r, data);
    return DeleteOutcome(
      conflict: false,
      item: item,
      version: (data is Map ? (data['version'] as num?)?.toInt() : 0) ?? 0,
    );
  }

  // ---------- 首页弹窗 ----------

  // 拉这台设备还没确认过的弹窗，服务端按发布时间从早到晚给
  Future<List<PopupItem>> popups({required String device}) async {
    final r = await _send(
      () => _client.get(
        _u('/api/popups?device=${Uri.encodeQueryComponent(device)}'),
        headers: _headers(),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    final raw = (data is Map ? data['items'] : null) as List? ?? const [];
    return raw
        .whereType<Map>()
        .map((e) => PopupItem.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  // 上报已读；服务端按设备去重
  Future<void> markPopupRead(String id, {required String device}) async {
    final r = await _send(
      () => _client.post(
        _u('/api/popups/$id/read'),
        headers: _headers(json: true),
        body: jsonEncode({'device': device}),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  // ---------- 健康 / 版本 ----------

  Future<HealthInfo> health() async {
    final r = await _send(
      () => _client.get(_u('/api/health'), headers: _headers()),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    if (data is! Map<String, dynamic>) throw ApiException('服务器返回了看不懂的内容');
    return HealthInfo.fromJson(data);
  }

  // 最新发布信息（需要 X-App-Key；没有发布过返回 null）
  Future<UpdateInfo?> release() async {
    final r = await _send(
      () => _client.get(_u('/api/release'), headers: _headers()),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    if (data is! Map) return null;
    final raw = data['release'];
    if (raw is! Map) return null;
    final info = UpdateInfo.fromJson(Map<String, dynamic>.from(raw));
    if (info.version.isEmpty || info.url.isEmpty) return null;
    return info;
  }

  // ---------- 图片 ----------

  // 上传一张图；文件名是内容哈希，重复上传天然幂等
  Future<void> putImage(String name, Uint8List bytes) async {
    final r = await _send(
      () => _client.put(
        _u('/api/images/$name'),
        headers: {
          'X-App-Key': kAppKey,
          'Content-Type': _imageContentType(name),
        },
        body: bytes,
      ),
      timeout: _uploadTimeout,
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<Uint8List> fetchImage(String name) async {
    final r = await _send(
      () => _client.get(_u('/api/images/$name'), headers: _headers()),
      timeout: _uploadTimeout,
    );
    if (!_ok(r)) throw ApiException('图片下载失败');
    return r.bodyBytes;
  }
}
