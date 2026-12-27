import 'dart:async';
import 'dart:io' show Platform;
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'model.dart';
import 'sync_revisions.dart';
import 'sync_metrics.dart';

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

bool isConnectionFailure(String? message) {
  if (message == null || message.isEmpty) return false;
  return message.contains('无法连接服务器') || message.contains('连接超时');
}

// 接口异常。status 是 HTTP 状态码，401 时用来判断要不要重新登录
class ApiException implements Exception {
  ApiException(this.message, {this.status, this.data});
  final String message;
  final int? status;

  // 服务端返回的原始 JSON（部分错误带 code / old_username 等结构化信息）
  final Map<String, dynamic>? data;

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
    this.announcementId = '',
    this.groupId = '',
    this.authorId = '',
    this.author = '',
    this.allowOthers = true,
    this.originId = '',
    this.groupName = '',
    this.updatedByName = '',
    this.createdAt = 0,
  });

  final String id;
  final Block? block;
  final int version;
  final int updatedAt;
  final String updatedBy;
  final bool deleted;
  final String announcementId;
  final String groupId;
  final String authorId;
  final String author;
  final bool allowOthers;
  final String originId;
  final String groupName;
  final String updatedByName;
  final int createdAt;

  factory RemoteBlock.fromJson(Map<String, dynamic> j) {
    final deleted = (j['deleted'] as bool?) ?? false;
    final aid = (j['announcement_id'] as String?) ?? '';
    final id = (j['id'] as String?) ?? '';
    return RemoteBlock(
      id: id,
      announcementId: aid.isNotEmpty ? aid : id,
      block: deleted ? null : Block.fromJson(j),
      version: (j['version'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      updatedBy: (j['updated_by'] as String?) ?? '',
      deleted: deleted,
      groupId: (j['group_id'] as String?) ?? '',
      authorId: (j['author_id'] as String?) ?? '',
      author: (j['author'] as String?) ?? '',
      allowOthers: (j['allow_others'] as bool?) ?? true,
      originId: (j['origin_id'] as String?) ?? '',
      groupName: (j['group_name'] as String?) ?? '',
      updatedByName: (j['updated_by_name'] as String?) ?? '',
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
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
    required this.kind,
    required this.createdAt,
    this.read = false,
    this.saved = false,
  });

  final String id;
  final String body;

  // normal / important
  final String kind;
  final int createdAt;
  final bool read;
  final bool saved;

  bool get important => kind != 'normal';

  @override
  bool operator ==(Object other) =>
      other is PopupItem &&
      other.id == id &&
      other.body == body &&
      other.kind == kind &&
      other.createdAt == createdAt &&
      other.read == read &&
      other.saved == saved;

  @override
  int get hashCode => Object.hash(id, body, kind, createdAt, read, saved);

  PopupItem markedRead({bool? saved}) => PopupItem(
    id: id,
    body: body,
    kind: kind,
    createdAt: createdAt,
    read: true,
    saved: saved ?? this.saved,
  );

  factory PopupItem.fromJson(Map<String, dynamic> j) => PopupItem(
    id: (j['id'] as String?) ?? '',
    body: (j['body'] as String?) ?? '',
    kind: (j['kind'] as String?) ?? 'important',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    read: (j['read'] as bool?) ?? false,
    saved: j['saved'] == true,
  );
}

// 后端接口
class Api {
  Api(this.baseUrl, {http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  // 一个地址，运行期可改，见 server_config.dart
  String baseUrl;
  http.Client _client;
  final bool _ownsClient;
  int _active = 0;
  bool _resetPending = false;

  // 登录后由 AccountStore 写入；离线状态保持 null
  String? memberToken;

  // 切换服务器只改这个字段，不替换实例：已持有 appApi 的页面和缓存会自动跟上
  void setBaseUrl(String url) {
    baseUrl = url;
  }

  // 临时创建的 Api（比如测速）用完要关掉底层连接池
  void close() {
    _client.close();
  }

  void _resetClient() {
    if (!_ownsClient) return;
    try {
      _client.close();
    } catch (_) {}
    _client = http.Client();
  }

  static const _timeout = Duration(seconds: 12);
  static const _uploadTimeout = Duration(seconds: 30);

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  Map<String, String> _headers({bool json = false}) => {
    'X-App-Key': kAppKey,
    if (memberToken != null && memberToken!.isNotEmpty)
      'X-Member-Token': memberToken!,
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
    throw ApiException(
      msg,
      status: r.statusCode,
      data: data is Map ? Map<String, dynamic>.from(data) : null,
    );
  }

  bool _ok(http.Response r) => r.statusCode >= 200 && r.statusCode < 300;

  Future<http.Response> _send(
    Future<http.Response> Function() f, {
    Duration timeout = _timeout,
  }) async {
    // 没有注入 APP_KEY 的包，服务端对每个请求都只会回“未授权”
    if (kAppKey.trim().isEmpty) {
      throw ApiException('安装包缺少访问密钥，请重新安装');
    }
    _active++;
    final metrics = SyncMetrics.current;
    metrics?.requests++;
    var success = false;
    try {
      final response = await f().timeout(timeout);
      success = _ok(response);
      metrics?.bytes += response.bodyBytes.length;
      return response;
    } on TimeoutException {
      _resetPending = true;
      throw ApiException('连接超时，请检查网络');
    } on ApiException {
      rethrow;
    } catch (_) {
      _resetPending = true;
      throw ApiException('无法连接服务器');
    } finally {
      if (!success) metrics?.failed = true;
      _active--;
      if (_active == 0 && _resetPending) {
        _resetPending = false;
        _resetClient();
      }
    }
  }

  Map<String, dynamic> _map(http.Response r) {
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    if (data is! Map) throw ApiException('服务器返回了看不懂的内容');
    return Map<String, dynamic>.from(data);
  }

  // ---------- 登录 / 群组 ----------

  static String get _platform => Platform.isWindows ? 'windows' : 'android';

  Future<Map<String, dynamic>> _pairRequest(
    String endpoint,
    String device, {
    String? code,
  }) async {
    return _map(
      await _send(
        () => _client.post(
          _u('/api/account/$endpoint'),
          headers: _headers(json: true),
          body: jsonEncode({
            'platform': _platform,
            'device': device,
            'code': ?code,
          }),
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> createPairCode(String device) =>
      _pairRequest('pair-code', device);
  Future<Map<String, dynamic>> pairDevice(String device, String code) =>
      _pairRequest('pair', device, code: code);

  // 登录；返回 token 和群组列表
  Future<Map<String, dynamic>> session({
    required String name,
    required String nickname,
    required String device,
  }) async {
    final r = await _send(
      () => _client.post(
        _u('/api/session'),
        headers: _headers(json: true),
        body: jsonEncode({
          'name': name,
          'nickname': nickname,
          'platform': _platform,
          'device': device,
        }),
      ),
    );
    return _map(r);
  }

  // 老账号升级后补绑当前手机；换设备会被服务端拒绝
  Future<void> bindDevice(String device) async {
    final r = await _send(
      () => _client.post(
        _u('/api/account/device'),
        headers: _headers(json: true),
        body: jsonEncode({'device': device, 'platform': _platform}),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<String> renameMember(String username) async {
    final r = await _send(
      () => _client.post(
        _u('/api/account/username'),
        headers: _headers(json: true),
        body: jsonEncode({'username': username}),
      ),
    );
    final data = _map(r);
    return (data['username'] as String?) ?? username;
  }

  Future<Map<String, dynamic>> groups() async {
    final r = await _send(
      () => _client.get(_u('/api/groups'), headers: _headers()),
    );
    return _map(r);
  }

  Future<Map<String, dynamic>> createGroup(String name) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups'),
        headers: _headers(json: true),
        body: jsonEncode({'name': name}),
      ),
    );
    return _map(r);
  }

  Future<Map<String, dynamic>> updateGroupInvites(
    String groupId, {
    List<String> add = const [],
    List<String> cancel = const [],
    List<String> names = const [],
  }) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups/$groupId/invites'),
        headers: _headers(json: true),
        body: jsonEncode({
          'add': add,
          'cancel': cancel,
          if (names.isNotEmpty) 'names': names,
        }),
      ),
    );
    return _map(r);
  }

  Future<void> respondInvite(String groupId, {required bool accept}) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups/$groupId/invites/respond'),
        headers: _headers(json: true),
        body: jsonEncode({'accept': accept}),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> removeGroupMember(String groupId, String memberId) async {
    final r = await _send(
      () => _client.delete(
        _u('/api/groups/$groupId/members/$memberId'),
        headers: _headers(),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> markMessagesRead() async {
    final r = await _send(
      () => _client.post(
        _u('/api/messages/read'),
        headers: _headers(json: true),
        body: '{}',
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> deleteMessage(String kind, String id) async {
    final r = await _send(
      () => _client.post(
        _u('/api/messages/delete'),
        headers: _headers(json: true),
        body: jsonEncode({'kind': kind, 'id': id}),
      ),
    );
    if (!_ok(r)) _fail(r, _body(r));
  }

  Future<void> clearMessages() async {
    final r = await _send(
      () => _client.post(
        _u('/api/messages/clear'),
        headers: _headers(json: true),
        body: '{}',
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> approveGroup(String id, String memberId) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups/$id/requests/$memberId/approve'),
        headers: _headers(json: true),
        body: '{}',
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> rejectGroup(String id, String memberId) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups/$id/requests/$memberId/reject'),
        headers: _headers(json: true),
        body: '{}',
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> setGroupVisible(String id, bool visible) async {
    final r = await _send(
      () => _client.put(
        _u('/api/groups/$id/visible'),
        headers: _headers(json: true),
        body: jsonEncode({'visible': visible}),
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> leaveGroup(String id) async {
    final r = await _send(
      () => _client.post(
        _u('/api/groups/$id/leave'),
        headers: _headers(json: true),
        body: '{}',
      ),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  Future<void> dissolveGroup(String id) async {
    final r = await _send(
      () => _client.delete(_u('/api/groups/$id'), headers: _headers()),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
  }

  // ---------- 公告 ----------

  SyncRevisions? syncRevisions;

  Future<Map<String, PullData>> pullAll({
    required Map<String, int> cursors,
    required String epoch,
  }) async {
    syncRevisions = null;
    final c = Uri.encodeQueryComponent(jsonEncode(cursors));
    final e = Uri.encodeQueryComponent(epoch);
    final r = await _send(
      () =>
          _client.get(_u('/api/sync?cursors=$c&epoch=$e'), headers: _headers()),
    );
    final data = _body(r);
    if (!_ok(r)) _fail(r, data);
    if (data is! Map<String, dynamic>) {
      throw ApiException('服务器返回了看不懂的内容');
    }
    final rawItems = (data['items'] as List?) ?? const [];
    if (rawItems.isNotEmpty) SyncMetrics.current?.changed = true;
    final items = rawItems
        .whereType<Map>()
        .map((e) => RemoteBlock.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    final revsRaw = data['revs'];
    final fullRaw = data['full'];
    final epochOut = (data['epoch'] as String?) ?? '';
    final now =
        (data['now'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    syncRevisions = SyncRevisions.parse(data);
    final byGroup = <String, List<RemoteBlock>>{};
    for (final item in items) {
      (byGroup[item.groupId] ??= []).add(item);
    }
    final out = <String, PullData>{};
    for (final group in cursors.keys) {
      if (revsRaw is! Map || !revsRaw.containsKey(group)) continue;
      out[group] = PullData(
        items: byGroup[group] ?? const [],
        rev: (revsRaw[group] as num?)?.toInt() ?? 0,
        epoch: epochOut,
        full: fullRaw is Map && fullRaw[group] == true,
        now: now,
      );
    }
    return out;
  }

  // 按服务端 id 写入某个群；baseVersion 是这个群里的已知版本，0 表示新行
  Future<PutOutcome> putBlock(
    Block block, {
    required String remoteId,
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
    String originId = '',
    String announcementId = '',
  }) async {
    final body = <String, dynamic>{
      ...block.toJson(),
      'group_id': groupId,
      'base_version': baseVersion,
      'updated_at': updatedAt,
      'updated_by': updatedBy,
      if (announcementId.isNotEmpty) 'announcement_id': announcementId,
      if (originId.isNotEmpty) 'origin_id': originId,
    };
    body['operation_id'] = sha256
        .convert(utf8.encode(jsonEncode([remoteId, body])))
        .toString();
    final r = await _send(
      () => _client.put(
        _u('/api/blocks/$remoteId'),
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
    required String groupId,
    required int baseVersion,
    required int updatedAt,
    required String updatedBy,
  }) async {
    final operation = sha256.convert(
      utf8.encode(jsonEncode(['delete', id, groupId, baseVersion, updatedBy])),
    );
    final u = _u(
      '/api/blocks/$id?operation_id=$operation&group=${Uri.encodeQueryComponent(groupId)}'
      '&base_version=$baseVersion'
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
  Future<List<PopupItem>> popups({
    required String device,
    bool inbox = false,
  }) async {
    final r = await _send(
      () => _client.get(
        _u(
          '/api/popups?device=${Uri.encodeQueryComponent(device)}'
          '${inbox ? '&inbox=1' : ''}',
        ),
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

  Future<void> savePopup(String id, {required String device}) async {
    final r = await _send(
      () => _client.post(
        _u('/api/popups/$id/save'),
        headers: _headers(json: true),
        body: jsonEncode({'device': device}),
      ),
    );
    if (!_ok(r)) _fail(r, _body(r));
  }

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
          if (memberToken != null) 'X-Member-Token': memberToken!,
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
