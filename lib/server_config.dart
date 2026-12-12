import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

// 服务器地址：运行期可改，默认仍是老服（1.8.0 再把默认地址翻成新服）。
class ServerConfig extends ChangeNotifier {
  static const _key = 'server_url_v1';
  static const defaultUrl = kDefaultServer;

  String _url = defaultUrl;

  String get url => _url;

  bool get isDefault => _url == defaultUrl;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_key);
      _url = (saved == null ? null : normalize(saved)) ?? defaultUrl;
    } catch (_) {
      _url = defaultUrl;
    }
    appApi.setBaseUrl(_url);
    notifyListeners();
  }

  // 合法返回规整后的地址，非法返回 null。
  static String? normalize(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.length > 200) return null;
    if (s.contains(RegExp(r'\s'))) return null;
    if (!s.contains('://')) s = 'https://$s';
    final uri = Uri.tryParse(s);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    if (uri.query.isNotEmpty || uri.fragment.isNotEmpty) return null;
    if (uri.path.isNotEmpty && uri.path != '/') return null;
    final out = '${uri.scheme}://${uri.authority}';
    if (out.length > 200) return null;
    return out;
  }

  Future<void> set(String raw) async {
    final next = normalize(raw);
    if (next == null) throw const FormatException('服务器地址格式不对');
    _url = next;
    appApi.setBaseUrl(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, next);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> reset() async {
    _url = defaultUrl;
    appApi.setBaseUrl(defaultUrl);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
    notifyListeners();
  }
}

final serverConfig = ServerConfig();
