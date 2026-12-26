import 'package:flutter/material.dart';

import 'api.dart';
import 'block_images.dart';
import 'display_settings.dart';
import 'model.dart';
import 'status.dart';
import 'theme.dart';
import 'time_display.dart';
import 'ui.dart';

class HomeTabs extends StatelessWidget implements PreferredSizeWidget {
  const HomeTabs({
    super.key,
    required this.tab,
    required this.cloudCount,
    required this.onChanged,
  });

  final int tab;
  final int cloudCount;
  final ValueChanged<int> onChanged;

  @override
  Size get preferredSize => const Size.fromHeight(46);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.gutter,
        0,
        AppSpace.gutter,
        10,
      ),
      child: Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.imagePlaceholder,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            _segment(context, '我的', 0, null),
            _segment(context, '云端', 1, cloudCount),
          ],
        ),
      ),
    );
  }

  Widget _segment(BuildContext context, String label, int index, int? count) {
    final colors = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final selected = tab == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: selected ? scheme.surface : null,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? colors.title : colors.meta,
                  ),
                ),
                if (count != null && count > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// 右上角状态栏：状态变化时淡入淡出，宽度平滑收缩，到时间后渐进消失
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status, this.onTap});

  final AppStatus status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = status.label;
    final color = statusColor(status, context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 420),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.centerRight,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        axis: Axis.horizontal,
        alignment: Alignment.centerLeft,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: label == null
          ? const SizedBox.shrink(key: ValueKey('idle'))
          : GestureDetector(
              key: ValueKey(label),
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40, maxWidth: 120),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (status == AppStatus.connecting)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: color,
                          ),
                        )
                      else
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: color),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({
    required this.phase,
    required this.label,
    this.gray = false,
    this.green = false,
  });

  final BlockPhase phase;
  final String label;
  final bool gray;
  final bool green;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (bg, fg) = green
        ? (colors.ongoingBg, colors.ongoingFg)
        : gray
        ? (colors.expiredBg, colors.expiredFg)
        : switch (phase) {
            BlockPhase.ongoing => (colors.ongoingBg, colors.ongoingFg),
            BlockPhase.soon => (colors.soonBg, colors.soonFg),
            BlockPhase.expired => (colors.expiredBg, colors.expiredFg),
            BlockPhase.normal => (colors.expiredBg, colors.expiredFg),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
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

enum _SyncIconKind { changed, uploaded, local }

class _SyncStatusIcon extends StatelessWidget {
  const _SyncStatusIcon({required this.kind, required this.color});

  final _SyncIconKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = switch (kind) {
      _SyncIconKind.changed => Icons.circle_outlined,
      _SyncIconKind.uploaded => Icons.check_rounded,
      _SyncIconKind.local => Icons.cloud_off_outlined,
    };
    return TweenAnimationBuilder<double>(
      key: ValueKey(kind),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, value, child) => Opacity(opacity: value, child: child),
      child: Icon(icon, size: 13, color: color),
    );
  }
}

class BlockItem extends StatelessWidget {
  const BlockItem({
    super.key,
    required this.block,
    required this.phase,
    required this.completed,
    required this.pinned,
    required this.uploaded,
    required this.showStatus,
    required this.changed,
    required this.nowSec,
    required this.api,
    required this.last,
    required this.onTap,
  });

  final Block block;
  final BlockPhase phase;
  final bool completed;
  final bool pinned;
  final bool uploaded;
  final bool showStatus;
  final bool changed;
  final int nowSec;
  final Api api;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final expired = phase == BlockPhase.expired;
    final gray = expired || completed;
    final label = completed && !expired
        ? '已完成'
        : block.phaseLabelAt(nowSec, phase);
    final titleColor = gray ? colors.expiredFg : colors.title;
    final bodyColor = gray ? colors.expiredFg : colors.body;
    final metaColor = gray ? colors.expiredFg : colors.meta;
    final timeColor = gray
        ? colors.expiredFg
        : switch (phase) {
            BlockPhase.ongoing => colors.ongoingFg,
            BlockPhase.soon => colors.soonFg,
            BlockPhase.expired => colors.expiredFg,
            BlockPhase.normal => colors.meta,
          };
    final time = block.activeTimeAt(nowSec);
    final showDetails = bodyDisplayController.mode != BodyDisplayMode.hidden;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            block.title,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: titleColor,
                            ),
                          ),
                        ),
                        if (label != null) ...[
                          const SizedBox(width: 8),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: _PhaseChip(
                              phase: phase,
                              label: label,
                              gray: expired,
                              green: completed && !expired,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (block.body.isNotEmpty && showDetails) ...[
                      const SizedBox(height: 6),
                      BodyPreview(
                        text: block.body,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.6,
                          color: bodyColor,
                        ),
                        mode: bodyDisplayController.mode,
                        lines: bodyDisplayController.lines,
                      ),
                    ],
                    if (showDetails && block.source.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '出处 ',
                              style: TextStyle(fontSize: 12, color: metaColor),
                            ),
                            TextSpan(
                              text: block.source,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: bodyColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (showDetails && block.hasLink) ...[
                      for (final link in block.links) ...[
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(
                              Icons.link_rounded,
                              size: 13,
                              color: metaColor,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: link.label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: bodyColor,
                                      ),
                                    ),
                                    const TextSpan(text: '  '),
                                    TextSpan(
                                      text: link.url,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: metaColor,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    if (block.attachments.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${block.attachments.length}个附件',
                        style: TextStyle(fontSize: 13, color: colors.meta),
                      ),
                    ],
                    if (showDetails && block.images.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      BlockImages(
                        api: api,
                        names: block.images,
                        dimmed: gray,
                        singleImageMaxHeight: 240,
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${time.label}  ',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: metaColor,
                                  ),
                                ),
                                TextSpan(
                                  text: formatListTime(block, nowSec),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: timeColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (showStatus) ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: _SyncStatusIcon(
                              kind: changed
                                  ? _SyncIconKind.changed
                                  : uploaded
                                  ? _SyncIconKind.uploaded
                                  : _SyncIconKind.local,
                              color: changed
                                  ? colors.soonFg
                                  : uploaded
                                  ? colors.ongoingFg.withValues(alpha: 0.8)
                                  : metaColor,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // 置顶的细条做短、往内缩，避免看成屏幕边缘的滚动条
            if (pinned)
              Positioned(
                left: 8,
                top: 16,
                bottom: 16,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: colors.pinnedBar,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
          ],
        ),
        if (!last) Divider(height: 1, thickness: 1, indent: 20, endIndent: 20),
      ],
    );
  }
}

class BodyPreview extends StatelessWidget {
  const BodyPreview({
    super.key,
    required this.text,
    required this.style,
    required this.mode,
    required this.lines,
  });

  final String text;
  final TextStyle style;
  final BodyDisplayMode mode;
  final int lines;

  // 同一段文字、同一宽度和字号只量一次行数；滚动和重建时不再跑 TextPainter
  static final Map<String, int> _lineCache = {};
  static final List<String> _lineCacheOrder = [];

  int _lineCount(
    double width,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final key =
        '${style.fontSize}|${style.fontWeight?.value}|${style.height}|'
        '${style.letterSpacing}|${style.wordSpacing}|${style.fontFamily}|'
        '${width.toStringAsFixed(1)}|${scaler.scale(1).toStringAsFixed(2)}|'
        '${direction.index}|$text';
    final hit = _lineCache[key];
    if (hit != null) return hit;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: width);
    final count = painter.computeLineMetrics().length;
    painter.dispose();
    _lineCache[key] = count;
    _lineCacheOrder.add(key);
    while (_lineCacheOrder.length > 200) {
      _lineCache.remove(_lineCacheOrder.removeAt(0));
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    if (mode == BodyDisplayMode.full) {
      return Text(text, style: style);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = _lineCount(
          constraints.maxWidth,
          style,
          MediaQuery.textScalerOf(context),
          Directionality.of(context),
        );

        final int cap;
        if (mode == BodyDisplayMode.lines) {
          cap = lines;
        } else {
          cap = count <= 10 ? count : 7;
        }
        if (cap <= 0 || count <= cap) {
          return Text(text, style: style);
        }

        final shown = cap + 1;
        final fadeStart = cap / shown;
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [
              Color(0xFFFFFFFF),
              Color(0xFFFFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: [0, fadeStart, 1],
          ).createShader(rect),
          child: Text(
            text,
            style: style,
            maxLines: shown,
            overflow: TextOverflow.clip,
          ),
        );
      },
    );
  }
}

// 引导用的曲虚线
