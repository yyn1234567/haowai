import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'reminder.dart';
import 'theme.dart';

String reminderPresetLabel(int seconds, {required bool isRange}) {
  if (seconds == 0) return isRange ? '开始时' : '截止时';
  return leadBeforeLabel(seconds);
}

// 一个时间的提醒选择：可以同时选多个提前量，也可以清除。
Future<List<int>?> showReminderTimesDialog(
  BuildContext context, {
  required bool isRange,
  required List<int> current,
}) {
  final selected = current.where((e) => e >= 0).toSet();
  final customs = current
      .where((e) => e > 0 && !reminderPresets.contains(e))
      .toSet();

  return showDialog<List<int>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final colors = AppColors.of(ctx);
        final custom = customs.toList()..sort((a, b) => b.compareTo(a));

        return AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
          contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          title: const Text('提醒时间'),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.58,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final seconds in reminderPresets) ...[
                    _ReminderTile(
                      label: reminderPresetLabel(seconds, isRange: isRange),
                      icon: seconds == 0
                          ? Icons.notifications_active_outlined
                          : Icons.schedule_rounded,
                      selected: selected.contains(seconds),
                      onTap: () {
                        setLocal(() {
                          if (!selected.add(seconds)) selected.remove(seconds);
                        });
                      },
                    ),
                    const SizedBox(height: 6),
                  ],
                  for (final seconds in custom) ...[
                    _ReminderTile(
                      label: leadBeforeLabel(seconds),
                      icon: Icons.history_rounded,
                      selected: selected.contains(seconds),
                      onTap: () {
                        setLocal(() {
                          if (!selected.add(seconds)) selected.remove(seconds);
                        });
                      },
                    ),
                    const SizedBox(height: 6),
                  ],
                  _ReminderTile(
                    label: '自定义…',
                    icon: Icons.tune_rounded,
                    selected: false,
                    showCheck: false,
                    onTap: () async {
                      final seconds = await showCustomLeadDialog(
                        ctx,
                        initialSeconds: reminderStore.customLead,
                      );
                      if (seconds == null || !ctx.mounted) return;
                      await reminderStore.setCustomLead(seconds);
                      if (!ctx.mounted) return;
                      setLocal(() {
                        selected.add(seconds);
                        if (!reminderPresets.contains(seconds)) {
                          customs.add(seconds);
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (selected.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.pop(ctx, const <int>[]),
                style: TextButton.styleFrom(foregroundColor: colors.danger),
                child: const Text('清除'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final out = selected.toList()..sort((a, b) => b.compareTo(a));
                Navigator.pop(ctx, out);
              },
              style: FilledButton.styleFrom(
                backgroundColor: colors.primaryButton,
                foregroundColor: colors.primaryButtonFg,
              ),
              child: Text(
                '确定',
                style: TextStyle(color: colors.primaryButtonFg),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ReminderTile extends StatelessWidget {
  const _ReminderTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.showCheck = true,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool showCheck;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected
          ? primary.withValues(alpha: 0.10)
          : colors.imagePlaceholder.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
              Icon(icon, size: 19, color: selected ? primary : colors.body),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: colors.title,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (!showCheck)
                Icon(Icons.add_rounded, size: 20, color: colors.meta)
              else
                Icon(
                  selected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 21,
                  color: selected
                      ? primary
                      : colors.meta.withValues(alpha: 0.45),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// 自定义提前量：天 + 小时 + 分钟，最少 1 分钟，最多 30 天。
Future<int?> showCustomLeadDialog(
  BuildContext context, {
  required int initialSeconds,
}) {
  final safe = initialSeconds.clamp(60, 30 * 86400);
  final day = TextEditingController(text: '${safe ~/ 86400}');
  final hour = TextEditingController(text: '${(safe % 86400) ~/ 3600}');
  final minute = TextEditingController(text: '${(safe % 3600) ~/ 60}');
  var error = '';
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final colors = AppColors.of(ctx);
        Widget field(TextEditingController controller, String label) {
          return Expanded(
            child: TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(2),
              ],
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: colors.title,
              ),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: TextStyle(fontSize: 12, color: colors.meta),
                filled: true,
                fillColor: colors.imagePlaceholder.withValues(alpha: 0.7),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 13,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide(
                    color: Theme.of(ctx).colorScheme.primary
                        .withValues(alpha: 0.55),
                  ),
                ),
              ),
            ),
          );
        }

        return AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 4),
          contentPadding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          title: const Text('提前多久提醒'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  field(day, '天'),
                  const SizedBox(width: 8),
                  field(hour, '小时'),
                  const SizedBox(width: 8),
                  field(minute, '分钟'),
                ],
              ),
              if (error.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(fontSize: 12, color: colors.danger),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final d = int.tryParse(day.text.trim()) ?? 0;
                final h = int.tryParse(hour.text.trim()) ?? 0;
                final m = int.tryParse(minute.text.trim()) ?? 0;
                if (d < 0 || d > 30 || h < 0 || h > 23 || m < 0 || m > 59) {
                  setLocal(() => error = '天 0~30，小时 0~23，分钟 0~59');
                  return;
                }
                final total = d * 86400 + h * 3600 + m * 60;
                if (total < 60) {
                  setLocal(() => error = '至少提前 1 分钟');
                  return;
                }
                if (total > 30 * 86400) {
                  setLocal(() => error = '最多提前 30 天');
                  return;
                }
                Navigator.pop(ctx, total);
              },
              style: FilledButton.styleFrom(
                backgroundColor: colors.primaryButton,
                foregroundColor: colors.primaryButtonFg,
                minimumSize: const Size(0, 42),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('确定'),
            ),
          ],
        );
      },
    ),
  ).whenComplete(() {
    day.dispose();
    hour.dispose();
    minute.dispose();
  });
}
