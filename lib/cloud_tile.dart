import 'package:flutter/material.dart';

import 'sync_engine.dart';
import 'theme.dart';
import 'ui.dart';

// 云端页 / 隐藏页共用的一行公告，两边样式必须完全一致
class CloudTile extends StatelessWidget {
  const CloudTile({
    super.key,
    required this.item,
    required this.groupName,
    required this.onTap,
  });

  final CloudItem item;
  final String groupName;
  final VoidCallback onTap;

  String _timeText(int ms) {
    if (ms <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final block = item.block;
    final title = block?.title ?? item.local?.title ?? '已删除的公告';
    final removed = item.tag == CloudTag.removed;
    final changeTime = _timeText(item.changeTime);
    final changePerson = item.changePerson.trim();
    final meta = [
      if (groupName.isNotEmpty) groupName,
      if (changePerson.isNotEmpty) changePerson,
      if (removed)
        '云端已删除'
      else if (item.changeTime > 0 &&
          changeTime.isNotEmpty &&
          item.changeAction.isNotEmpty)
        '$changeTime ${item.changeAction}',
    ].join(' · ');

    return Column(
      children: [
        InkWell(
          onTap: onTap,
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
                  child: CloudChip(tag: item.tag),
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
                        !removed &&
                                block != null &&
                                block.attachments.isNotEmpty
                            ? '${block.attachments.length}个附件 · $meta'
                            : meta,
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
}

class CloudChip extends StatelessWidget {
  const CloudChip({super.key, required this.tag});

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
