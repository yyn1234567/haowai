import 'package:flutter/material.dart';

import 'api.dart';
import 'app_dialog.dart';
import 'server_config.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'ui.dart';

// 修改端口：只让改端口（也认完整地址），当前地址不外显。
class ServerPage extends StatefulWidget {
  const ServerPage({super.key});

  @override
  State<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends State<ServerPage> {
  final TextEditingController _controller = TextEditingController();

  String _error = '';
  String _probe = '';
  bool _testing = false;
  bool _switching = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  static final _portOnly = RegExp(r'^\d{1,5}$');

  // 输入纯数字按端口处理（443 走 https，其余 http），否则按完整地址校验。
  String? _resolveUrl() {
    final input = _controller.text.trim();
    if (input.isEmpty) {
      setState(() {
        _error = '请输入端口';
        _probe = '';
      });
      return null;
    }
    if (_portOnly.hasMatch(input)) {
      final port = int.tryParse(input) ?? 0;
      if (port < 1 || port > 65535) {
        setState(() {
          _error = '端口范围 1~65535';
          _probe = '';
        });
        return null;
      }
      var host = Uri.tryParse(serverConfig.url)?.host ?? '';
      if (host.isEmpty) host = Uri.parse(ServerConfig.defaultUrl).host;
      return port == 443 ? 'https://$host' : 'http://$host:$port';
    }
    final url = ServerConfig.normalize(input);
    if (url == null) {
      setState(() {
        _error = '地址格式不对';
        _probe = '';
      });
      return null;
    }
    return url;
  }

  Future<void> _test() async {
    if (_testing || _switching) return;
    final url = _resolveUrl();
    if (url == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _testing = true;
      _error = '';
      _probe = '';
    });
    final watch = Stopwatch()..start();
    final probe = Api(url);
    try {
      await probe.health();
      if (!mounted) return;
      setState(() => _probe = 'ok · ${watch.elapsedMilliseconds}ms');
    } catch (e) {
      if (!mounted) return;
      setState(() => _probe = e is ApiException ? e.message : '连接失败');
    } finally {
      probe.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _overwrite() async {
    if (_switching || _testing) return;
    final url = _resolveUrl();
    if (url == null) return;
    FocusScope.of(context).unfocus();

    final ok = await showAppConfirm(
      context,
      title: '切换服务器',
      message: '将从新服务器同步一次',
      confirmLabel: '切换',
    );
    if (!ok || !mounted) return;

    await _switchTo(url);
  }

  Future<void> _switchTo(String url) async {
    setState(() {
      _switching = true;
      _error = '';
      _probe = '';
    });
    try {
      final r = await syncEngine.switchServer(url);
      if (!mounted) return;
      final parts = <String>[
        if (r.pulled > 0) '新增 ${r.pulled}',
        if (r.pushed > 0) '上传 ${r.pushed}',
        if (r.failed > 0) '失败 ${r.failed}',
      ];
      _controller.clear();
      _snack(parts.isEmpty ? '已切换' : '已切换：${parts.join('，')}');
    } on ApiException catch (e) {
      if (mounted) _snack('切换失败：${e.message}');
    } catch (e) {
      if (mounted) _snack('切换失败：$e');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _resetDefault() async {
    if (_switching || _testing) return;
    if (serverConfig.isDefault) {
      _snack('已是默认地址');
      return;
    }
    _controller.clear();
    setState(() {
      _error = '';
      _probe = '';
    });
    await _switchTo(ServerConfig.defaultUrl);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final busy = _testing || _switching;
    return Scaffold(
      appBar: AppBar(title: const Text('修改端口')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.gutter,
          AppSpace.l,
          AppSpace.gutter,
          AppSpace.xxl,
        ),
        children: [
          TextField(
            controller: _controller,
            enabled: !busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            maxLines: 1,
            style: TextStyle(fontSize: 16, color: colors.title),
            decoration: InputDecoration(
              labelText: '输入新端口',
              labelStyle: TextStyle(fontSize: 14, color: colors.meta),
              filled: true,
              fillColor: colors.imagePlaceholder.withValues(alpha: 0.7),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 2),
              child: Text(
                _error,
                style: TextStyle(fontSize: 13, color: colors.danger),
              ),
            ),
          if (_probe.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, left: 2),
              child: Text(
                _probe,
                style: TextStyle(fontSize: 13, color: colors.meta),
              ),
            ),
          const SizedBox(height: AppSpace.l),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : _test,
                  child: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('测试'),
                ),
              ),
              const SizedBox(width: AppSpace.m),
              Expanded(
                child: FilledButton(
                  onPressed: busy ? null : _overwrite,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primaryButton,
                    foregroundColor: colors.primaryButtonFg,
                  ),
                  child: _switching
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('覆盖'),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: busy ? null : _resetDefault,
              child: const Text('恢复默认'),
            ),
          ),
          const SizedBox(height: AppSpace.s),
          Text(
            '如果你不知道这是什么，请不要修改！',
            style: TextStyle(fontSize: 12, color: colors.meta),
          ),
        ],
      ),
    );
  }
}
