import 'package:intl/intl.dart';

import 'model.dart';

// 公告时间在三个地方的显示规则：

const _weekdayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const _weekdayShort = ['一', '二', '三', '四', '五', '六', '日'];

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

DateTime _at(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000);

String _two(int n) => n.toString().padLeft(2, '0');

String _hm(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

// 返回“今天/明天/上周日/下周一”等相对日期；超出上周一~下周日返回 null
String? relativeDayLabel(DateTime date, DateTime today) {
  final d = _day(date);
  final t = _day(today);
  final diff = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(t.year, t.month, t.day)).inDays;

  switch (diff) {
    case -2:
      return '前天';
    case -1:
      return '昨天';
    case 0:
      return '今天';
    case 1:
      return '明天';
    case 2:
      return '后天';
  }

  // 本周周一；范围取上周一（delta=-7）到下周日（delta=13）
  final monday = DateTime(t.year, t.month, t.day - (t.weekday - 1));
  final delta = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(monday.year, monday.month, monday.day)).inDays;
  if (delta < -7 || delta > 13) return null;
  if (delta < 0) return '上周${_weekdayShort[d.weekday - 1]}';
  if (delta >= 7) return '下周${_weekdayShort[d.weekday - 1]}';
  return _weekdayNames[d.weekday - 1];
}

// 预览用日期：12-04（明天）；年份与当前不同时才带年
String _previewDate(DateTime t, DateTime now, {required bool showYear}) {
  final date = showYear
      ? '${t.year}-${_two(t.month)}-${_two(t.day)}'
      : '${_two(t.month)}-${_two(t.day)}';
  final rel = relativeDayLabel(t, now);
  return rel == null ? date : '$date（$rel）';
}

// 首页用日期：有相对日期就只写“明天”，否则 12-04 / 2027-01-01
String _listDate(DateTime t, DateTime now, {required bool showYear}) {
  final rel = relativeDayLabel(t, now);
  if (rel != null) return rel;
  return showYear
      ? '${t.year}-${_two(t.month)}-${_two(t.day)}'
      : '${_two(t.month)}-${_two(t.day)}';
}

// 预览页时间：时间点、时间段都压成一行，跨天/跨年时带上另一端日期
String formatPreviewTime(Block b, int nowSec) =>
    formatPreviewTimeOf(b.activeTimeAt(nowSec), nowSec);

String formatPreviewTimeOf(BlockTime t, int nowSec) {
  final now = _at(nowSec);
  final start = _at(t.start);
  final startPart =
      '${_previewDate(start, now, showYear: start.year != now.year)} ${_hm(start)}';
  if (!t.isRange) return startPart;

  final end = _at(t.end);
  if (_sameDay(start, end)) return '$startPart ~ ${_hm(end)}';
  // 同一年的起止年份只写一次，跨年才在结束端再写
  final endPart =
      '${_previewDate(end, now, showYear: end.year != now.year && end.year != start.year)} '
      '${_hm(end)}';
  return '$startPart ~ $endPart';
}

// 首页时间：能相对显示时不再显示原日期（明天 07:30），否则 12-04 07:30
String formatListTime(Block b, int nowSec) =>
    formatListTimeOf(b.activeTimeAt(nowSec), nowSec);

String formatListTimeOf(BlockTime t, int nowSec) {
  final now = _at(nowSec);
  final start = _at(t.start);
  final startPart =
      '${_listDate(start, now, showYear: start.year != now.year)} ${_hm(start)}';
  if (!t.isRange) return startPart;

  final end = _at(t.end);
  if (_sameDay(start, end)) return '$startPart ~ ${_hm(end)}';
  final endPart =
      '${_listDate(end, now, showYear: end.year != now.year && end.year != start.year)} '
      '${_hm(end)}';
  return '$startPart ~ $endPart';
}

// 导出时间：永远带年份，范围用 “ - ”
String formatExportTime(Block b) => formatExportTimeOf(b.times.first);

String formatExportTimeOf(BlockTime t) {
  final start = _exportPoint(t.start);
  if (!t.isRange) return start;
  return '$start - ${_exportPoint(t.end)}';
}

// 编辑页时间框：能相对显示就写「明天 09:00」，否则 12月8日 / 2027年1月1日，
String formatEditorTime(DateTime t) {
  final now = DateTime.now();
  final rel = relativeDayLabel(t, now);
  final time = _hm(t);
  if (rel != null) return '$rel $time';
  if (t.year == now.year) return '${t.month}月${t.day}日 $time';
  return '${t.year}年${t.month}月${t.day}日 $time';
}

String _exportPoint(int seconds) =>
    DateFormat('yyyy-MM-dd HH:mm').format(_at(seconds));
