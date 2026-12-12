import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'api.dart';
import 'group_detail_page.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

// 群组管理：我的群组 + 新建 / 加入；申请在个人中心的信封里
class GroupsPage extends StatefulWidget {
  const GroupsPage({super.key});

  @override
  State<GroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends State<GroupsPage> {
  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    if (accountStore.online) {
      groupStore.load(force: true);
    }
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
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

  Future<void> _create() async {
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
    try {
      await groupStore.create(name);
      if (!mounted) return;
      final g = groupStore.myGroup;
      if (g != null && g.code.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('识别码'),
            content: Text(
              g.code,
              style: const TextStyle(fontSize: 24, letterSpacing: 4),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      }
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _join() async {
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
    }
  }

  Future<void> _open(GroupInfo g) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => GroupDetailPage(groupId: g.id)));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final groups = groupStore.groups;
    return Scaffold(
      appBar: AppBar(
        title: const Text('群组'),
        actions: [
          IconButton(
            tooltip: '新建群组',
            onPressed: groupStore.canCreate ? _create : null,
            icon: const Icon(Icons.add, size: 22),
          ),
          TextButton(onPressed: _join, child: const Text('加入')),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => groupStore.load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const SectionHeader('我的群组'),
            for (final g in groups)
              ListTile(
                onTap: () => _open(g),
                title: Text(g.name),
                subtitle: Text(
                  g.isPublic
                      ? '公共群组'
                      : g.isOwner
                      ? '我创建的 · ${g.members} 人'
                      : '群主 ${g.creator} · ${g.members} 人',
                  style: TextStyle(fontSize: 12, color: colors.meta),
                ),
                trailing: Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: colors.meta,
                ),
              ),
            if (groups.isEmpty) const ListTile(title: Text('还没有加入群组')),
          ],
        ),
      ),
    );
  }
}
