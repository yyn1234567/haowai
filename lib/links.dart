import 'package:flutter/material.dart';

import 'native.dart';

// 把用户填的链接整理成能直接打开的 http/https 地址
String? normalizeUrl(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  if (RegExp(r'\s').hasMatch(s)) return null;
  final hasHttp = s.startsWith('http://') || s.startsWith('https://');
  // 已经写了别的协议（ftp:// 等）就不硬套 https
  if (!hasHttp && s.contains('://')) return null;
  final withScheme = hasHttp ? s : 'https://$s';
  final uri = Uri.tryParse(withScheme);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return withScheme;
}

// 调系统浏览器打开链接；没有可用应用时提示
Future<void> openLink(BuildContext context, String url) async {
  final ok = await Native.openUrl(url);
  if (ok || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('没有可以打开链接的应用')));
}
