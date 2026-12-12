import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 普通弹窗可以在设置里关掉；重要弹窗始终显示。
class PopupSettings extends ChangeNotifier {
  static const _normalKey = 'popup_normal_v2';

  bool _showNormal = true;
  bool _loaded = false;

  bool get showNormal => _showNormal;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _showNormal = prefs.getBool(_normalKey) ?? true;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setShowNormal(bool value) async {
    if (_showNormal == value) return;
    _showNormal = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_normalKey, value);
    } catch (_) {}
  }
}

final popupSettings = PopupSettings();
