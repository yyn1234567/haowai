import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'changelog.dart';
import 'links.dart';
import 'server_page.dart';
import 'theme.dart';

// 设置 - 关于。未登录时不提供检查更新，也不显示 GitHub 仓库。
class AboutPage extends StatefulWidget {
  const AboutPage({
    super.key,
    required this.api,
    required this.currentVersion,
    required this.onCheckUpdate,
  });

  final Api api;
  final String currentVersion;
  final Future<void> Function() onCheckUpdate;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  bool _checking = false;

  static const _repoUrl = 'https://github.com/yyn1234567/haowai';

  @override
  void initState() {
    super.initState();
    accountStore.addListener(_refresh);
  }

  @override
  void dispose() {
    accountStore.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await widget.onCheckUpdate();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _openChangelog() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ChangelogPage(currentVersion: widget.currentVersion),
      ),
    );
  }

  void _openRepo() {
    openLink(context, _repoUrl);
  }

  void _openServer() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ServerPage()));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final online = accountStore.online;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SizedBox(height: 28),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset(
                'assets/icon.png',
                width: 88,
                height: 88,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: Text(
              '号外',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: colors.title,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Center(
            child: Text(
              'v${widget.currentVersion}',
              style: TextStyle(fontSize: 13, color: colors.meta),
            ),
          ),
          const SizedBox(height: 28),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: const Text('修改端口'),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: _openServer,
          ),
          if (online)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('检查更新'),
              trailing: _checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right, size: 18),
              onTap: _checking ? null : _check,
            ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: const Text('更新日志'),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: _openChangelog,
          ),
          if (online)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('github仓库'),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: _openRepo,
            ),
        ],
      ),
    );
  }
}

class _ChangelogPage extends StatelessWidget {
  const _ChangelogPage({required this.currentVersion});

  final String currentVersion;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final entries = appChangelog
        .where((e) => e.version != currentVersion)
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('更新日志')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          for (final e in entries) ...[
            const SizedBox(height: 16),
            Text(
              e.version,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: colors.title,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              e.notes,
              style: TextStyle(fontSize: 14, height: 1.7, color: colors.body),
            ),
          ],
        ],
      ),
    );
  }
}
