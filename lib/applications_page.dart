import 'package:flutter/material.dart';

import 'account.dart';
import 'api.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

// 加入申请：收到的申请 + 我发出的申请，统一从个人中心的信封进入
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

  Future<void> _approve(JoinRequestItem r) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await groupStore.approve(r);
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject(JoinRequestItem r) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await groupStore.reject(r);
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
    final incoming = groupStore.incoming;
    final pending = groupStore.pending;
    return Scaffold(
      appBar: AppBar(title: const Text('申请')),
      body: RefreshIndicator(
        onRefresh: () => groupStore.load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const SectionHeader('收到的申请'),
            if (incoming.isEmpty)
              const ListTile(title: Text('没有待处理的申请'))
            else
              for (final r in incoming)
                ListTile(
                  title: Text(r.username),
                  subtitle: Text(
                    '申请加入 ${r.groupName}',
                    style: TextStyle(fontSize: 12, color: colors.meta),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : () => _reject(r),
                        child: const Text('拒绝'),
                      ),
                      FilledButton(
                        onPressed: _busy ? null : () => _approve(r),
                        child: const Text('同意'),
                      ),
                    ],
                  ),
                ),
            const Divider(height: 1),
            const SectionHeader('我发出的申请'),
            if (pending.isEmpty)
              const ListTile(title: Text('没有申请中的群组'))
            else
              for (final g in pending)
                ListTile(
                  title: Text(g.name),
                  subtitle: Text(
                    '群主 ${g.creator}',
                    style: TextStyle(fontSize: 12, color: colors.meta),
                  ),
                  trailing: Text(
                    '待同意',
                    style: TextStyle(fontSize: 12, color: colors.meta),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
