import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'app_dialog.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

// 群组详情：识别码、成员数、是否接收公告、退出/解散
class GroupDetailPage extends StatefulWidget {
  const GroupDetailPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<GroupDetailPage> createState() => _GroupDetailPageState();
}

class _GroupDetailPageState extends State<GroupDetailPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    if (accountStore.online) groupStore.load(force: true);
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _setVisible(GroupInfo g, bool value) async {
    try {
      await groupStore.setVisible(g.id, value);
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _leaveOrDissolve(GroupInfo g) async {
    final dissolve = g.isOwner;
    final ok = await showAppConfirm(
      context,
      title: dissolve ? '解散这个群组？' : '退出这个群组？',
      message: dissolve ? '群内公告会一起删除' : null,
      confirmLabel: dissolve ? '解散' : '退出',
      destructive: true,
    );
    if (!ok || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      if (dissolve) {
        await groupStore.dissolve(g.id);
      } else {
        await groupStore.leave(g.id);
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final g = groupStore.groupOf(widget.groupId);
    return Scaffold(
      appBar: AppBar(title: Text(g?.name ?? '群组')),
      body: g == null
          ? const Center(child: Text('群组不存在'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.gutter,
                    AppSpace.l,
                    AppSpace.gutter,
                    AppSpace.l,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          g.name,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: colors.title,
                          ),
                        ),
                      ),
                      if (g.isOwner)
                        Text(
                          '我创建的',
                          style: TextStyle(fontSize: 12, color: colors.meta),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (g.isPublic)
                  ListTile(
                    title: const Text('群组'),
                    trailing: Text(
                      '公共群组',
                      style: TextStyle(color: colors.meta),
                    ),
                  )
                else if (g.isOwner)
                  ListTile(
                    title: const Text('识别码'),
                    trailing: Text(
                      g.code,
                      style: TextStyle(
                        fontSize: 16,
                        letterSpacing: 2,
                        fontWeight: FontWeight.w600,
                        color: colors.title,
                      ),
                    ),
                  ),
                ListTile(
                  title: const Text('成员'),
                  trailing: Text(
                    '${g.members} 人',
                    style: TextStyle(color: colors.meta),
                  ),
                ),
                if (!g.isPublic)
                  ListTile(
                    title: const Text('群主'),
                    trailing: Text(
                      g.creator.isEmpty ? '—' : g.creator,
                      style: TextStyle(color: colors.meta),
                    ),
                  ),
                SwitchListTile(
                  title: const Text('接收公告'),
                  value: g.visible,
                  onChanged: (v) => _setVisible(g, v),
                ),
                if (!g.isPublic) ...[
                  const Divider(height: 1),
                  ListTile(
                    title: Text(
                      g.isOwner ? '解散群组' : '退出群组',
                      style: TextStyle(color: colors.danger),
                    ),
                    onTap: _busy ? null : () => _leaveOrDissolve(g),
                  ),
                ],
              ],
            ),
    );
  }
}
