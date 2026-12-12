import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 删除 / 覆盖（修改）落到哪边；ask = 每次都问
enum EditTarget { ask, both, cloud, local }

String deleteTargetLabel(EditTarget target) => switch (target) {
  EditTarget.ask => '每次询问',
  EditTarget.both => '一起删除',
  EditTarget.cloud => '仅删除云端',
  EditTarget.local => '仅删除本地',
};

String overwriteTargetLabel(EditTarget target) => switch (target) {
  EditTarget.ask => '每次询问',
  EditTarget.both => '一起修改',
  EditTarget.cloud => '仅修改云端',
  EditTarget.local => '仅修改本地',
};

class DefaultActionController extends ChangeNotifier {
  static const _deleteKey = 'default_delete_action_v1';
  static const _overwriteKey = 'default_overwrite_action_v1';

  EditTarget _delete = EditTarget.ask;
  EditTarget _overwrite = EditTarget.ask;

  EditTarget get deleteAction => _delete;
  EditTarget get overwriteAction => _overwrite;

  String get deleteLabel => deleteTargetLabel(_delete);
  String get overwriteLabel => overwriteTargetLabel(_overwrite);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _delete = _parse(prefs.getString(_deleteKey));
      _overwrite = _parse(prefs.getString(_overwriteKey));
    } catch (_) {
      _delete = EditTarget.ask;
      _overwrite = EditTarget.ask;
    }
    notifyListeners();
  }

  Future<void> setDelete(EditTarget target) async {
    _delete = target;
    notifyListeners();
    await _save(_deleteKey, target);
  }

  Future<void> setOverwrite(EditTarget target) async {
    _overwrite = target;
    notifyListeners();
    await _save(_overwriteKey, target);
  }

  static EditTarget _parse(String? raw) => switch (raw) {
    'both' => EditTarget.both,
    'cloud' => EditTarget.cloud,
    'local' => EditTarget.local,
    _ => EditTarget.ask,
  };

  static Future<void> _save(String key, EditTarget target) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, target.name);
    } catch (_) {}
  }
}

final defaultActions = DefaultActionController();
