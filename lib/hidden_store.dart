import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 云端公告的隐藏只记在本机：不上传，换设备不带走。
class HiddenStore extends ChangeNotifier {
  static const _key = 'hidden_cloud_v2';

  final Set<String> _ids = {};
  bool _loaded = false;

  Set<String> get ids => Set.unmodifiable(_ids);
  int get count => _ids.length;
  bool get loaded => _loaded;

  bool contains(String id) => _ids.contains(id);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _ids.addAll(prefs.getStringList(_key) ?? const []);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> hide(String id) async {
    if (!_ids.add(id)) return;
    notifyListeners();
    await _save();
  }

  Future<void> unhide(String id) async {
    if (!_ids.remove(id)) return;
    notifyListeners();
    await _save();
  }

  Future<void> clear() async {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, _ids.toList());
    } catch (_) {}
  }
}

final hiddenStore = HiddenStore();
