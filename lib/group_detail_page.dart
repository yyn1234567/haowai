import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'app_dialog.dart';
import 'groups.dart';
import 'invite_dialog.dart';
import 'theme.dart';
import 'ui.dart';

// 群组详情：标题、解散/退出、成员；公共群组的屏蔽
class GroupDetailPage extends StatefulWidget {
  const GroupDetailPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<GroupDetailPage> createState() => _GroupDetailPageState();
}

class _GroupDetailPageState extends State<GroupDetailPage> {
  bool _busy = false;
  final Set<String> _removing = {};

  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    if (accountStore.online) {
      groupStore.load(force: true, maxAge: const Duration(seconds: 30));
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
      message: dissolve ? '群内的公告会被一起删除' : null,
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

  Future<void> _removeMember(GroupInfo g, GroupMember member) async {
    if (_removing.contains(member.id)) return;
    final ok = await showAppConfirm(
      context,
      title: '移除这个成员？',
      message: member.username.isEmpty ? null : member.username,
      confirmLabel: '移除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _removing.add(member.id));
    try {
      await groupStore.removeMember(g.id, member.id);
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _removing.remove(member.id));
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
                    children: [
                      Expanded(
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
                      const SizedBox(width: 8),
                      Text(
                        '${g.members} 人',
                        style: TextStyle(fontSize: 13, color: colors.meta),
                      ),
                      if (!g.isPublic) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: _busy ? null : () => _leaveOrDissolve(g),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.danger,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                      ],
                    ],
                  ),
                ),
                if (g.isPublic)
                  SwitchListTile(
                    title: const Text('屏蔽'),
                    value: groupStore.publicBlocked || !g.visible,
                    onChanged: groupStore.publicBlocked
                        ? null
                        : (blocked) => _setVisible(g, !blocked),
                  ),
                if (!g.isPublic) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.gutter,
                      AppSpace.s,
                      AppSpace.gutter,
                      AppSpace.xs,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '成员',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.5,
                              color: colors.meta,
                            ),
                          ),
                        ),
                        if (g.isOwner)
                          IconButton(
                            tooltip: '邀请成员',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 32,
                              height: 32,
                            ),
                            onPressed: () =>
                                showGroupInvitePage(context, group: g),
                            icon: Icon(Icons.add, size: 20, color: colors.meta),
                          ),
                      ],
                    ),
                  ),
                  if (g.memberList.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.gutter,
                        8,
                        AppSpace.gutter,
                        8,
                      ),
                      child: Text(
                        g.memberNames.isEmpty ? '—' : g.memberNames.join('，'),
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.7,
                          color: colors.body,
                        ),
                      ),
                    )
                  else
                    for (final m in g.memberList)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.gutter,
                          8,
                          AppSpace.gutter - 6,
                          8,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                m.username.isEmpty ? '未注册' : m.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.4,
                                  color: colors.body,
                                ),
                              ),
                            ),
                            if (g.isOwner && !m.isOwner)
                              SizedBox(
                                width: 32,
                                height: 36,
                                child: IconButton(
                                  tooltip: '移除成员',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 32,
                                    height: 36,
                                  ),
                                  onPressed: _removing.contains(m.id)
                                      ? null
                                      : () => _removeMember(g, m),
                                  icon: _removing.contains(m.id)
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Icon(
                                          Icons.remove,
                                          size: 20,
                                          color: colors.meta,
                                        ),
                                ),
                              ),
                          ],
                        ),
                      ),
                ],
              ],
            ),
    );
  }
}
