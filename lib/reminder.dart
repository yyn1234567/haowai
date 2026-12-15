import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model.dart';
import 'native.dart';

// 提醒提前量的固定档位（秒）。0 表示在开始/截止时刻提醒
const reminderPresets = <int>[0, 1800, 3600, 7200, 86400, 604800];

// 自定义提醒的默认起点（上次用过的值不存在时）
const reminderPreviewDefault = 3600;

String leadBeforeLabel(int seconds) {
  if (seconds == 0) return '开始时';
  if (seconds < 0) return '不提醒';
  if (seconds % 86400 == 0) return '${seconds ~/ 86400} 天前';
  if (seconds % 3600 == 0) return '${seconds ~/ 3600} 小时前';
  if (seconds % 60 == 0) return '${seconds ~/ 60} 分钟前';
  return '$seconds 秒前';
}

// 一个时间上的提醒说明
String reminderNoticeText(BlockTime time, List<int> leads) {
  if (leads.isEmpty) return '';
  final verb = time.isRange ? '开始' : '截止';
  final hasZero = leads.contains(0);
  final before = leads.where((e) => e > 0).toSet().toList()
    ..sort((a, b) => b.compareTo(a));

  String amount(int seconds) {
    final raw = leadBeforeLabel(seconds);
    return raw.endsWith('前') ? raw.substring(0, raw.length - 1) : raw;
  }

  if (before.isEmpty) return '将在$verb时提醒你';
  final list = before.map(amount).join('、');
  if (hasZero) return '将在$verb时和$verb前 $list提醒你';
  return '将在$verb前 $list提醒你';
}

// 日历同步结果：code 为负数表示原生侧失败
class CalendarSyncResult {
  const CalendarSyncResult(this.code);

  final int code;

  bool get ok => code >= 0;

  String get message => switch (code) {
    -1 => '日历权限未开启',
    -2 => '无法创建日历',
    -3 => '日历同步失败',
    _ => '',
  };
}

// 置顶状态 + 每个时间的提醒，全部只存本机
class ReminderStore extends ChangeNotifier {
  static const _pinnedKey = 'pinned_blocks_v1';
  static const _remindersKey = 'reminders_v2';
  static const _legacyTrackedKey = 'tracked_blocks_v1';
  static const _legacyDefaultKey = 'reminder_default_v1';
  static const _customKey = 'reminder_custom_v1';
  static const _calendarAskedKey = 'reminder_calendar_asked_v1';
  static const _calendarGrantedKey = 'calendar_granted_v1';
  static const _calendarSigKey = 'calendar_sig_v1';
  static const _calendarCountKey = 'calendar_count_v1';

  final Set<String> _pinned = {};

  // 公告 id -> 时间开始秒 -> 提前量（秒，降序，至少一个）
  final Map<String, Map<int, List<int>>> _reminders = {};

  // 1.6.0 的“追踪”在拿到公告列表后一次性迁移成置顶 + 每个时间的提醒
  final Map<String, int> _legacy = {};

  int _customLead = reminderPreviewDefault;
  bool _calendarAsked = false;
  bool _calendarGranted = false;
  bool _loaded = false;
  int _calendarRev = 0;

  // 上一次成功同步的日程签名；内容没变时不重复操作 ContentResolver
  // 签名跨重启保留：每次打开 App 不整体重写一次日程
  String? _lastCalendarSignature;
  int _lastCalendarCount = 0;

  bool get loaded => _loaded;
  Set<String> get pinned => Set.unmodifiable(_pinned);
  int get customLead => _customLead;
  bool get calendarAsked => _calendarAsked;

  // 日历权限是否成功开启过：用来区分“从没开过”和“开过又被关掉”
  bool get calendarEverGranted => _calendarGranted;

  int get calendarRevision => _calendarRev;

  bool isPinned(String id) => _pinned.contains(id);

  bool hasReminder(String id) {
    final byStart = _reminders[id];
    return byStart != null && byStart.isNotEmpty;
  }

  bool get hasReminders => _reminders.isNotEmpty;

  List<int> leadsOf(String id, int start) =>
      _reminders[id]?[start] ?? const <int>[];

  Map<int, List<int>> remindersOf(String id) =>
      Map.unmodifiable(_reminders[id] ?? const <int, List<int>>{});

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pinned = prefs.getStringList(_pinnedKey);
      if (pinned != null) _pinned.addAll(pinned);

      final raw = prefs.getString(_remindersKey);
      if (raw != null && raw.isNotEmpty) {
        final obj = jsonDecode(raw);
        if (obj is Map) {
          obj.forEach((key, value) {
            if (key is! String || value is! List) return;
            final byStart = <int, List<int>>{};
            for (final item in value) {
              if (item is! Map) continue;
              final start = (item['start'] as num?)?.toInt() ?? 0;
              final rawLeads = item['leads'];
              if (start <= 0 || rawLeads is! List) continue;
              final leads =
                  rawLeads
                      .whereType<num>()
                      .map((n) => n.toInt())
                      .where((n) => n >= 0)
                      .toSet()
                      .toList()
                    ..sort((a, b) => b.compareTo(a));
              if (leads.isNotEmpty) byStart[start] = List.unmodifiable(leads);
            }
            if (byStart.isNotEmpty) _reminders[key] = byStart;
          });
        }
      }

      final legacy = prefs.getString(_legacyTrackedKey);
      if (legacy != null && legacy.isNotEmpty) {
        final obj = jsonDecode(legacy);
        if (obj is Map) {
          obj.forEach((key, value) {
            if (key is String && value is num) _legacy[key] = value.toInt();
          });
        }
      }

      _customLead = prefs.getInt(_customKey) ?? reminderPreviewDefault;
      if (_customLead < 60) _customLead = reminderPreviewDefault;
      _calendarAsked = prefs.getBool(_calendarAskedKey) ?? false;
      _calendarGranted = prefs.getBool(_calendarGrantedKey) ?? false;
      final sig = prefs.getString(_calendarSigKey);
      if (sig != null && sig.isNotEmpty) {
        _lastCalendarSignature = sig;
        _lastCalendarCount = prefs.getInt(_calendarCountKey) ?? 0;
      }

      // 1.6.1 起不再有“提醒默认值”，清理旧键
      await prefs.remove(_legacyDefaultKey);
    } catch (_) {
      // 读不出来就当没有置顶/提醒
    }
    _loaded = true;
    notifyListeners();
  }

  // 旧版“追踪”迁移：保留置顶和高亮，并把提醒落到每个时间上
  Future<void> attachBlocks(List<Block> blocks) async {
    if (_legacy.isEmpty) return;
    final byId = {for (final b in blocks) b.id: b};
    var changed = false;
    _legacy.forEach((id, lead) {
      final block = byId[id];
      if (block == null) return;
      _pinned.add(id);
      if (lead >= 0) {
        final byStart = _reminders.putIfAbsent(id, () => {});
        for (final t in block.times) {
          byStart[t.start] ??= List.unmodifiable([lead]);
        }
      }
      changed = true;
    });
    _legacy.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_legacyTrackedKey);
    } catch (_) {}

    _calendarRev++;
    notifyListeners();
    if (changed) {
      await Future.wait([_savePinned(), _saveReminders()]);
    }
  }

  Future<void> _savePinned() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pinnedKey, _pinned.toList());
    } catch (_) {}
  }

  Future<void> _saveReminders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_remindersKey, _encodeReminders());
    } catch (_) {}
  }

  Future<void> _saveCalendarSignature() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sig = _lastCalendarSignature;
      if (sig == null) {
        await prefs.remove(_calendarSigKey);
      } else {
        await prefs.setString(_calendarSigKey, sig);
      }
      await prefs.setInt(_calendarCountKey, _lastCalendarCount);
    } catch (_) {}
  }

  String _encodeReminders() {
    final out = <String, List<Map<String, dynamic>>>{};
    _reminders.forEach((id, byStart) {
      if (byStart.isEmpty) return;
      out[id] = [
        for (final e in byStart.entries) {'start': e.key, 'leads': e.value},
      ];
    });
    return jsonEncode(out);
  }

  Future<void> setPinned(String id, bool value) async {
    final changed = value ? _pinned.add(id) : _pinned.remove(id);
    if (!changed) return;
    notifyListeners();
    await _savePinned();
  }

  Future<void> setLeads(String id, int start, List<int> leads) async {
    if (start <= 0) return;
    final clean = leads.where((e) => e >= 0).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final byStart = _reminders[id];
    if (clean.isEmpty) {
      if (byStart == null || !byStart.containsKey(start)) return;
      byStart.remove(start);
      if (byStart.isEmpty) _reminders.remove(id);
    } else {
      (_reminders[id] ??= {})[start] = List.unmodifiable(clean);
    }
    _calendarRev++;
    notifyListeners();
    await _saveReminders();
  }

  Future<void> setCustomLead(int seconds) async {
    _customLead = seconds;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_customKey, seconds);
    } catch (_) {}
  }

  Future<void> markCalendarAsked() async {
    _calendarAsked = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_calendarAskedKey, true);
    } catch (_) {}
  }

  Future<void> markCalendarGranted() async {
    if (_calendarGranted) return;
    _calendarGranted = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_calendarGrantedKey, true);
    } catch (_) {}
  }

  // 去掉服务器上已经不存在的置顶/提醒，避免本地一直留着
  Future<void> prune(Set<String> ids) async {
    final beforePinned = _pinned.length;
    final beforeReminders = _reminders.length;
    final beforeLegacy = _legacy.length;
    _pinned.removeWhere((id) => !ids.contains(id));
    _reminders.removeWhere((id, _) => !ids.contains(id));
    _legacy.removeWhere((id, _) => !ids.contains(id));
    final changed =
        beforePinned != _pinned.length ||
        beforeReminders != _reminders.length ||
        beforeLegacy != _legacy.length;
    if (!changed) return;
    if (beforeReminders != _reminders.length ||
        beforeLegacy != _legacy.length) {
      _calendarRev++;
    }
    notifyListeners();
    await Future.wait([_savePinned(), _saveReminders()]);
  }

  // 权限刚授予时让首页立刻重新同步一次日历
  void refresh() {
    _lastCalendarSignature = null;
    _calendarRev++;
    notifyListeners();
  }

  // 测试用：清空本机的置顶和提醒
  @visibleForTesting
  Future<void> clearAll() async {
    _pinned.clear();
    _reminders.clear();
    _legacy.clear();
    _lastCalendarSignature = null;
    _lastCalendarCount = 0;
    _calendarRev++;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pinnedKey);
      await prefs.remove(_remindersKey);
      await prefs.remove(_legacyTrackedKey);
    } catch (_) {}
  }

  // 把每个时间的提醒算成系统日历日程。一个时间建一条日程
  List<Map<String, dynamic>> buildSchedule(List<Block> blocks, int nowSec) {
    final out = <Map<String, dynamic>>[];
    for (final b in blocks) {
      final byStart = _reminders[b.id];
      if (byStart == null || byStart.isEmpty) continue;
      for (final t in b.times) {
        final leads = byStart[t.start];
        if (leads == null || leads.isEmpty) continue;
        // 只处理还没开始的时间；已经开始的时间段不补提醒
        if (t.start <= nowSec) continue;

        // 提前量按分钟向上取整后再判断是否已经过去，和 Kotlin 侧完全一致
        final minutesSet = <int>{};
        for (final lead in leads) {
          final minutes = lead <= 0 ? 0 : (lead + 59) ~/ 60;
          if (t.start - minutes * 60 > nowSec) minutesSet.add(minutes);
        }
        // 全部都过去时退回开始时提醒
        final valid = minutesSet.isEmpty ? <int>{0} : minutesSet;
        final minutes = valid.toList()..sort();
        final maxMinutes = minutes.last;

        out.add({
          'key': '${b.id}#${t.start}',
          'blockId': b.id,
          'title': b.title,
          'text': t.label,
          'start': t.start,
          'end': t.isRange ? t.end : t.start,
          'leads': minutes,
          'triggerAt': t.start - maxMinutes * 60,
        });
      }
    }
    out.sort(
      (a, b) => (a['triggerAt'] as int).compareTo(b['triggerAt'] as int),
    );
    // 日历里同一个公告最多也就几个时间点，留个上限防止异常数据
    if (out.length > 480) return out.sublist(0, 480);
    return out;
  }

  Future<CalendarSyncResult> syncNative(List<Block> blocks, int nowSec) async {
    try {
      final items = buildSchedule(blocks, nowSec);
      final json = jsonEncode({'complete': true, 'items': items});
      if (json == _lastCalendarSignature) {
        return CalendarSyncResult(_lastCalendarCount);
      }
      final count = await Native.syncCalendarReminders(json);
      final result = CalendarSyncResult(count);
      // 失败不缓存，下次重试；成功才记下签名
      if (result.ok) {
        _lastCalendarSignature = json;
        _lastCalendarCount = count;
        await _saveCalendarSignature();
      }
      return result;
    } catch (_) {
      return const CalendarSyncResult(-3);
    }
  }
}

final reminderStore = ReminderStore();
