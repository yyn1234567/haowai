import 'dart:async';

import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

// 消息中心：群邀请、邀请结果通知和旧的入群申请都统一放在这里
class ApplicationsPage extends StatefulWidget {
  const ApplicationsPage({super.key});

  @override
  State<ApplicationsPage> createState() => _ApplicationsPageState();
}

class _ApplicationsPageState extends State<ApplicationsPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
    if (accountStore.online) unawaited(_reload());
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _reload() async {
    try {
      await groupStore.load(force: true);
      await groupStore.markMessagesRead();
    } catch (_) {}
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

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final rows = <Widget>[
      for (final invite in groupStore.invites)
        ListTile(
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
      for (final r in groupStore.incoming)
        ListTile(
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
      for (final g in groupStore.pending)
        ListTile(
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
      for (final m in groupStore.messages)
        ListTile(
          title: Text(m.body),
          subtitle: m.groupName.isEmpty
              ? null
              : Text(
                  m.groupName,
                  style: TextStyle(fontSize: 12, color: colors.meta),
                ),
        ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('消息')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: rows.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 120),
                    child: Center(
                      child: Text(
                        '暂无消息',
                        style: TextStyle(fontSize: 15, color: colors.meta),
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
