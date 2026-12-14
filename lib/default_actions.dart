import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 覆盖（修改）落到哪边；ask = 每次都问
enum EditTarget { ask, both, cloud, local }

String overwriteTargetLabel(EditTarget target) => switch (target) {
  EditTarget.ask => '每次询问',
  EditTarget.both => '同步修改',
  EditTarget.cloud => '仅修改云端',
  EditTarget.local => '仅修改本地',
};

class DefaultActionController extends ChangeNotifier {
  static const _overwriteKey = 'default_overwrite_action_v1';

  EditTarget _overwrite = EditTarget.ask;

  EditTarget get overwriteAction => _overwrite;

  String get overwriteLabel => overwriteTargetLabel(_overwrite);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _overwrite = _parse(prefs.getString(_overwriteKey));
    } catch (_) {
      _overwrite = EditTarget.ask;
    }
    notifyListeners();
  }

  Future<void> setOverwrite(EditTarget target) async {
    _overwrite = target;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_overwriteKey, target.name);
    } catch (_) {}
  }

  static EditTarget _parse(String? raw) => switch (raw) {
    'both' => EditTarget.both,
    'cloud' => EditTarget.cloud,
    'local' => EditTarget.local,
    _ => EditTarget.ask,
  };
}

final defaultActions = DefaultActionController();
