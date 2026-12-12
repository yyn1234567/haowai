import 'package:flutter/material.dart';

import 'board_store.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'time_display.dart';
import 'ui.dart';

// 云端页：只列还没处理完的云端内容
class CloudPage extends StatelessWidget {
  const CloudPage({
    super.key,
    required this.items,
    required this.nowSec,
    required this.onRefresh,
    required this.onOpen,
    required this.onRemoveLocal,
    required this.onKeepLocal,
    this.conflicts = const [],
    this.onClearConflicts,
  });

  final List<CloudItem> items;
  final int nowSec;
  final Future<void> Function() onRefresh;
  final ValueChanged<CloudItem> onOpen;
  final Future<void> Function(String id) onRemoveLocal;
  final Future<void> Function(String id) onKeepLocal;
  final List<ConflictCopy> conflicts;
  final Future<void> Function()? onClearConflicts;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          if (items.isEmpty) _empty(context),
          for (final item in items) _row(context, item),
          if (conflicts.isNotEmpty) ...[
            const SizedBox(height: 8),
            const SectionHeader('冲突记录'),
            for (final c in conflicts) _conflictRow(context, c),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onClearConflicts == null
                      ? null
                      : () => onClearConflicts!(),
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

  Widget _row(BuildContext context, CloudItem item) {
    final colors = AppColors.of(context);
    final block = item.block;
    final title = block?.title ?? item.local?.title ?? '已删除的公告';
    final removed = item.tag == CloudTag.removed;
    final subtitle = block == null
        ? '云端已删除'
        : '${item.tag == CloudTag.modified || item.tag == CloudTag.conflict ? '云端 ' : ''}'
              '${formatListTime(block, nowSec)}';

    return Column(
      children: [
        InkWell(
          onTap: removed ? null : () => onOpen(item),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpace.gutter,
              AppSpace.m,
              removed ? AppSpace.s : AppSpace.m,
              AppSpace.m,
            ),
            child: Row(
              children: [
                _CloudChip(tag: item.tag),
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
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.meta),
                      ),
                    ],
                  ),
                ),
                if (removed) ...[
                  TextButton(
                    onPressed: () => onKeepLocal(item.id),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('保留本地', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    onPressed: () => onRemoveLocal(item.id),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      foregroundColor: colors.danger,
                    ),
                    child: const Text('删除本地', style: TextStyle(fontSize: 12)),
                  ),
                ] else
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
