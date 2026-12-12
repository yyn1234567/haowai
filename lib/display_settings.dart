import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 首页正文显示方式
enum BodyDisplayMode { auto, hidden, lines, full }

class BodyDisplayController extends ChangeNotifier {
  static const _modeKey = 'body_display_mode_v1';
  static const _linesKey = 'body_display_lines_v1';

  BodyDisplayMode _mode = BodyDisplayMode.auto;
  int _lines = 5;

  BodyDisplayMode get mode => _mode;
  int get lines => _lines;

  String get label => switch (_mode) {
    BodyDisplayMode.auto => '自动折叠',
    BodyDisplayMode.hidden => '不显示',
    BodyDisplayMode.lines => '$_lines 行',
    BodyDisplayMode.full => '全部展开',
  };

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_modeKey);
      _mode = switch (raw) {
        'hidden' => BodyDisplayMode.hidden,
        'lines' => BodyDisplayMode.lines,
        'full' => BodyDisplayMode.full,
        _ => BodyDisplayMode.auto,
      };
      final n = prefs.getInt(_linesKey);
      if (n != null && n >= 1 && n <= 50) _lines = n;
    } catch (_) {
      _mode = BodyDisplayMode.auto;
      _lines = 5;
    }
    notifyListeners();
  }

  Future<void> setMode(BodyDisplayMode mode) async {
    _mode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modeKey, switch (mode) {
        BodyDisplayMode.auto => 'auto',
        BodyDisplayMode.hidden => 'hidden',
        BodyDisplayMode.lines => 'lines',
        BodyDisplayMode.full => 'full',
      });
    } catch (_) {}
  }

  Future<void> setLines(int lines) async {
    _lines = lines.clamp(1, 50);
    _mode = BodyDisplayMode.lines;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_linesKey, _lines);
      await prefs.setString(_modeKey, 'lines');
    } catch (_) {}
  }
}

final bodyDisplayController = BodyDisplayController();
