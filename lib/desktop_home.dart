import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui.dart';

class DesktopHomeLayout extends StatefulWidget {
  const DesktopHomeLayout({
    super.key,
    required this.leftTitle,
    required this.rightTitle,
    this.rightCount,
    this.leftAction,
    this.rightAction,
    required this.left,
    required this.right,
    this.initialSplit = 0.47,
    this.minPaneWidth = 320,
  });

  final String leftTitle;
  final String rightTitle;
  final int? rightCount;
  final Widget? leftAction;
  final Widget? rightAction;
  final Widget left;
  final Widget right;
  final double initialSplit;
  final double minPaneWidth;

  @override
  State<DesktopHomeLayout> createState() => _DesktopHomeLayoutState();
}

class _DesktopHomeLayoutState extends State<DesktopHomeLayout> {
  final FocusNode _dividerFocusNode = FocusNode(debugLabel: 'desktop split');
  late double _split = widget.initialSplit.clamp(0.01, 0.99);
  bool _dividerFocused = false;

  @override
  void dispose() {
    _dividerFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const dividerExtent = 9.0;
        final contentWidth = constraints.maxWidth - dividerExtent;
        final canResize = contentWidth >= widget.minPaneWidth * 2;
        final minRatio = canResize ? widget.minPaneWidth / contentWidth : 0.5;
        final ratio = canResize ? _split.clamp(minRatio, 1 - minRatio) : 0.5;
        return Row(
          children: [
            SizedBox(
              key: const ValueKey('desktop-left-pane'),
              width: contentWidth * ratio,
              child: _pane(widget.leftTitle, widget.leftAction, widget.left),
            ),
            Semantics(
              label: '调整分栏宽度',
              value: '${(ratio * 100).round()}%',
              increasedValue:
                  '${((ratio + 0.02).clamp(minRatio, 1 - minRatio) * 100).round()}%',
              decreasedValue:
                  '${((ratio - 0.02).clamp(minRatio, 1 - minRatio) * 100).round()}%',
              onIncrease: canResize
                  ? () => _setSplit(ratio + 0.02, minRatio)
                  : null,
              onDecrease: canResize
                  ? () => _setSplit(ratio - 0.02, minRatio)
                  : null,
              child: FocusableActionDetector(
                enabled: canResize,
                focusNode: _dividerFocusNode,
                onShowFocusHighlight: (value) {
                  if (_dividerFocused != value) {
                    setState(() => _dividerFocused = value);
                  }
                },
                shortcuts: {
                  const SingleActivator(LogicalKeyboardKey.arrowLeft):
                      const _NudgeDivider(-0.02),
                  const SingleActivator(LogicalKeyboardKey.arrowRight):
                      const _NudgeDivider(0.02),
                },
                actions: {
                  _NudgeDivider: CallbackAction<_NudgeDivider>(
                    onInvoke: (intent) {
                      _setSplit(ratio + intent.delta, minRatio);
                      return null;
                    },
                  ),
                },
                child: MouseRegion(
                  cursor: canResize
                      ? SystemMouseCursors.resizeColumn
                      : SystemMouseCursors.basic,
                  child: GestureDetector(
                    key: const ValueKey('desktop-split-divider'),
                    behavior: HitTestBehavior.opaque,
                    onTap: canResize ? _dividerFocusNode.requestFocus : null,
                    onHorizontalDragUpdate: canResize
                        ? (details) => _setSplit(
                            ratio + details.delta.dx / contentWidth,
                            minRatio,
                          )
                        : null,
                    child: SizedBox(
                      width: dividerExtent,
                      height: double.infinity,
                      child: Center(
                        child: Container(
                          width: _dividerFocused ? 2 : 1,
                          color: Theme.of(context).dividerTheme.color,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _pane(
                widget.rightTitle,
                widget.rightAction,
                widget.right,
                count: widget.rightCount,
              ),
            ),
          ],
        );
      },
    );
  }

  void _setSplit(double value, double minRatio) {
    final next = value.clamp(minRatio, 1 - minRatio);
    if ((next - _split).abs() < 0.001) return;
    setState(() => _split = next);
  }

  Widget _pane(String title, Widget? action, Widget child, {int? count}) {
    return Column(
      children: [
        SizedBox(
          height: 54,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.sectionTitle,
                        ),
                      ),
                      if (count != null) ...[
                        const SizedBox(width: AppSpace.s),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.s,
                            vertical: AppSpace.xs,
                          ),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(
                              AppRadius.small,
                            ),
                          ),
                          child: Text('$count', style: AppType.metadata),
                        ),
                      ],
                    ],
                  ),
                ),
                ?action,
              ],
            ),
          ),
        ),
        Divider(height: 1, color: Theme.of(context).dividerTheme.color),
        Expanded(child: child),
      ],
    );
  }
}

class _NudgeDivider extends Intent {
  const _NudgeDivider(this.delta);

  final double delta;
}
