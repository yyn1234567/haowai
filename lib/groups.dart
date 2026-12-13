import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account.dart';
import 'api.dart';

// 一个群组在“我的群组”里的样子
class GroupInfo {
  const GroupInfo({
    required this.id,
    required this.name,
    required this.kind,
    this.creatorId = '',
    this.creator = '',
    this.role = 'member',
    this.visible = true,
    this.code = '',
    this.members = 0,
    this.memberNames = const [],
    this.createdAt = 0,
    this.joinedAt = 0,
    this.pending = false,
    this.joined = true,
  });

  final String id;
  final String name;

  // public / custom
  final String kind;
  final String creatorId;
  final String creator;
  final String role;
  final bool visible;

  // 只有群主拿得到
  final String code;
  final int members;

  // 群成员昵称，进来时服务端一起给
  final List<String> memberNames;

  final int createdAt;
  final int joinedAt;

  // 申请中 / 已加入；用于“发现”列表
  final bool pending;
  final bool joined;

  bool get isPublic => kind == 'public';
  bool get isOwner => role == 'owner';

  factory GroupInfo.fromJson(Map<String, dynamic> j) => GroupInfo(
    id: (j['id'] as String?) ?? '',
    name: (j['name'] as String?) ?? '',
    kind: (j['kind'] as String?) ?? 'custom',
    creatorId: (j['creator_id'] as String?) ?? '',
    creator: (j['creator'] as String?) ?? '',
    role: (j['role'] as String?) ?? 'member',
    visible: (j['visible'] as bool?) ?? true,
    code: (j['code'] as String?) ?? '',
    members: (j['members'] as num?)?.toInt() ?? 0,
    memberNames: ((j['member_names'] as List?) ?? const [])
        .whereType<String>()
        .toList(growable: false),
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    joinedAt: (j['joined_at'] as num?)?.toInt() ?? 0,
    pending: (j['pending'] as bool?) ?? false,
    joined: (j['joined'] as bool?) ?? true,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'creator_id': creatorId,
    'creator': creator,
    'role': role,
    'visible': visible,
    'code': code,
    'members': members,
    'member_names': memberNames,
    'created_at': createdAt,
    'joined_at': joinedAt,
    'pending': pending,
    'joined': joined,
  };
}

// 群里有人申请加入，群主处理
class JoinRequestItem {
  const JoinRequestItem({
    required this.groupId,
    required this.groupName,
    required this.memberId,
    required this.username,
    this.createdAt = 0,
  });

  final String groupId;
  final String groupName;
  final String memberId;
  final String username;
  final int createdAt;

  factory JoinRequestItem.fromJson(Map<String, dynamic> j) => JoinRequestItem(
    groupId: (j['group_id'] as String?) ?? '',
    groupName: (j['group_name'] as String?) ?? '',
    memberId: (j['member_id'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'group_id': groupId,
    'group_name': groupName,
    'member_id': memberId,
    'username': username,
    'created_at': createdAt,
  };
}

// 群组状态。服务端是事实源，本地只留一份缓存给启动和断网时显示。
class GroupStore extends ChangeNotifier {
  static const _cacheKey = 'groups_cache_v2';
  static const _watchKey = 'groups_pending_watch_v1';

  List<GroupInfo> _groups = const [];
  List<GroupInfo> _discover = const [];
  List<GroupInfo> _pending = const [];
  List<JoinRequestItem> _incoming = const [];
  bool _loaded = false;
  bool _loading = false;
  Future<void>? _loadingFuture;
  String? _error;

  // 上次快照里“申请中”的群：下次看到它变成已加入，就在首页提示已通过
  final Map<String, String> _pendingWatch = {};
  bool _watchLoaded = false;
  final List<GroupInfo> _recentApproved = [];

  List<GroupInfo> get groups => _groups;
  List<GroupInfo> get discover => _discover;
  List<GroupInfo> get pending => _pending;
  List<JoinRequestItem> get incoming => _incoming;
  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get error => _error;

  // 首页取走“已通过”的提示后清空，避免重复弹
  List<GroupInfo> takeApproved() {
    if (_recentApproved.isEmpty) return const [];
    final out = List<GroupInfo>.of(_recentApproved);
    _recentApproved.clear();
    return out;
  }

  GroupInfo? groupOf(String id) {
    for (final g in _groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  String nameOf(String id) => groupOf(id)?.name ?? '';

  List<GroupInfo> get visibleGroups =>
      _groups.where((g) => g.visible).toList(growable: false);

  List<String> get visibleIds =>
      _groups.where((g) => g.visible).map((g) => g.id).toList(growable: false);

  GroupInfo? get myGroup {
    for (final g in _groups) {
      if (g.isOwner) return g;
    }
    return null;
  }

  bool get canCreate => myGroup == null;

  Future<void> load({bool force = false}) {
    if (!accountStore.online) {
      _clear();
      _loaded = true;
      notifyListeners();
      return Future<void>.value();
    }
    // 已经有一次加载在跑：等它，别让调用方拿到“空群组”继续做绑定清理
    final running = _loadingFuture;
    if (running != null) return running;
    if (_loaded && !force) return Future<void>.value();
    final future = _load();
    _loadingFuture = future;
    return future.whenComplete(() => _loadingFuture = null);
  }

  Future<void> _load() async {
    await _ensureWatchLoaded();
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final raw = await appApi.groups();
      applyRaw(raw);
      await _saveCache();
    } on ApiException catch (e) {
      _error = e.message;
      if (_groups.isEmpty) await _loadCache();
    } catch (e) {
      _error = '$e';
      if (_groups.isEmpty) await _loadCache();
    }
    _loading = false;
    _loaded = true;
    notifyListeners();
  }

  // 登录接口已经带回群组数据时直接套用，省一次请求
  void applyRaw(Map<String, dynamic> raw) {
    final groups = (raw['groups'] as List?) ?? const [];
    final discover = (raw['discover'] as List?) ?? const [];
    final pending = (raw['pending'] as List?) ?? const [];
    final incoming = (raw['incoming'] as List?) ?? const [];
    _groups = groups
        .whereType<Map>()
        .map((e) => GroupInfo.fromJson(Map<String, dynamic>.from(e)))
        .where((g) => g.id.isNotEmpty)
        .toList(growable: false);
    _discover = discover
        .whereType<Map>()
        .map((e) => GroupInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    _pending = pending
        .whereType<Map>()
        .map((e) => GroupInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    _incoming = incoming
        .whereType<Map>()
        .map((e) => JoinRequestItem.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);

    // 上次申请中的群这次变成了已加入：记下来在首页提示
    for (final g in _groups) {
      if (_pendingWatch.containsKey(g.id)) {
        _recentApproved.add(g);
        _removeWatch(g.id);
      }
    }
    final pendingIds = {for (final g in _pending) g.id};
    _pendingWatch.removeWhere((id, _) => !pendingIds.contains(id));
    for (final g in _pending) {
      _pendingWatch[g.id] = g.name;
    }
    unawaited(_saveWatch());

    _loaded = true;
    notifyListeners();
  }

  Future<void> _ensureWatchLoaded() async {
    if (_watchLoaded) return;
    _watchLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_watchKey);
      if (raw == null || raw.isEmpty) return;
      final obj = jsonDecode(raw);
      if (obj is! Map) return;
      obj.forEach((k, v) {
        if (k is String && v is String) _pendingWatch[k] = v;
      });
    } catch (_) {}
  }

  Future<void> _saveWatch() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_watchKey, jsonEncode(_pendingWatch));
    } catch (_) {}
  }

  void _removeWatch(String id) => _pendingWatch.remove(id);

  Future<void> create(String name) async {
    await appApi.createGroup(name);
    await load(force: true);
  }

  Future<GroupInfo> lookup(String code) async {
    final raw = await appApi.lookupGroup(code);
    final g = (raw['group'] as Map?) ?? const {};
    return GroupInfo.fromJson(Map<String, dynamic>.from(g));
  }

  Future<void> requestJoin(String id, {String code = ''}) async {
    await appApi.requestGroup(id, code: code);
    await load(force: true);
  }

  Future<void> approve(JoinRequestItem item) async {
    await appApi.approveGroup(item.groupId, item.memberId);
    await load(force: true);
  }

  Future<void> reject(JoinRequestItem item) async {
    await appApi.rejectGroup(item.groupId, item.memberId);
    await load(force: true);
  }

  Future<void> setVisible(String id, bool visible) async {
    final i = _groups.indexWhere((g) => g.id == id);
    if (i >= 0) {
      final old = _groups[i];
      final next = List<GroupInfo>.of(_groups);
      next[i] = GroupInfo(
        id: old.id,
        name: old.name,
        kind: old.kind,
        creatorId: old.creatorId,
        creator: old.creator,
        role: old.role,
        visible: visible,
        code: old.code,
        members: old.members,
        memberNames: old.memberNames,
        createdAt: old.createdAt,
        joinedAt: old.joinedAt,
      );
      _groups = List.unmodifiable(next);
      notifyListeners();
    }
    try {
      await appApi.setGroupVisible(id, visible);
      await _saveCache();
    } catch (e) {
      if (i >= 0) await load(force: true);
      rethrow;
    }
  }

  Future<void> leave(String id) async {
    await appApi.leaveGroup(id);
    await load(force: true);
  }

  Future<void> dissolve(String id) async {
    await appApi.dissolveGroup(id);
    await load(force: true);
  }

  // 退出登录 / 离线模式：不能把上一个账号的群组留在界面上
  void reset() {
    _clear();
    _loaded = false;
    _error = null;
    notifyListeners();
  }

  void _clear() {
    _groups = const [];
    _discover = const [];
    _pending = const [];
    _incoming = const [];
  }

  Future<void> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final obj = jsonDecode(raw);
      if (obj is! Map) return;
      applyRaw(Map<String, dynamic>.from(obj));
    } catch (_) {}
  }

  Future<void> _saveCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'groups': _groups.map((e) => e.toJson()).toList(),
          'discover': _discover.map((e) => e.toJson()).toList(),
          'pending': _pending.map((e) => e.toJson()).toList(),
          'incoming': _incoming.map((e) => e.toJson()).toList(),
        }),
      );
    } catch (_) {}
  }
}

final groupStore = GroupStore();
