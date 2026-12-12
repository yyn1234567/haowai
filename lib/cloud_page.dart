import 'package:flutter/material.dart';

import 'board_store.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'ui.dart';

// 云端页：按群显示云端内容；隐藏的公告挪到右下角“隐”按钮打开的隐藏页。
class CloudPage extends StatefulWidget {
  const CloudPage({
    super.key,
    required this.items,
    required this.nowSec,
    required this.onRefresh,
    required this.onOpen,
    required this.onOpenHidden,
    required this.hiddenIds,
    required this.groupNameOf,
    this.conflicts = const [],
    this.onClearConflicts,
  });

  final List<CloudItem> items;
  final int nowSec;
  final Future<void> Function() onRefresh;
  final ValueChanged<CloudItem> onOpen;
  final VoidCallback onOpenHidden;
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
    if (_group.isNotEmpty && !widget.items.any((e) => e.groupId == _group)) {
      _group = '';
    }
  }

  String _nameOf(CloudItem item) => item.groupName.isNotEmpty
      ? item.groupName
      : widget.groupNameOf(item.groupId);

  List<CloudItem> _filtered(List<CloudItem> source) => _group.isEmpty
      ? source
      : source.where((e) => e.groupId == _group).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final all = widget.items;
    final visible = _filtered(
      all
          .where((e) => !widget.hiddenIds.contains(e.id))
          .toList(growable: false),
    );
    final groups = <String, String>{};
    for (final item in all) {
      if (item.groupId.isEmpty) continue;
      groups.putIfAbsent(item.groupId, () => _nameOf(item));
    }
    final groupIds = groups.keys.toList()
      ..sort((a, b) => groups[a]!.compareTo(groups[b]!));
    final hiddenCount = all.where((e) => widget.hiddenIds.contains(e.id)).length;

    return Stack(
      children: [
        RefreshIndicator(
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
              for (final item in visible) _row(context, item),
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
        ),
        // 右下角“隐”：背景色小按钮，进隐藏页
        Positioned(
          right: 16,
          bottom: 20,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onOpenHidden,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      '隐',
                      style: TextStyle(fontSize: 14, color: colors.meta),
                    ),
                    if (hiddenCount > 0)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 14),
                          height: 14,
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colors.danger,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            '$hiddenCount',
                            style: const TextStyle(
                              fontSize: 9,
                              height: 1,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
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

  String _timeText(int ms) {
    if (ms <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Widget _row(BuildContext context, CloudItem item) {
    final colors = AppColors.of(context);
    final block = item.block;
    final title = block?.title ?? item.local?.title ?? '已删除的公告';
    final removed = item.tag == CloudTag.removed;
    final groupName = _nameOf(item);
    final author = item.entry.author.isNotEmpty ? item.entry.author : '管理端';
    final updated = _timeText(item.entry.updatedAt);
    final meta = [
      if (groupName.isNotEmpty) groupName,
      if (!removed) author,
      if (removed) '云端已删除' else if (updated.isNotEmpty) '$updated 更新',
    ].join(' · ');

    return Column(
      children: [
        InkWell(
          onTap: () => widget.onOpen(item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.gutter,
              AppSpace.m,
              AppSpace.m,
              AppSpace.m,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: _CloudChip(tag: item.tag),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: removed ? colors.expiredFg : colors.title,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.meta),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 18, color: colors.meta),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
          child: Divider(height: 1, color: colors.divider),
        ),
      ],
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

class _CloudChip extends StatelessWidget {
  const _CloudChip({required this.tag});

  final CloudTag tag;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (bg, fg) = switch (tag) {
      CloudTag.conflict => (
        colors.danger.withValues(alpha: 0.12),
        colors.danger,
      ),
      CloudTag.modified => (colors.soonBg, colors.soonFg),
      CloudTag.added => (colors.ongoingBg, colors.ongoingFg),
      CloudTag.removed => (colors.expiredBg, colors.expiredFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        tag.label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: fg,
        ),
      ),
    );
  }
}
