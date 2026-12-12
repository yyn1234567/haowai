import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/model.dart';
import 'package:haowai/time_display.dart';

DateTime _at(int y, int m, int d, [int h = 9, int min = 0]) =>
    DateTime(y, m, d, h, min);

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

Block _block({int start = 0, int end = 0, String note = ''}) => Block(
  id: 'x',
  title: 't',
  body: '',
  times: [BlockTime(start: start, end: end, note: note)],
);

void main() {
  final today = _at(2026, 12, 2, 15);
  final now = _sec(today);

  test('前天到后天用中文相对日期', () {
    expect(relativeDayLabel(_at(2026, 11, 30), today), '前天');
    expect(relativeDayLabel(_at(2026, 12, 1), today), '昨天');
    expect(relativeDayLabel(_at(2026, 12, 2), today), '今天');
    expect(relativeDayLabel(_at(2026, 12, 3), today), '明天');
    expect(relativeDayLabel(_at(2026, 12, 4), today), '后天');
  });

  test('上周/下周的日期带前缀，不再只写周几', () {
    expect(relativeDayLabel(_at(2026, 11, 29), today), '上周日');
    expect(relativeDayLabel(_at(2026, 11, 23), today), '上周一');
    expect(relativeDayLabel(_at(2026, 12, 5), today), '周六');
    expect(relativeDayLabel(_at(2026, 12, 7), today), '下周一');
    expect(relativeDayLabel(_at(2026, 12, 13), today), '下周日');
  });

  test('超出上周一到下周日不显示相对日期', () {
    expect(relativeDayLabel(_at(2026, 11, 22), today), isNull);
    expect(relativeDayLabel(_at(2026, 12, 14), today), isNull);
  });

  test('预览：时间点、同天时间段', () {
    final point = _block(start: _sec(_at(2026, 12, 3, 9)));
    expect(formatPreviewTime(point, now), '12-03（明天） 09:00');

    final range = _block(
      start: _sec(_at(2026, 12, 4, 7, 30)),
      end: _sec(_at(2026, 12, 4, 9)),
    );
    expect(formatPreviewTime(range, now), '12-04（后天） 07:30 ~ 09:00');
  });

  test('预览：跨天时间段两端都带日期', () {
    final range = _block(
      start: _sec(_at(2026, 12, 4, 23)),
      end: _sec(_at(2026, 12, 5, 1)),
    );
    expect(formatPreviewTime(range, now), '12-04（后天） 23:00 ~ 12-05（周六） 01:00');
  });

  test('预览：年份只在非当前年/跨年时出现，同年只写一次', () {
    final sameYear = _block(
      start: _sec(_at(2027, 1, 1, 1)),
      end: _sec(_at(2027, 1, 2, 2)),
    );
    expect(formatPreviewTime(sameYear, now), '2027-01-01 01:00 ~ 01-02 02:00');

    final crossYear = _block(
      start: _sec(_at(2026, 12, 31, 23)),
      end: _sec(_at(2027, 1, 1, 1)),
    );
    expect(formatPreviewTime(crossYear, now), '12-31 23:00 ~ 2027-01-01 01:00');
  });

  test('首页：能相对显示时不再写日期', () {
    final point = _block(start: _sec(_at(2026, 12, 3, 9)));
    expect(formatListTime(point, now), '明天 09:00');

    final far = _block(start: _sec(_at(2026, 12, 20, 9)));
    expect(formatListTime(far, now), '12-20 09:00');

    final range = _block(
      start: _sec(_at(2026, 12, 4, 23)),
      end: _sec(_at(2026, 12, 5, 1)),
    );
    expect(formatListTime(range, now), '后天 23:00 ~ 周六 01:00');

    final crossYear = _block(
      start: _sec(_at(2026, 12, 31, 23)),
      end: _sec(_at(2027, 1, 1, 1)),
    );
    expect(formatListTime(crossYear, now), '12-31 23:00 ~ 2027-01-01 01:00');
  });

  test('导出：始终带年份，单时间点没有波浪线', () {
    final point = _block(start: _sec(_at(2026, 12, 3, 9)));
    expect(formatExportTime(point), '2026-12-03 09:00');

    final range = _block(
      start: _sec(_at(2026, 12, 31, 23)),
      end: _sec(_at(2027, 1, 1, 1)),
    );
    expect(formatExportTime(range), '2026-12-31 23:00 - 2027-01-01 01:00');
  });

  test('时间说明为空时按时间段/时间点给默认文案', () {
    final point = _block(start: _sec(_at(2026, 12, 3, 9)));
    expect(point.times.first.label, '截止时间');
    final range = _block(
      start: _sec(_at(2026, 12, 3, 9)),
      end: _sec(_at(2026, 12, 3, 10)),
    );
    expect(range.times.first.label, '时间');
    expect(range.copyWithNote('报名时间').times.first.label, '报名时间');
  });
}

extension on Block {
  Block copyWithNote(String note) => Block(
    id: id,
    title: title,
    body: body,
    times: [
      BlockTime(start: times.first.start, end: times.first.end, note: note),
    ],
    images: images,
    source: source,
    links: links,
  );
}
