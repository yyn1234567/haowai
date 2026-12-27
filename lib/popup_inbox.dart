import 'package:flutter/foundation.dart';

import 'account.dart';
import 'api.dart';
import 'board_store.dart';
import 'popup_flow.dart';
import 'sync_revisions.dart';
import 'sync_metrics.dart';

class PopupInbox extends ChangeNotifier {
  PopupInbox([this._api, this._deviceId]);

  Api? _api;
  @visibleForTesting
  set apiForTest(Api? api) => _api = api;

  final String Function()? _deviceId;

  List<PopupItem> _items = const [];
  bool _loaded = false;
  int _revision = 0;
  final _loader = RevisionLoader();

  List<PopupItem> get items =>
      _items.where((e) => e.important || e.saved).toList(growable: false);
  List<PopupItem> get allItems => _items;
  bool get loaded => _loaded;
  int get unreadCount => _items.where((e) => e.important && !e.read).length;

  String get _device => _deviceId?.call() ?? boardStore.deviceId;

  Future<void> load({bool force = false}) {
    if (!accountStore.online) {
      _revision++;
      if (_items.isNotEmpty || _loaded) {
        _items = const [];
        _loaded = false;
        notifyListeners();
      }
      return Future<void>.value();
    }
    final running = _loader.running;
    if (running != null) return running;
    if (_loaded && !force) return Future<void>.value();
    return refresh();
  }

  Future<bool> refresh([Record? target]) {
    if (!accountStore.online) return Future.value(false);
    return _loader.run(_load, target: target);
  }

  Future<bool> _load() async {
    try {
      final revision = _revision;
      final member = accountStore.memberId;
      await popupReads.load();
      final raw = await (_api ?? appApi).popups(device: _device, inbox: true);
      if (revision != _revision || member != accountStore.memberId) {
        return false;
      }
      final items =
          raw
              .map(
                (e) => e.read || popupReads.isRead(e.id) ? e.markedRead() : e,
              )
              .toList()
            ..sort(_byNewest);
      if (_loaded && listEquals(_items, items)) {
        SyncMetrics.current?.unchangedRefreshes++;
        return true;
      }
      _items = List.unmodifiable(items);
      _loaded = true;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> favorite(PopupItem item, Api api, String device) async {
    final member = accountStore.memberId;
    await api.savePopup(item.id, device: device);
    if (member != accountStore.memberId) return;
    _revision++;
    final next = [
      ..._items.where((p) => p.id != item.id),
      item.markedRead(saved: true),
    ]..sort(_byNewest);
    _items = List.unmodifiable(next);
    notifyListeners();
    await popupReads.markRead(item.id);
    await popupReads.ack(item.id);
  }

  Future<void> delete(PopupItem item) async {
    final member = accountStore.memberId;
    await (_api ?? appApi).deleteMessage('popup', item.id);
    if (member != accountStore.memberId) return;
    _revision++;
    _items = List.unmodifiable(_items.where((p) => p.id != item.id));
    notifyListeners();
  }

  static int _byNewest(PopupItem a, PopupItem b) {
    final c = b.createdAt.compareTo(a.createdAt);
    return c != 0 ? c : b.id.compareTo(a.id);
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
    _revision++;
    _items = const [];
    _loaded = false;
    _loader.reset();
    notifyListeners();
  }
}

final popupInbox = PopupInbox();
