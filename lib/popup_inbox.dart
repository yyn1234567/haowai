import 'package:flutter/foundation.dart';

import 'account.dart';
import 'api.dart';
import 'board_store.dart';
import 'popup_flow.dart';

// 当前设备可见的弹窗：重要弹窗进消息中心，普通弹窗只在启动时弹出
class PopupInbox extends ChangeNotifier {
  PopupInbox([this._api, this._deviceId]);

  final Api? _api;
  final String Function()? _deviceId;

  List<PopupItem> _items = const [];
  bool _loaded = false;
  Future<void>? _loading;

  List<PopupItem> get items =>
      _items.where((e) => e.important).toList(growable: false);
  List<PopupItem> get allItems => _items;
  bool get loaded => _loaded;
  int get unreadCount => _items.where((e) => e.important && !e.read).length;

  String get _device => _deviceId?.call() ?? boardStore.deviceId;

  Future<void> load({bool force = false}) {
    if (!accountStore.online) {
      if (_items.isNotEmpty || _loaded) {
        _items = const [];
        _loaded = false;
        notifyListeners();
      }
      return Future<void>.value();
    }
    final running = _loading;
    if (running != null) return running;
    if (_loaded && !force) return Future<void>.value();
    final future = _load();
    _loading = future;
    return future.whenComplete(() {
      if (identical(_loading, future)) _loading = null;
    });
  }

  Future<void> _load() async {
    try {
      await popupReads.load();
      final raw = await (_api ?? appApi).popups(device: _device, inbox: true);
      final items =
          raw
              .map(
                (e) => e.read || popupReads.isRead(e.id) ? e.markedRead() : e,
              )
              .toList()
            ..sort((a, b) {
              final c = b.createdAt.compareTo(a.createdAt);
              return c != 0 ? c : b.id.compareTo(a.id);
            });
      if (_loaded && listEquals(_items, items)) return;
      _items = List.unmodifiable(items);
      _loaded = true;
      notifyListeners();
    } catch (_) {}
  }

  void applyRead(String id) {
    final i = _items.indexWhere((e) => e.id == id);
    if (i < 0 || _items[i].read) return;
    final next = List<PopupItem>.of(_items);
    next[i] = next[i].markedRead();
    _items = List.unmodifiable(next);
    notifyListeners();
  }

  @visibleForTesting
  void setForTest(List<PopupItem> items, {bool loaded = true}) {
    _items = List.unmodifiable(items);
    _loaded = loaded;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _items = const [];
    _loaded = false;
    _loading = null;
    notifyListeners();
  }
}

final popupInbox = PopupInbox();
