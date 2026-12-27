import 'dart:async';

import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'board_store.dart';
import 'groups.dart';
import 'popup_flow.dart';
import 'popup_inbox.dart';
import 'theme.dart';
import 'time_display.dart';
import 'ui.dart';

// 消息中心：重要弹窗、群邀请、邀请结果通知和旧的入群申请都统一放在这里
class ApplicationsPage extends StatefulWidget {
  const ApplicationsPage({super.key});

  @override
  State<ApplicationsPage> createState() => _ApplicationsPageState();
}

class _ApplicationsPageState extends State<ApplicationsPage> {
  bool _busy = false;
  bool _clearing = false;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    popupInbox.addListener(_refresh);
    if (accountStore.online) unawaited(_reload());
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
    popupInbox.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    if (_loading) return;
    setState(() => _loading = true);
    final results = await Future.wait([
      groupStore.refresh(),
      popupInbox.refresh(),
    ]);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = results.contains(false);
    });
    if (results.first) await groupStore.markMessagesRead();
  }

  Future<void> _act(Future<void> Function() run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await run();
      await groupStore.markMessagesRead();
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPopup(PopupItem item) async {
    await showPopupDialog(context, item);
    if (!mounted) return;
    await recordPopupRead(item, api: appApi, device: boardStore.deviceId);
  }

  Future<void> _clearMessages() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      await groupStore.clearMessages();
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _deletable({
    required String id,
    required Future<void> Function() remove,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final desktop = theme.platform == TargetPlatform.windows;
    return Dismissible(
      key: ValueKey(id),
      direction: DismissDirection.endToStart,
      background: Container(
        padding: const EdgeInsets.only(right: 20),
        alignment: Alignment.centerRight,
        color: theme.colorScheme.error,
        child: Icon(
          Icons.delete_outline_rounded,
          color: theme.colorScheme.onError,
        ),
      ),
      confirmDismiss: (_) async {
        await _act(remove);
        return false;
      },
      child: desktop
          ? Row(
              children: [
                Expanded(child: child),
                IconButton(
                  tooltip: '删除',
                  onPressed: _busy ? null : () => _act(remove),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
                const SizedBox(width: 8),
              ],
            )
          : child,
    );
  }

  Widget _release(
    String version,
    String notes,
    int createdAt,
    Future<void> Function() remove,
  ) {
    final title = '版本更新 $version';
    final date = createdAt > 0
        ? formatEditorTime(
            DateTime.fromMillisecondsSinceEpoch(createdAt * 1000),
          )
        : null;
    return _deletable(
      id: 'release:$version',
      remove: remove,
      child: ListTile(
        title: Text(title),
        subtitle: Text(notes, maxLines: 2, overflow: TextOverflow.ellipsis),
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            scrollable: true,
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (date != null) ...[
                  Text(
                    date,
                    style: TextStyle(
                      color: AppColors.of(ctx).meta,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SelectableText(
                  notes,
                  style: const TextStyle(fontSize: 15, height: 1.65),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final rows = <Widget>[
      for (final p in popupInbox.items)
        _deletable(
          id: 'popup:${p.id}',
          remove: () => popupInbox.delete(p),
          child: ListTile(
            title: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: p.important
                      ? const ImportantBadge()
                      : Icon(
                          Icons.star_rounded,
                          size: 19,
                          color: colors.soonFg,
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    p.body,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      fontWeight: p.read ? FontWeight.w400 : FontWeight.w600,
                      color: colors.title,
                    ),
                  ),
                ),
              ],
            ),
            onTap: () => _openPopup(p),
          ),
        ),
      if (groupStore.release case final release?)
        _release(
          release.version,
          release.notes,
          release.createdAt,
          () => groupStore.deleteRelease(release.version),
        ),
      for (final invite in groupStore.invites)
        _deletable(
          id: 'invite:${invite.groupId}',
          remove: () => groupStore.deleteInvite(invite),
          child: ListTile(
            title: Text('${invite.inviter}邀请你加入群组${invite.groupName}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _act(
                          () => groupStore.respondInvite(
                            invite.groupId,
                            accept: false,
                          ),
                        ),
                  child: const Text('拒绝'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _act(
                          () => groupStore.respondInvite(
                            invite.groupId,
                            accept: true,
                          ),
                        ),
                  child: const Text('同意'),
                ),
              ],
            ),
          ),
        ),
      for (final r in groupStore.incoming)
        _deletable(
          id: 'incoming:${r.groupId}:${r.memberId}',
          remove: () => groupStore.deleteIncoming(r),
          child: ListTile(
            title: Text(r.groupName.isEmpty ? '群组' : r.groupName),
            subtitle: Text(
              '${r.username} 申请加入',
              style: TextStyle(fontSize: 12, color: colors.meta),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _act(() => groupStore.reject(r)),
                  child: const Text('拒绝'),
                ),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _act(() => groupStore.approve(r)),
                  child: const Text('同意'),
                ),
              ],
            ),
          ),
        ),
      for (final g in groupStore.pending)
        _deletable(
          id: 'pending:${g.id}',
          remove: () => groupStore.deletePending(g),
          child: ListTile(
            title: Text(g.name),
            subtitle: Text(
              '已申请',
              style: TextStyle(fontSize: 12, color: colors.meta),
            ),
            trailing: Text(
              '待同意',
              style: TextStyle(fontSize: 12, color: colors.meta),
            ),
          ),
        ),
      for (final m in groupStore.messages)
        _deletable(
          id: 'message:${m.id}',
          remove: () => groupStore.deleteNotification(m),
          child: ListTile(
            title: Text(m.body),
            subtitle: m.groupName.isEmpty
                ? null
                : Text(
                    m.groupName,
                    style: TextStyle(fontSize: 12, color: colors.meta),
                  ),
          ),
        ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('消息'),
        actions: [
          IconButton(
            tooltip: '清除消息',
            onPressed: _clearing ? null : _clearMessages,
            icon: _clearing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.clear_all_rounded, size: 22),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: rows.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 120),
                    child: Center(
                      child: _loading
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : _failed
                          ? TextButton(
                              onPressed: _reload,
                              child: const Text('重试'),
                            )
                          : Text(
                              '暂无消息',
                              style: TextStyle(
                                fontSize: 15,
                                color: colors.meta,
                              ),
                            ),
                    ),
                  ),
                ],
              )
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 32),
                itemCount: rows.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  indent: AppSpace.gutter,
                  endIndent: AppSpace.gutter,
                  color: colors.divider,
                ),
                itemBuilder: (_, i) => rows[i],
              ),
      ),
    );
  }
}
