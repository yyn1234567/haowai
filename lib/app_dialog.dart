import 'package:flutter/material.dart';

import 'theme.dart';

// 共用的选项/确认弹窗。选项做成有厚度的圆角块
class AppChoice<T> {
  const AppChoice({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.destructive = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final bool destructive;
}

class AppDialogAction<T> {
  const AppDialogAction({
    required this.label,
    required this.value,
    this.destructive = false,
  });

  final String label;
  final T value;
  final bool destructive;
}

Future<T?> showAppChoiceDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  required List<AppChoice<T>> choices,
  T? selected,
  List<AppDialogAction<T>> actions = const [],
  String cancelLabel = '取消',
  String? confirmLabel,
}) {
  return showDialog<T>(
    context: context,
    builder: (ctx) => _AppChoiceDialog<T>(
      title: title,
      message: message,
      choices: choices,
      selected: selected,
      actions: actions,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
    ),
  );
}

class _AppChoiceDialog<T> extends StatefulWidget {
  const _AppChoiceDialog({
    required this.title,
    required this.message,
    required this.choices,
    required this.selected,
    required this.actions,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final String? message;
  final List<AppChoice<T>> choices;
  final T? selected;
  final List<AppDialogAction<T>> actions;
  final String cancelLabel;
  final String? confirmLabel;

  @override
  State<_AppChoiceDialog<T>> createState() => _AppChoiceDialogState<T>();
}

class _AppChoiceDialogState<T> extends State<_AppChoiceDialog<T>> {
  late T? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected;
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final message = widget.message;
    final choices = widget.choices;
    final actions = widget.actions;
    final cancelLabel = widget.cancelLabel;
    final confirmLabel = widget.confirmLabel;
    final colors = AppColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.62;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      title: Text(title),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (message != null && message.trim().isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.55,
                      color: colors.meta,
                    ),
                  ),
                ),
              ],
              for (final choice in choices)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: _ChoiceTile(
                    label: choice.label,
                    subtitle: choice.subtitle,
                    icon: choice.icon,
                    destructive: choice.destructive,
                    selected: _selected == choice.value,
                    onTap: () {
                      if (confirmLabel == null) {
                        Navigator.pop(context, choice.value);
                      } else {
                        setState(() => _selected = choice.value);
                      }
                    },
                    primary: primary,
                    colors: colors,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        for (final action in actions)
          TextButton(
            onPressed: () => Navigator.pop(context, action.value),
            style: action.destructive
                ? TextButton.styleFrom(foregroundColor: colors.danger)
                : null,
            child: Text(action.label),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(cancelLabel),
        ),
        if (confirmLabel != null)
          FilledButton(
            onPressed: _selected == null
                ? null
                : () => Navigator.pop(context, _selected),
            style: FilledButton.styleFrom(
              backgroundColor: colors.primaryButton,
              foregroundColor: colors.primaryButtonFg,
            ),
            child: Text(confirmLabel),
          ),
      ],
    );
  }
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.primary,
    required this.colors,
    this.subtitle,
    this.icon,
    this.destructive = false,
  });

  final String label;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final bool destructive;
  final VoidCallback onTap;
  final Color primary;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final accent = destructive ? colors.danger : primary;
    final bg = selected
        ? primary.withValues(alpha: 0.10)
        : colors.imagePlaceholder.withValues(alpha: 0.72);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: selected
                  ? primary.withValues(alpha: 0.38)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: destructive ? accent : colors.body),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: destructive ? accent : colors.title,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: colors.meta,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (selected)
                Icon(Icons.check_circle_rounded, size: 21, color: primary)
              else
                Icon(
                  Icons.circle_outlined,
                  size: 19,
                  color: colors.meta.withValues(alpha: 0.45),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final colors = AppColors.of(ctx);
      return AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 10),
        contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        title: Text(title),
        content: message == null || message.trim().isEmpty
            ? null
            : Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(cancelLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: destructive
                  ? colors.danger
                  : colors.primaryButton,
              foregroundColor: destructive
                  ? Colors.white
                  : colors.primaryButtonFg,
              minimumSize: const Size(0, 42),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}
