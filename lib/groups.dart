import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account.dart';
import 'api.dart';
import 'sync_revisions.dart';
import 'sync_metrics.dart';

class GroupMember {
  const GroupMember({
    required this.id,
    required this.username,
    this.role = 'member',
  });

  final String id;
  final String username;
  final String role;

  bool get isOwner => role == 'owner';

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
    id: (j['id'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
    role: (j['role'] as String?) ?? 'member',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'role': role,
  };
}

// 群主发出去的待处理邀请
class GroupInvite {
  const GroupInvite({
    required this.memberId,
    required this.username,
    this.realName = '',
    this.createdAt = 0,
  });

  final String memberId;
  final String username;
  final String realName;
  final int createdAt;

  factory GroupInvite.fromJson(Map<String, dynamic> j) => GroupInvite(
    memberId: (j['member_id'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
    realName: (j['real_name'] as String?) ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'member_id': memberId,
    'username': username,
    'real_name': realName,
    'created_at': createdAt,
  };
}

class InviteResult {
  const InviteResult({
    required this.name,
    required this.realName,
    required this.status,
    this.memberId = '',
    this.username = '',
  });

  final String name;
  final String realName;
  final String status;
  final String memberId;
  final String username;

  bool get invited => status == 'invited';
  bool get exists => status == 'exists';
  bool get notFound => status == 'not_found';

  factory InviteResult.fromJson(Map<String, dynamic> j) => InviteResult(
    name: (j['name'] as String?) ?? '',
    realName: (j['real_name'] as String?) ?? '',
    status: (j['status'] as String?) ?? 'not_found',
    memberId: (j['member_id'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
  );
}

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
    this.members = 0,
    this.memberList = const [],
    this.invites = const [],
    this.createdAt = 0,
    this.joinedAt = 0,
    this.pending = false,
    this.joined = true,
    this.invited = false,
  });

  final String id;
  final String name;

  // public / custom
  final String kind;
  final String creatorId;
  final String creator;
  final String role;
  final bool visible;

  final int members;

  List<String> get memberNames => [
    for (final m in memberList)
      if (m.username.isNotEmpty) m.username,
  ];

  // 群成员 id + 昵称，群主移除成员时用
  final List<GroupMember> memberList;

  // 群主发出去、对方还没处理的邀请
  final List<GroupInvite> invites;

  final int createdAt;
  final int joinedAt;

  // 申请中 / 已加入；用于“发现”列表
  final bool pending;
  final bool joined;

  // 被邀请（发现列表里可直接加入）
  final bool invited;

  bool get isPublic => kind == 'public';
  bool get isOwner => role == 'owner';

  factory GroupInfo.fromJson(Map<String, dynamic> j) {
    final rawMembers = (j['member_list'] as List?) ?? const [];
    final memberList = rawMembers
        .whereType<Map>()
        .map((e) => GroupMember.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty || e.username.isNotEmpty)
        .toList(growable: false);
    final rawInvites = (j['invites'] as List?) ?? const [];
    final invites = rawInvites
        .whereType<Map>()
        .map((e) => GroupInvite.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.memberId.isNotEmpty)
        .toList(growable: false);
    return GroupInfo(
      id: (j['id'] as String?) ?? '',
      name: (j['name'] as String?) ?? '',
      kind: (j['kind'] as String?) ?? 'custom',
      creatorId: (j['creator_id'] as String?) ?? '',
      creator: (j['creator'] as String?) ?? '',
      role: (j['role'] as String?) ?? 'member',
      visible: (j['visible'] as bool?) ?? true,
      members: (j['members'] as num?)?.toInt() ?? 0,
      memberList: memberList,
      invites: invites,
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      joinedAt: (j['joined_at'] as num?)?.toInt() ?? 0,
      pending: (j['pending'] as bool?) ?? false,
      joined: (j['joined'] as bool?) ?? true,
      invited: (j['invited'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'creator_id': creatorId,
    'creator': creator,
    'role': role,
    'visible': visible,
    'members': members,
    'member_list': memberList.map((e) => e.toJson()).toList(),
    'invites': invites.map((e) => e.toJson()).toList(),
    'created_at': createdAt,
    'joined_at': joinedAt,
    'pending': pending,
    'joined': joined,
    'invited': invited,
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

// 已注册成员收到的群邀请
class IncomingInvite {
  const IncomingInvite({
    required this.groupId,
    required this.groupName,
    required this.inviter,
    this.createdAt = 0,
  });

  final String groupId;
  final String groupName;
  final String inviter;
  final int createdAt;

  factory IncomingInvite.fromJson(Map<String, dynamic> j) => IncomingInvite(
    groupId: (j['group_id'] as String?) ?? '',
    groupName: (j['group_name'] as String?) ?? '',
    inviter: (j['inviter'] as String?) ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'group_id': groupId,
    'group_name': groupName,
    'inviter': inviter,
    'created_at': createdAt,
  };
}

// 群主收到的邀请结果通知
class MemberMessage {
  const MemberMessage({
    required this.id,
    required this.body,
    this.groupId = '',
    this.groupName = '',
    this.createdAt = 0,
    this.read = false,
  });

  final int id;
  final String body;
  final String groupId;
  final String groupName;
  final int createdAt;
  final bool read;

  MemberMessage markRead() => MemberMessage(
    id: id,
    body: body,
    groupId: groupId,
    groupName: groupName,
    createdAt: createdAt,
    read: true,
  );

  factory MemberMessage.fromJson(Map<String, dynamic> j) => MemberMessage(
    id: (j['id'] as num?)?.toInt() ?? 0,
    body: (j['body'] as String?) ?? '',
    groupId: (j['group_id'] as String?) ?? '',
    groupName: (j['group_name'] as String?) ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    read: (j['read'] as bool?) ?? false,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'body': body,
    'group_id': groupId,
    'group_name': groupName,
    'created_at': createdAt,
    'read': read,
  };
}

// 群组状态。服务端是事实源，本地只留一份缓存给启动和断网时显示
class GroupStore extends ChangeNotifier {
  GroupStore([this._api]);

  Api? _api;

  @visibleForTesting
  set apiForTest(Api? api) => _api = api;

  Api get _client => _api ?? appApi;

  static const _cacheKey = 'groups_cache_v2';
  static const _watchKey = 'groups_pending_watch_v1';

  List<GroupInfo> _groups = const [];
  List<GroupInfo> _discover = const [];
  List<GroupInfo> _pending = const [];
  List<JoinRequestItem> _incoming = const [];
  List<IncomingInvite> _invites = const [];
  List<MemberMessage> _messages = const [];
  ({String version, String notes, int createdAt})? _release;
  int _groupLimit = 1;
  int _ownedGroups = 0;
  bool _publicBlocked = false;
  bool _loaded = false;
  final _loader = RevisionLoader();
  String? _error;
  String? _cacheRaw;
  String? _snapshot;
  DateTime? _lastNetworkLoad;
  int _generation = 0;
  int _revision = 0;

  // 上次快照里“申请中”的群：下次看到它变成已加入，就在首页提示已通过
  final Map<String, String> _pendingWatch = {};
  bool _watchLoaded = false;
  final List<GroupInfo> _recentApproved = [];

  List<GroupInfo> get groups => _groups;
  List<GroupInfo> get discover => _discover;
  List<GroupInfo> get pending => _pending;
  List<JoinRequestItem> get incoming => _incoming;
  List<IncomingInvite> get invites => _invites;
  List<MemberMessage> get messages => _messages;
  ({String version, String notes, int createdAt})? get release => _release;
  bool get publicBlocked => _publicBlocked;
  bool get loaded => _loaded;
  String? get error => _error;
  int get revision => _revision;

  void _beginMutation() {
    _generation++;
    _snapshot = null;
  }

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  // 首页取走“已通过”的提示后清空，避免重复弹
  String? takeApprovalMessage() {
    if (_recentApproved.isEmpty) return null;
    final names = _recentApproved.map((g) => g.name).join('、');
    _recentApproved.clear();
    return '$names 已通过你的申请';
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

  bool get canCreate => _ownedGroups < _groupLimit;

  int get messageCount =>
      _invites.length +
      _incoming.length +
      _messages.where((m) => !m.read).length;

  Future<bool> refresh([Record? target]) {
    if (!accountStore.online) return Future.value(false);
    return _loader.run(_load, target: target);
  }

  Future<void> load({bool force = false, Duration? maxAge}) {
    if (!accountStore.online) {
      _clear();
      _loaded = true;
      notifyListeners();
      return Future<void>.value();
    }
    // 已经有一次加载在跑：等它，别让调用方拿到“空群组”继续做绑定清理
    final running = _loader.running;
    if (running != null) return running;
    if (_loaded && !force) return Future<void>.value();
    final last = _lastNetworkLoad;
    if (_error == null &&
        maxAge != null &&
        last != null &&
        DateTime.now().difference(last) < maxAge) {
      return Future<void>.value();
    }
    return refresh();
  }

  Future<void> loadCache() async {
    if (_loaded || _groups.isNotEmpty) return;
    await _loadCache();
  }

  Future<bool> _load() async {
    final generation = _generation;
    await _ensureWatchLoaded();
    if (generation != _generation) return false;
    final wasLoaded = _loaded;
    final hadError = _error != null;
    try {
      final raw = await _client.groups();
      if (generation != _generation) return false;
      final changed = applyRaw(raw, notify: false, network: true);
      _error = null;
      await _saveCache();
      if (generation != _generation) return false;
      if (wasLoaded && !changed) SyncMetrics.current?.unchangedRefreshes++;
      if (changed || !wasLoaded || hadError) notifyListeners();
      return true;
    } catch (e) {
      if (generation != _generation) return false;
      _error = e is ApiException ? e.message : '$e';
      if (_groups.isEmpty) await _loadCache();
      if (generation != _generation) return false;
      _loaded = true;
      notifyListeners();
      return false;
    }
  }

  Future<void> applySession(Map<String, dynamic> raw) async {
    _beginMutation();
    _error = null;
    applyRaw(raw, network: true);
    await _saveCache();
  }

  // 登录接口已经带回群组数据时直接套用，省一次请求
  bool applyRaw(
    Map<String, dynamic> raw, {
    bool notify = true,
    bool network = false,
  }) {
    final before = _cacheJson();
    _snapshot = null;
    final watchBefore = Map.of(_pendingWatch);
    final groups = (raw['groups'] as List?) ?? const [];
    final discover = (raw['discover'] as List?) ?? const [];
    final pending = (raw['pending'] as List?) ?? const [];
    final incoming = (raw['incoming'] as List?) ?? const [];
    final invites = (raw['invites'] as List?) ?? const [];
    final messages = (raw['messages'] as List?) ?? const [];
    final release = raw['release'];
    _release = switch (release) {
      {'version': String version, 'notes': String notes}
          when version.isNotEmpty && notes.isNotEmpty =>
        (
          version: version,
          notes: notes,
          createdAt: (release['created_at'] as num?)?.toInt() ?? 0,
        ),
      _ => null,
    };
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
    _invites = invites
        .whereType<Map>()
        .map((e) => IncomingInvite.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    _messages = messages
        .whereType<Map>()
        .map((e) => MemberMessage.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    _groupLimit = (raw['group_limit'] as num?)?.toInt() ?? 1;
    _ownedGroups =
        (raw['owned_groups'] as num?)?.toInt() ??
        _groups.where((g) => g.isOwner).length;
    _publicBlocked = (raw['public_blocked'] as bool?) ?? false;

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
    if (!mapEquals(_pendingWatch, watchBefore)) unawaited(_saveWatch());

    _loaded = true;
    if (network) _lastNetworkLoad = DateTime.now();
    final changed = _cacheJson() != before;
    if (notify && changed) notifyListeners();
    return changed;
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
    await _client.createGroup(name);
    await load(force: true);
  }

  Future<List<InviteResult>> inviteNames(
    String groupId,
    List<String> names,
  ) async {
    final raw = await _client.updateGroupInvites(groupId, names: names);
    final items = (raw['results'] as List?) ?? const [];
    unawaited(load(force: true));
    return items
        .whereType<Map>()
        .map((e) => InviteResult.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  Future<void> cancelInvite(String groupId, String memberId) async {
    await _client.updateGroupInvites(groupId, cancel: [memberId]);
    unawaited(load(force: true));
  }

  Future<void> respondInvite(String groupId, {required bool accept}) async {
    await _client.respondInvite(groupId, accept: accept);
    await load(force: true);
  }

  Future<void> removeMember(String groupId, String memberId) async {
    await _client.removeGroupMember(groupId, memberId);
    await load(force: true);
  }

  Future<void> markMessagesRead() async {
    if (!_messages.any((m) => !m.read)) return;
    _beginMutation();
    _messages = _messages
        .map((m) => m.read ? m : m.markRead())
        .toList(growable: false);
    notifyListeners();
    try {
      await _client.markMessagesRead();
      await _saveCache();
    } catch (_) {}
  }

  Future<void> _deleteMessage(
    String kind,
    String id,
    VoidCallback apply,
  ) async {
    final member = accountStore.memberId;
    await _client.deleteMessage(kind, id);
    if (member != accountStore.memberId) return;
    _beginMutation();
    apply();
    notifyListeners();
    await _saveCache();
  }

  Future<void> deleteRelease(String version) =>
      _deleteMessage('release', version, () {
        if (_release?.version == version) _release = null;
      });

  Future<void> deleteNotification(MemberMessage message) =>
      _deleteMessage('message', message.id.toString(), () {
        _messages = _messages
            .where((m) => m.id != message.id)
            .toList(growable: false);
      });

  Future<void> deleteInvite(IncomingInvite invite) => _deleteMessage(
    'invite',
    '${invite.groupId}:${invite.createdAt}',
    () {
      _invites = _invites
          .where(
            (i) =>
                i.groupId != invite.groupId || i.createdAt != invite.createdAt,
          )
          .toList(growable: false);
    },
  );

  Future<void> deleteIncoming(JoinRequestItem request) => _deleteMessage(
    'incoming',
    '${request.groupId}:${request.memberId}:${request.createdAt}',
    () {
      _incoming = _incoming
          .where(
            (r) =>
                r.groupId != request.groupId ||
                r.memberId != request.memberId ||
                r.createdAt != request.createdAt,
          )
          .toList(growable: false);
    },
  );

  Future<void> deletePending(GroupInfo group) =>
      _deleteMessage('pending', group.id, () {
        _pending = _pending
            .where((g) => g.id != group.id)
            .toList(growable: false);
      });

  Future<void> clearMessages() async {
    await _client.clearMessages();
    _beginMutation();
    _messages = const [];
    await _saveCache();
    notifyListeners();
  }

  Future<void> approve(JoinRequestItem item) async {
    await _client.approveGroup(item.groupId, item.memberId);
    await load(force: true);
  }

  Future<void> reject(JoinRequestItem item) async {
    await _client.rejectGroup(item.groupId, item.memberId);
    await load(force: true);
  }

  Future<void> setVisible(String id, bool visible) async {
    final i = _groups.indexWhere((g) => g.id == id);
    if (i >= 0) {
      final old = _groups[i];
      final next = List<GroupInfo>.of(_groups);
      _beginMutation();
      next[i] = GroupInfo(
        id: old.id,
        name: old.name,
        kind: old.kind,
        creatorId: old.creatorId,
        creator: old.creator,
        role: old.role,
        visible: visible,
        members: old.members,
        memberList: old.memberList,
        invites: old.invites,
        createdAt: old.createdAt,
        joinedAt: old.joinedAt,
        pending: old.pending,
        joined: old.joined,
        invited: old.invited,
      );
      _groups = List.unmodifiable(next);
      notifyListeners();
    }
    try {
      await _client.setGroupVisible(id, visible);
      await _saveCache();
    } catch (e) {
      if (i >= 0) await load(force: true);
      rethrow;
    }
  }

  Future<void> leave(String id) async {
    await _client.leaveGroup(id);
    await load(force: true);
  }

  Future<void> dissolve(String id) async {
    await _client.dissolveGroup(id);
    await load(force: true);
  }

  // 退出登录 / 离线模式：不能把上一个账号的群组留在界面上
  void reset() {
    _loader.reset();
    _beginMutation();
    _clear();
    _loaded = false;
    _error = null;
    _lastNetworkLoad = null;
    notifyListeners();
  }

  void _clear() {
    _snapshot = null;
    _groups = const [];
    _discover = const [];
    _pending = const [];
    _incoming = const [];
    _invites = const [];
    _messages = const [];
    _release = null;
    _groupLimit = 1;
    _ownedGroups = 0;
    _publicBlocked = false;
  }

  Future<void> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final obj = jsonDecode(raw);
      if (obj is! Map) return;
      _cacheRaw = raw;
      applyRaw(Map<String, dynamic>.from(obj));
    } catch (_) {}
  }

  Future<void> _saveCache() async {
    try {
      final raw = _cacheJson();
      if (raw == _cacheRaw) return;
      final prefs = await SharedPreferences.getInstance();
      if (await prefs.setString(_cacheKey, raw)) _cacheRaw = raw;
    } catch (_) {}
  }

  String _cacheJson() => _snapshot ??= jsonEncode({
    'groups': _groups.map((e) => e.toJson()).toList(),
    'discover': _discover.map((e) => e.toJson()).toList(),
    'pending': _pending.map((e) => e.toJson()).toList(),
    'incoming': _incoming.map((e) => e.toJson()).toList(),
    'invites': _invites.map((e) => e.toJson()).toList(),
    'messages': _messages.map((e) => e.toJson()).toList(),
    if (_release case final release?)
      'release': {
        'version': release.version,
        'notes': release.notes,
        'created_at': release.createdAt,
      },
    'group_limit': _groupLimit,
    'owned_groups': _ownedGroups,
    'public_blocked': _publicBlocked,
  });
}

final groupStore = GroupStore();
