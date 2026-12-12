import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'app_dialog.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

// 群组详情：名字/人数/识别码/群主/屏蔽开关/解散退群/成员名单。
// 公共群组只显示名字、人数和屏蔽开关。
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
      appBar: AppBar(),
      body: g == null
          ? Center(
              child: Text(
                '群组不存在',
                style: TextStyle(fontSize: 15, color: colors.meta),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.gutter,
                    AppSpace.s,
                    AppSpace.gutter,
                    AppSpace.l,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          g.isPublic ? '公共群组' : g.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: colors.title,
                          ),
                        ),
                      ),
                      if (g.isOwner) ...[
                        const SizedBox(width: 8),
                        Text(
                          '我创建的',
                          style: TextStyle(fontSize: 12, color: colors.meta),
                        ),
                      ],
                      const SizedBox(width: 10),
                      Text(
                        '${g.members} 人',
                        style: TextStyle(fontSize: 13, color: colors.meta),
                      ),
                    ],
                  ),
                ),
                if (!g.isPublic && g.isOwner)
                  _line(
                    context,
                    '识别码',
                    Text(
                      g.code,
                      style: TextStyle(
                        fontSize: 16,
                        letterSpacing: 2,
                        fontWeight: FontWeight.w600,
                        color: colors.title,
                      ),
                    ),
                  ),
                if (!g.isPublic && !g.isOwner)
                  _line(
                    context,
                    '群主',
                    Text(
                      g.creator.isEmpty ? '—' : g.creator,
                      style: TextStyle(fontSize: 15, color: colors.body),
                    ),
                  ),
                SwitchListTile(
                  title: const Text('屏蔽'),
                  value: !g.visible,
                  onChanged: (blocked) => _setVisible(g, !blocked),
                ),
                if (!g.isPublic)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: AppSpace.gutter),
                      child: TextButton(
                        onPressed: _busy ? null : () => _leaveOrDissolve(g),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.danger,
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(g.isOwner ? '解散群组' : '退出群组'),
                      ),
                    ),
                  ),
                if (!g.isPublic) ...[
                  const SizedBox(height: AppSpace.m),
                  const SectionHeader('成员'),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.gutter,
                      0,
                      AppSpace.gutter,
                      0,
                    ),
                    child: Text(
                      g.memberNames.isEmpty ? '—' : g.memberNames.join('，'),
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.7,
                        color: colors.body,
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _line(BuildContext context, String label, Widget value) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.gutter,
        vertical: 10,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 15, color: colors.body),
            ),
          ),
          value,
        ],
      ),
    );
  }
}
