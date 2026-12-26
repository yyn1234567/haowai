import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'board_store.dart';
import 'popup_inbox.dart';
import 'popup_settings.dart';
import 'theme.dart';

// 弹窗已读状态
class PopupReads {
  static const _readKey = 'popup_read_v1';
  static const _ackedKey = 'popup_acked_v1';

  final Set<String> _read = {};
  final Set<String> _acked = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _read.addAll(prefs.getStringList(_readKey) ?? const []);
      _acked.addAll(prefs.getStringList(_ackedKey) ?? const []);
    } catch (_) {}
  }

  bool isRead(String id) => _read.contains(id);
  bool isAcked(String id) => _acked.contains(id);

  @visibleForTesting
  void resetForTest() {
    _read.clear();
    _acked.clear();
    _loaded = false;
  }

  Future<void> markRead(String id) async {
    if (!_read.add(id)) return;
    await _saveRead();
  }

  Future<void> _saveRead() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_readKey, _read.toList());
    } catch (_) {}
  }

  Future<void> ack(String id) async {
    if (!_acked.add(id)) return;
    await _saveAcked();
  }

  Future<void> _saveAcked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_ackedKey, _acked.toList());
    } catch (_) {}
  }

  // 状态补发
  Future<void> flush(Api api, String device) async {
    await load();
    final pending = _read.difference(_acked).toList();
    for (final id in pending) {
      try {
        await api.markPopupRead(id, device: device);
        _acked.add(id);
      } catch (_) {
        return;
      }
    }
    if (pending.isNotEmpty) await _saveAcked();
  }
}

final popupReads = PopupReads();

// 重要弹窗左上角的紧凑徽标
class ImportantBadge extends StatelessWidget {
  const ImportantBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: colors.soonBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '重要',
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: colors.soonFg,
        ),
      ),
    );
  }
}

// 启动弹窗和消息中心共用同一个弹窗
Future<void> showPopupDialog(
  BuildContext context,
  PopupItem item, {
  Future<void> Function()? onFavorite,
}) {
  bool saving = false;
  bool saved = false;
  String? error;
  return showDialog<void>(
    context: context,
    barrierDismissible: !item.important,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final colors = AppColors.of(ctx);
        return PopScope(
          canPop: !item.important && !saving,
          child: AlertDialog(
            titlePadding: EdgeInsets.zero,
            contentPadding: EdgeInsets.fromLTRB(
              24,
              item.important ? 18 : 26,
              24,
              6,
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.important) ...[
                      const ImportantBadge(),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      item.body,
                      style: const TextStyle(fontSize: 15, height: 1.65),
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              if (onFavorite != null)
                TextButton.icon(
                  onPressed: saving || saved
                      ? null
                      : () async {
                          setState(() {
                            saving = true;
                            error = null;
                          });
                          try {
                            await onFavorite();
                            if (ctx.mounted) setState(() => saved = true);
                          } catch (e) {
                            if (ctx.mounted) setState(() => error = '$e');
                          } finally {
                            if (ctx.mounted) setState(() => saving = false);
                          }
                        },
                  icon: Icon(
                    saved ? Icons.star_rounded : Icons.star_border_rounded,
                  ),
                  label: Text(saved ? '已收藏' : '收藏'),
                ),
              FilledButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.primaryButton,
                  foregroundColor: colors.primaryButtonFg,
                ),
                child: const Text('确定'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> recordPopupRead(PopupItem item, {Api? api, String? device}) async {
  await popupReads.load();
  await popupReads.markRead(item.id);
  popupInbox.applyRead(item.id);
  if (item.saved) {
    await popupReads.ack(item.id);
    return;
  }
  if (popupReads.isAcked(item.id)) return;
  try {
    await (api ?? appApi).markPopupRead(
      item.id,
      device: device ?? boardStore.deviceId,
    );
    await popupReads.ack(item.id);
  } catch (_) {}
}

// 启动时依次弹出服务器上还没确认的弹窗
class PopupFlow {
  const PopupFlow({required this.api, required this.device});

  final Api api;
  final String device;

  Future<void> showPending(
    BuildContext context, {
    List<PopupItem>? items,
  }) async {
    await popupReads.load();
    var pending = items;
    if (pending == null) {
      try {
        pending = await api.popups(device: device);
      } catch (_) {
        return;
      }
    }
    final important =
        pending.where((e) => e.important && !e.read).toList(growable: false)
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final normal =
        pending
            .where((e) => !e.important && !e.read && !e.saved)
            .toList(growable: false)
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final ordered = [...important, ...normal];
    for (final item in ordered) {
      if (!item.important && !popupSettings.showNormal) continue;
      if (!context.mounted) return;
      if (popupReads.isRead(item.id)) continue;
      await showPopupDialog(
        context,
        item,
        onFavorite: item.important
            ? null
            : () => popupInbox.favorite(item, api, device),
      );
      await recordPopupRead(item, api: api, device: device);
    }
  }
}
