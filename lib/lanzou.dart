import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

// 蓝奏云解析/下载过程中的中文错误
class LanzouException implements Exception {
  LanzouException(this.message);
  final String message;

  @override
  String toString() => message;
}

// 用户取消
class UpdateCancelled implements Exception {
  const UpdateCancelled();
}

// 蓝奏云分享页 -> 直链解析，以及把直链下载成文件
class LanzouResolver {
  LanzouResolver({http.Client? client, this.log})
    : _client = client ?? http.Client();

  final http.Client _client;

  // 调试用：不传就不输出
  final void Function(String message)? log;
  final Map<String, String> _cookies = {};

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const _timeout = Duration(seconds: 25);

  bool _isLanzouHost(String host) {
    final h = host.toLowerCase();
    return h.contains('lanzou') ||
        h.contains('lanrar') ||
        h.contains('woozooo') ||
        h.contains('lanzn') ||
        h.contains('ilanzou');
  }

  Map<String, String> _headers() => {
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9',
    if (_cookies.isNotEmpty)
      'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
  };

  void _storeCookies(Map<String, String> headers) {
    final raw = headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    // 多个 Set-Cookie 被 http 包用逗号拼在一起
    for (final part in raw.split(RegExp(r',(?=[^;,=\s]+=)'))) {
      final first = part.split(';').first.trim();
      final i = first.indexOf('=');
      if (i > 0) {
        final name = first.substring(0, i).trim();
        final value = first.substring(i + 1).trim();
        if (name.isNotEmpty && !name.contains(' ')) _cookies[name] = value;
      }
    }
  }

  Future<http.StreamedResponse> _send(
    String method,
    Uri uri,
    Map<String, String>? fields,
    String? referer, {
    String? origin,
  }) async {
    final req = http.Request(method, uri)..headers.addAll(_headers());
    if (referer != null) req.headers['Referer'] = referer;
    if (origin != null) req.headers['Origin'] = origin;
    if (fields != null) {
      req.headers['Content-Type'] = 'application/x-www-form-urlencoded';
      req.bodyFields = fields;
    }
    final streamed = await _client.send(req).timeout(_timeout);
    _storeCookies(streamed.headers);
    return streamed;
  }

  Future<http.Response> _getRaw(Uri uri) async {
    final s = await _send('GET', uri, null, null);
    return http.Response.fromStream(s).timeout(_timeout);
  }

  Future<http.Response> _postRaw(
    Uri uri,
    Map<String, String> fields, {
    String? referer,
    String? origin,
  }) async {
    final s = await _send('POST', uri, fields, referer, origin: origin);
    return http.Response.fromStream(s).timeout(_timeout);
  }

  // 阿里云 WAF（ESA）的 JS 挑战页：带 arg1，需要算出 acw_sc__v2 cookie 再重试
  bool _isChallenge(http.Response r) {
    if (r.bodyBytes.length > 10000) return false;
    final text = latin1.decode(r.bodyBytes);
    return text.contains("var arg1='") && text.contains('acw_sc__v2');
  }

  Future<http.Response> _get(Uri uri, {int attempt = 0}) async {
    final r = await _getRaw(uri);
    if (attempt < 2 && _isChallenge(r)) {
      final v = _acwCookie(latin1.decode(r.bodyBytes));
      if (v != null) {
        _cookies['acw_sc__v2'] = v;
        return _get(uri, attempt: attempt + 1);
      }
    }
    return r;
  }

  Future<http.Response> _post(
    Uri uri,
    Map<String, String> fields, {
    String? referer,
    String? origin,
    int attempt = 0,
  }) async {
    final r = await _postRaw(uri, fields, referer: referer, origin: origin);
    if (attempt < 2 && _isChallenge(r)) {
      final v = _acwCookie(latin1.decode(r.bodyBytes));
      if (v != null) {
        _cookies['acw_sc__v2'] = v;
        return _post(
          uri,
          fields,
          referer: referer,
          origin: origin,
          attempt: attempt + 1,
        );
      }
    }
    return r;
  }

  static const _acwKey = '3000176000856006061501533003690027800375';
  static const _acwPermFallback = [
    0xf, 0x23, 0x1d, 0x18, 0x21, 0x10, 0x1, 0x26, 0xa, 0x9, //
    0x13, 0x1f, 0x28, 0x1b, 0x16, 0x17, 0x19, 0xd, 0x6, 0xb,
    0x27, 0x12, 0x14, 0x8, 0xe, 0x15, 0x20, 0x1a, 0x2, 0x1e,
    0x7, 0x4, 0x11, 0x5, 0x3, 0x1c, 0x22, 0x25, 0xc, 0x24,
  ];

  // 从挑战页里算出 acw_sc__v2 的值（页面里的 arg1 + 置换表 + 固定密钥异或）
  String? _acwCookie(String html) {
    final arg1 = RegExp(r"var arg1='([0-9A-Fa-f]+)'")
        .firstMatch(html)
        ?.group(1);
    if (arg1 == null || arg1.isEmpty) return null;
    final perm = _acwPerm(html) ?? _acwPermFallback;
    final sb = StringBuffer();
    for (final v in perm) {
      final i = v - 1;
      if (i >= 0 && i < arg1.length) sb.write(arg1[i]);
    }
    final u = sb.toString();
    final out = StringBuffer();
    for (var i = 0; i + 1 < u.length && i + 1 < _acwKey.length; i += 2) {
      final a = int.tryParse(u.substring(i, i + 2), radix: 16);
      final b = int.tryParse(_acwKey.substring(i, i + 2), radix: 16);
      if (a == null || b == null) return null;
      out.write((a ^ b).toRadixString(16).padLeft(2, '0'));
    }
    final v = out.toString();
    return v.isEmpty ? null : v;
  }

  List<int>? _acwPerm(String html) {
    final m = RegExp(r'for\(var m=\[([0-9a-fx,\s]+)\]').firstMatch(html);
    if (m == null) return null;
    try {
      final list = m
          .group(1)!
          .split(',')
          .where((s) => s.trim().isNotEmpty)
          .map((s) => int.parse(s.trim().replaceFirst('0x', ''), radix: 16))
          .toList();
      return list.isEmpty ? null : list;
    } catch (_) {
      return null;
    }
  }

  // 把分享链接解析成可以直接 GET 的文件直链
  Future<Uri> resolve(String shareUrl, String password) async {
    final share = Uri.tryParse(shareUrl.trim());
    if (share == null || share.host.isEmpty) {
      throw LanzouException('下载链接有误');
    }
    if (!_isLanzouHost(share.host)) return share; // 已经是直链

    final page = await _get(share);
    final html = latin1.decode(page.bodyBytes);
    log?.call('分享页 ${page.statusCode} ${page.bodyBytes.length}B');

    final signs = RegExp(r"isngis\s*=\s*'([^']*)'")
        .allMatches(html)
        .map((m) => m.group(1) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    final fileMatch = RegExp(r'ajaxfile\.php\?file=(\d+)').firstMatch(html);

    if (signs.isEmpty || fileMatch == null) {
      // 有些页面直接给出文件地址（免密/已登录），先兜底尝试
      final direct = _findFileLink(html);
      if (direct != null) return direct;
      throw LanzouException('无法识别蓝奏云分享页');
    }

    final fileId = fileMatch.group(1)!;
    final api = Uri.parse(
      'https://apifile2.woozooo.com/ajaxfile.php?file=$fileId',
    );
    final resp = await _post(
      api,
      {'action': 'downprocess', 'sign': signs.last, 'kd': '1', 'p': password},
      referer: shareUrl,
      origin: share.origin,
    );

    final data = _json(resp);
    log?.call('ajaxfile: ${data['zt']} ${data['inf']}');
    if (data['zt']?.toString() != '1') {
      final info = (data['inf']?.toString() ?? '').trim();
      throw LanzouException(info.isNotEmpty ? info : '提取码可能有误，或者文件被删除');
    }
    final dom = (data['dom']?.toString() ?? '').trim();
    final path = (data['url']?.toString() ?? '').trim();
    if (dom.isEmpty || path.isEmpty) {
      throw LanzouException('蓝奏云没有给出下载地址');
    }

    final pageUri = _fileUri(dom, path);
    String? html2;
    for (var attempt = 0; attempt <= 2; attempt++) {
      final pageResp = await _send('GET', pageUri, null, null);
      if (pageResp.statusCode != 200 && pageResp.statusCode != 206) {
        await pageResp.stream.listen(null).cancel();
        throw LanzouException('下载失败（HTTP ${pageResp.statusCode}）');
      }
      final type = pageResp.headers['content-type']
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (type == 'application/octet-stream' ||
          type == 'application/vnd.android.package-archive' ||
          type == 'application/x-msdownload') {
        await pageResp.stream.listen(null).cancel();
        return pageUri;
      }
      final bytes = <int>[];
      await for (final chunk in pageResp.stream.timeout(_timeout)) {
        bytes.addAll(chunk);
        if (_installer(bytes)) return pageUri;
        if (bytes.length > 2 * 1024 * 1024) break;
      }

      final text = latin1.decode(bytes);
      log?.call(
        '文件页 $attempt ${bytes.length}B '
        '${text.length >= 40 ? text.substring(0, 40).replaceAll(RegExp(r'\s'), ' ') : text}',
      );
      if (attempt < 2 &&
          bytes.length < 10000 &&
          text.contains("var arg1='") &&
          text.contains('acw_sc__v2')) {
        final v = _acwCookie(text);
        if (v != null) {
          _cookies['acw_sc__v2'] = v;
          continue; // 带上 cookie 再请求一次
        }
      }
      html2 = text;
      break;
    }
    if (html2 == null) {
      throw LanzouException('蓝奏云要求人机验证');
    }

    final f2 = RegExp(r"'file'\s*:\s*'([^']+)'").firstMatch(html2)?.group(1);
    final s2 = RegExp(r"'sign'\s*:\s*'([^']+)'").firstMatch(html2)?.group(1);
    log?.call('f2=${f2?.length} s2=$s2');
    if (f2 != null && s2 != null) {
      // 页面上有三个“验证并下载”按钮，生效的那个 el 不确定，逐个试
      for (final el in const [2, 1, 3]) {
        try {
          final r = await _post(
            Uri.parse('$dom/file/ajax.php'),
            {'file': f2, 'el': '$el', 'sign': s2},
            referer: '$dom/file/',
            origin: dom,
          );
          final j = _json(r);
          final u = j['url']?.toString() ?? '';
          log?.call('el=$el zt=${j['zt']} urllen=${u.length}');
          if (j['zt']?.toString() == '1') {
            final finalUrl = (j['url']?.toString() ?? '').trim();
            if (finalUrl.isNotEmpty) return Uri.parse(finalUrl);
          }
        } on LanzouException {
          rethrow;
        } catch (_) {
          // 换一个 el 继续
        }
      }
    }

    if (html2.contains('arg1=') || html2.contains('acw_sc__v2')) {
      throw LanzouException('蓝奏云要求人机验证');
    }
    final direct2 = _findFileLink(html2);
    if (direct2 != null) return direct2;
    throw LanzouException('蓝奏云解析失败（页面结构变化）');
  }

  Uri _fileUri(String dom, String path) {
    if (path.startsWith('http')) return Uri.parse(path);
    if (path.startsWith('/')) return Uri.parse('$dom$path');
    if (path.startsWith('?')) return Uri.parse('$dom/file/$path');
    return Uri.parse('$dom/file/$path');
  }

  Map<String, dynamic> _json(http.Response r) {
    try {
      final text = utf8.decode(r.bodyBytes);
      final v = jsonDecode(text);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    throw LanzouException('蓝奏云返回的内容看不懂');
  }

  Uri? _findFileLink(String html) {
    final m = RegExp(
      r'''https?://[^"'<>\s\\]+\.(apk|exe)(\?[^"'<>\s\\]*)?''',
      caseSensitive: false,
    ).firstMatch(html);
    if (m == null) return null;
    return Uri.tryParse(m.group(0)!);
  }

  static bool _installer(List<int> bytes) =>
      bytes.length >= 2 &&
      ((bytes[0] == 0x50 && bytes[1] == 0x4B) ||
          (bytes[0] == 0x4D && bytes[1] == 0x5A));

  // 下载到本地文件，回调进度
  Future<void> download(
    Uri url,
    File out, {
    required void Function(int received, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    for (var attempt = 0; attempt <= 2; attempt++) {
      final req = http.Request('GET', url)..headers.addAll(_headers());
      req.headers['Referer'] = '${url.scheme}://${url.host}/';
      final resp = await _client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.stream.listen(null).cancel();
        throw LanzouException('下载失败（HTTP ${resp.statusCode}）');
      }
      final ctype = (resp.headers['content-type'] ?? '').toLowerCase();
      final body = <int>[];
      var checkHtml = ctype.contains('html');
      final total = resp.contentLength ?? -1;
      final sink = out.openWrite();
      var got = 0;
      try {
        await for (final chunk in resp.stream.timeout(
          const Duration(seconds: 90),
        )) {
          if (isCancelled()) throw const UpdateCancelled();
          if (checkHtml) {
            body.addAll(chunk);
            if (!_installer(body)) {
              if (body.length >= 10000) break;
              continue;
            }
            checkHtml = false;
            sink.add(body);
            got += body.length;
          } else {
            sink.add(chunk);
            got += chunk.length;
          }
          onProgress(got, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (checkHtml) {
        final text = latin1.decode(body);
        if (attempt < 2 &&
            body.length < 10000 &&
            text.contains("var arg1='") &&
            text.contains('acw_sc__v2')) {
          final v = _acwCookie(text);
          if (v != null) {
            _cookies['acw_sc__v2'] = v;
            continue;
          }
        }
        throw LanzouException('下载请求被拦截，请使用浏览器下载');
      }

      if (total > 0 && got != total) {
        throw LanzouException('下载不完整，请重试');
      }
      return;
    }
    throw LanzouException('蓝奏云要求人机验证');
  }

  void close() => _client.close();
}
