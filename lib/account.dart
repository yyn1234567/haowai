import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

// 当前登录的成员。token 由服务端签发，重装后用首字母+用户名重新换。
class Account {
  const Account({
    required this.memberId,
    required this.username,
    required this.initials,
    required this.token,
  });

  final String memberId;
  final String username;
  final String initials;
  final String token;

  Map<String, dynamic> toJson() => {
    'member': memberId,
    'username': username,
    'initials': initials,
    'token': token,
  };

  factory Account.fromJson(Map<String, dynamic> j) => Account(
    memberId: (j['member'] as String?) ?? '',
    username: (j['username'] as String?) ?? '',
    initials: (j['initials'] as String?) ?? '',
    token: (j['token'] as String?) ?? '',
  );

  Account withUsername(String name) => Account(
    memberId: memberId,
    username: name,
    initials: initials,
    token: token,
  );
}

class AccountStore extends ChangeNotifier {
  static const _accountKey = 'account_v2';
  static const _offlineKey = 'offline_v2';
  static const _guideKey = 'profile_guide_v3';

  Account? _account;
  bool _offline = false;
  bool _guideSeen = false;
  bool _loaded = false;

  Account? get account => _account;
  bool get offline => _offline;
  bool get online => _account != null && !_offline;
  bool get onboarded => _account != null || _offline;
  bool get guideSeen => _guideSeen;
  String get username => _account?.username ?? '离线';
  String get memberId => _account?.memberId ?? '';

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_accountKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        if (data is Map) {
          final a = Account.fromJson(Map<String, dynamic>.from(data));
          if (a.memberId.isNotEmpty && a.token.isNotEmpty) _account = a;
        }
      }
      _offline = prefs.getBool(_offlineKey) ?? false;
      _guideSeen = prefs.getBool(_guideKey) ?? false;
    } catch (_) {}
    appApi.memberToken = _account?.token;
    notifyListeners();
  }

  Future<void> signIn(Account a) async {
    _account = a;
    _offline = false;
    appApi.memberToken = a.token;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accountKey, jsonEncode(a.toJson()));
      await prefs.setBool(_offlineKey, false);
    } catch (_) {}
  }

  Future<void> enterOffline() async {
    _account = null;
    _offline = true;
    appApi.memberToken = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_accountKey);
      await prefs.setBool(_offlineKey, true);
    } catch (_) {}
  }

  Future<void> markGuideSeen() async {
    if (_guideSeen) return;
    _guideSeen = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_guideKey, true);
    } catch (_) {}
  }

  // 改用户名：身份仍是名单首字母，重新登录时用新用户名。
  Future<void> rename(String username) async {
    final a = _account;
    if (a == null) return;
    final saved = await appApi.renameMember(username);
    _account = a.withUsername(saved);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accountKey, jsonEncode(_account!.toJson()));
    } catch (_) {}
  }

  // 测试或清空本机数据用；界面上不提供退出登录
  Future<void> clear() async {
    _account = null;
    _offline = false;
    _guideSeen = false;
    appApi.memberToken = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_accountKey);
      await prefs.remove(_offlineKey);
      await prefs.remove(_guideKey);
    } catch (_) {}
  }
}

final accountStore = AccountStore();
