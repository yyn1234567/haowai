import 'package:flutter/material.dart';

import 'board_store.dart';
import 'cloud_tile.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'ui.dart';

// 云端页：按群显示云端内容；隐藏的公告在右下角“隐”按钮打开的隐藏页里。
class CloudPage extends StatefulWidget {
  const CloudPage({
    super.key,
    required this.items,
    required this.nowSec,
    required this.onRefresh,
    required this.onOpen,
    required this.hiddenIds,
    required this.groupNameOf,
    this.conflicts = const [],
    this.onClearConflicts,
  });

  final List<CloudItem> items;
  final int nowSec;
  final Future<void> Function() onRefresh;
  final ValueChanged<CloudItem> onOpen;
  final Set<String> hiddenIds;
  final String Function(String groupId) groupNameOf;
  final List<ConflictCopy> conflicts;
  final Future<void> Function()? onClearConflicts;

  @override
  State<CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<CloudPage> {
  String _group = '';

  @override
  void didUpdateWidget(covariant CloudPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_group.isNotEmpty && !widget.items.any((e) => _inGroup(e, _group))) {
      _group = '';
    }
  }

  bool _inGroup(CloudItem item, String id) => item.groupIds.isNotEmpty
      ? item.groupIds.contains(id)
      : item.groupId == id;

  String _nameOf(CloudItem item) {
    if (item.groupNames.isNotEmpty) return item.groupNames.join('、');
    if (item.groupName.isNotEmpty) return item.groupName;
    return widget.groupNameOf(item.groupId);
  }

  List<CloudItem> _filtered(List<CloudItem> source) => _group.isEmpty
      ? source
      : source.where((e) => _inGroup(e, _group)).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final all = widget.items;
    final visible = _filtered(
      all
          .where((e) => !widget.hiddenIds.contains(e.id))
          .toList(growable: false),
    );
    final groups = <String, String>{};
    for (final item in all) {
      final ids = item.groupIds.isNotEmpty
          ? item.groupIds
          : {if (item.groupId.isNotEmpty) item.groupId};
      for (final id in ids) {
        groups.putIfAbsent(
          id,
          () => widget.groupNameOf(id).isNotEmpty
              ? widget.groupNameOf(id)
              : _nameOf(item),
        );
      }
    }
    final groupIds = groups.keys.toList()
      ..sort((a, b) => groups[a]!.compareTo(groups[b]!));

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 120),
        children: [
          if (groupIds.length > 1)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.gutter,
                  8,
                  AppSpace.gutter,
                  0,
                ),
                children: [
                  _GroupPill(
                    label: '全部',
                    selected: _group.isEmpty,
                    onTap: () => setState(() => _group = ''),
                  ),
                  for (final id in groupIds)
                    _GroupPill(
                      label: groups[id]!,
                      selected: _group == id,
                      onTap: () => setState(() => _group = id),
                    ),
                ],
              ),
            ),
          if (visible.isEmpty) _empty(context),
          for (final item in visible)
            CloudTile(
              item: item,
              groupName: _nameOf(item),
              onTap: () => widget.onOpen(item),
            ),
          if (widget.conflicts.isNotEmpty) ...[
            const SizedBox(height: 8),
            const SectionHeader('冲突记录'),
            for (final c in widget.conflicts) _conflictRow(context, c),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: widget.onClearConflicts,
                  child: const Text('清除记录', style: TextStyle(fontSize: 13)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 140),
      child: Column(
        children: [
          Icon(
            Icons.cloud_done_outlined,
            size: 40,
            color: colors.meta.withValues(alpha: 0.45),
          ),
          const SizedBox(height: AppSpace.m),
          Text('云端没有新内容', style: TextStyle(fontSize: 15, color: colors.meta)),
        ],
      ),
    );
  }

  Widget _conflictRow(BuildContext context, ConflictCopy copy) {
    final colors = AppColors.of(context);
    final t = DateTime.fromMillisecondsSinceEpoch(copy.time);
    String two(int n) => n.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.gutter,
        AppSpace.s,
        AppSpace.gutter,
        AppSpace.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            copy.block.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: colors.body),
          ),
          const SizedBox(height: 2),
          Text(
            '${copy.reason}  ${two(t.month)}-${two(t.day)} '
            '${two(t.hour)}:${two(t.minute)}',
            style: TextStyle(fontSize: 11.5, color: colors.meta),
          ),
        ],
      ),
    );
  }
}

class _GroupPill extends StatelessWidget {
  const _GroupPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? colors.primaryButton : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? colors.primaryButton : colors.divider,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: selected ? colors.primaryButtonFg : colors.body,
            ),
          ),
        ),
      ),
    );
  }
}
