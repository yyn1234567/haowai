import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'applications_page.dart';
import 'groups.dart';
import 'onboarding_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'ui.dart';

// 个人中心：用户名（可改）+ 右侧信封（申请）；设置固定在最底部
class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.api,
    required this.currentVersion,
    required this.onCheckUpdate,
  });

  final Api api;
  final String currentVersion;
  final Future<void> Function() onCheckUpdate;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    accountStore.addListener(_refresh);
    if (accountStore.online) groupStore.load(force: true);
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
    accountStore.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: accountStore.username);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('用户名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 12,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || name == accountStore.username) return;
    try {
      await accountStore.rename(name);
      if (mounted) _snack('已修改');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _openApplications() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ApplicationsPage()));
    if (mounted) setState(() {});
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          api: widget.api,
          currentVersion: widget.currentVersion,
          onCheckUpdate: widget.onCheckUpdate,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _login() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const OnboardingPage(canCancel: true)),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    if (accountStore.offline) {
      return Scaffold(
        appBar: AppBar(title: const Text('个人中心')),
        body: ListTile(
          title: const Text('登录'),
          trailing: Icon(Icons.chevron_right, size: 18, color: colors.meta),
          onTap: _login,
        ),
      );
    }
    final incoming = groupStore.incoming.length;
    return Scaffold(
      appBar: AppBar(title: const Text('个人中心')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.gutter,
              AppSpace.l,
              AppSpace.s,
              AppSpace.l,
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: _rename,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              accountStore.username,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: colors.title,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: colors.meta,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '申请',
                  onPressed: _openApplications,
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        Icons.mail_outline,
                        size: 24,
                        color: incoming > 0 ? colors.title : colors.body,
                      ),
                      if (incoming > 0)
                        Positioned(
                          right: -7,
                          top: -7,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 16),
                            height: 16,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.danger,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '$incoming',
                              style: const TextStyle(
                                fontSize: 10,
                                height: 1,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.settings_outlined, color: colors.body),
              title: const Text('设置'),
              onTap: _openSettings,
            ),
          ],
        ),
      ),
    );
  }
}
