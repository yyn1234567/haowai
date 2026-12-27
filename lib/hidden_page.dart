import 'package:flutter/material.dart';

import 'cloud_tile.dart';
import 'groups.dart';
import 'hidden_store.dart';
import 'sync_engine.dart';
import 'theme.dart';

// 隐藏页：从云端页右下角“隐”图标进入
class HiddenPage extends StatefulWidget {
  const HiddenPage({super.key, required this.onOpen});

  final ValueChanged<CloudItem> onOpen;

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

  String _nameOf(CloudItem item) {
    if (item.groupNames.isNotEmpty) return item.groupNames.join('、');
    if (item.groupName.isNotEmpty) return item.groupName;
    return groupStore.nameOf(item.groupId);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final items = syncEngine.cloudItems
        .where((e) => hiddenStore.contains(e.id))
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('隐藏的公告')),
      body: items.isEmpty
          ? Center(
              child: Text(
                '没有隐藏的公告',
                style: TextStyle(fontSize: 15, color: colors.meta),
              ),
            )
          : ListView.builder(
              key: const PageStorageKey('hidden'),
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                return CloudTile(
                  item: item,
                  groupName: _nameOf(item),
                  onTap: () => widget.onOpen(item),
                );
              },
            ),
    );
  }
}
