import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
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

// 启动时依次弹出服务器上还没确认的弹窗
class PopupFlow {
  const PopupFlow({required this.api, required this.device});

  final Api api;
  final String device;

  Future<void> showPending(BuildContext context) async {
    await popupReads.load();
    List<PopupItem> items;
    try {
      items = await api.popups(device: device);
    } catch (_) {
      return;
    }
    for (final item in items) {
      if (!item.important && !popupSettings.showNormal) continue;
      if (!context.mounted) return;
      if (popupReads.isRead(item.id)) continue;
      await showDialog<void>(
        context: context,
        barrierDismissible: !item.important,
        builder: (ctx) {
          final colors = AppColors.of(ctx);
          return PopScope(
            canPop: !item.important,
            child: AlertDialog(
              titlePadding: EdgeInsets.zero,
              contentPadding: const EdgeInsets.fromLTRB(24, 26, 24, 6),
              actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: SingleChildScrollView(
                  child: Text(
                    item.body,
                    style: const TextStyle(fontSize: 15, height: 1.65),
                  ),
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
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
      );
      // 点“确定”就算已读，断网或杀进程后联网补报
      await popupReads.markRead(item.id);
      try {
        await api.markPopupRead(item.id, device: device);
        await popupReads.ack(item.id);
      } catch (_) {}
    }
  }
}
