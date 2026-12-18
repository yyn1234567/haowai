import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

const _wechatJumpUrl = 'https://mp.weixin.qq.com/mp/jumptoweixin';
const _wechatTimeout = Duration(seconds: 4);

bool _isWechatArticleUri(Uri uri) {
  if (uri.scheme != 'http' && uri.scheme != 'https') return false;
  if (uri.host.toLowerCase() != 'mp.weixin.qq.com') return false;
  final path = uri.path;
  return path == '/s' || (path.startsWith('/s/') && path.length > 3);
}

bool isWechatArticleUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  return uri != null && _isWechatArticleUri(uri);
}

Future<String?> wechatArticleDeepLink(String url, {http.Client? client}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !_isWechatArticleUri(uri)) return null;

  final http.Client httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse(_wechatJumpUrl),
          headers: const {'Referer': 'https://mp.weixin.qq.com/'},
          body: {'link': uri.toString(), 'click_type': 'bar_praise'},
        )
        .timeout(_wechatTimeout);
    if (response.statusCode != 200) return null;

    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map) return null;
    final base = data['base_resp'];
    if (base is! Map || base['ret'] != 0) return null;
    final raw = data['url'];
    if (raw is! String) return null;

    final deep = Uri.tryParse(raw);
    if (deep == null ||
        deep.scheme != 'weixin' ||
        deep.host != 'dl' ||
        deep.path != '/business/' ||
        (deep.queryParameters['ticket'] ?? '').isEmpty) {
      return null;
    }
    return raw;
  } catch (_) {
    return null;
  } finally {
    if (client == null) httpClient.close();
  }
}
