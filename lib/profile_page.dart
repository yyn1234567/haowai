import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'api.dart';
import 'applications_page.dart';
import 'group_detail_page.dart';
import 'groups.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'ui.dart';

// 登录后的个人中心：昵称、我的群组、公共群组、设置；申请统一在右上角信封。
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
  String _action = '';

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
        title: const Text('昵称'),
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

  Future<void> _openGroup(GroupInfo g) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => GroupDetailPage(groupId: g.id)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _create() async {
    if (_action.isNotEmpty) return;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建群组'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 20,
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
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => _action = 'create');
    try {
      await groupStore.create(name);
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _action = '');
    }
  }

  Future<void> _join() async {
    if (_action.isNotEmpty) return;
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('加入群组'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(hintText: '请输入识别码'),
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
            child: const Text('查找'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.length != 6 || !mounted) return;
    setState(() => _action = 'join');
    try {
      final g = await groupStore.lookup(code);
      if (!mounted) return;
      if (g.joined) {
        _snack('已经在群里');
        return;
      }
      if (g.pending) {
        _snack('已申请，等待群主同意');
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(g.name),
          content: Text('群主 ${g.creator}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('申请加入'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await groupStore.requestJoin(g.id, code: code);
      _snack('已申请，等待群主同意');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _action = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final groups = groupStore.groups;
    final publicGroup = groups.where((g) => g.isPublic).firstOrNull;
    final privateGroups = groups.where((g) => !g.isPublic).toList();
    final incoming = groupStore.incoming.length;
    return Scaffold(
      appBar: AppBar(
        actions: [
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
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // 昵称：整行都能点，点了改
          InkWell(
            onTap: _rename,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.gutter,
                AppSpace.l,
                AppSpace.gutter,
                AppSpace.l,
              ),
              child: Text(
                accountStore.username,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: colors.title,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.s),
          _sectionRow(
            context,
            title: '我的群组',
            actions: [
              if (groupStore.canCreate)
                TextButton(
                  onPressed: _action == '' ? _create : null,
                  child: _action == 'create'
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('创建'),
                ),
              TextButton(
                onPressed: _action == '' ? _join : null,
                child: _action == 'join'
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('加入'),
              ),
            ],
          ),
          if (publicGroup != null)
            _navRow(
              context,
              title: '公共群组',
              onTap: () => _openGroup(publicGroup),
            ),
          for (final g in privateGroups)
            _navRow(
              context,
              title: g.name,
              tag: g.isOwner ? '我创建的' : null,
              onTap: () => _openGroup(g),
            ),
          if (publicGroup == null && privateGroups.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.gutter,
                0,
                AppSpace.gutter,
                AppSpace.s,
              ),
              child: Text(
                '还没有加入群组',
                style: TextStyle(fontSize: 13, color: colors.meta),
              ),
            ),
          const SizedBox(height: AppSpace.xl),
          // 设置放在内容最下面，不做置底
          _navRow(
            context,
            title: '设置',
            onTap: _openSettings,
          ),
        ],
      ),
    );
  }

  Widget _sectionRow(
    BuildContext context, {
    required String title,
    List<Widget> actions = const [],
  }) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.gutter,
        0,
        AppSpace.s,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: colors.meta,
              ),
            ),
          ),
          for (final action in actions) action,
        ],
      ),
    );
  }

  Widget _navRow(
    BuildContext context, {
    required String title,
    String? tag,
    required VoidCallback onTap,
  }) {
    final colors = AppColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.gutter,
          vertical: 15,
        ),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: colors.title),
                    ),
                  ),
                  if (tag != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      tag,
                      style: TextStyle(fontSize: 12, color: colors.meta),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: colors.meta),
          ],
        ),
      ),
    );
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}
