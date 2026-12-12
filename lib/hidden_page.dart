import 'package:flutter/material.dart';

import 'groups.dart';
import 'hidden_store.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'ui.dart';

// 隐藏页：云端页右下角“隐”进来，集中管理被隐藏的云端公告。
class HiddenPage extends StatefulWidget {
  const HiddenPage({super.key});

  @override
  State<HiddenPage> createState() => _HiddenPageState();
}

class _HiddenPageState extends State<HiddenPage> {
  @override
  void initState() {
    super.initState();
    hiddenStore.addListener(_refresh);
    syncEngine.addListener(_refresh);
  }

  @override
  void dispose() {
    hiddenStore.removeListener(_refresh);
    syncEngine.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  String _nameOf(CloudItem item) => item.groupName.isNotEmpty
      ? item.groupName
      : groupStore.nameOf(item.groupId);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final items = syncEngine.cloudItems
        .where((e) => hiddenStore.contains(e.id))
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('隐藏')),
      body: items.isEmpty
          ? Center(
              child: Text(
                '没有隐藏的公告',
                style: TextStyle(fontSize: 15, color: colors.meta),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                final block = item.block ?? item.local;
                final group = _nameOf(item);
                final author = item.entry.author.isNotEmpty
                    ? item.entry.author
                    : '管理端';
                return Column(
                  children: [
                    ListTile(
                      title: Text(
                        block?.title ?? '已删除的公告',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (group.isNotEmpty) group,
                          author,
                        ].join(' · '),
                        style: TextStyle(fontSize: 12, color: colors.meta),
                      ),
                      trailing: TextButton(
                        onPressed: () => hiddenStore.unhide(item.id),
                        child: const Text('取消隐藏'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.gutter,
                      ),
                      child: Divider(height: 1, color: colors.divider),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
