import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/export_txt.dart';
import 'package:haowai/model.dart';

extension on ImportedBlock {
  String get linkText => links.isEmpty ? '' : links.first.text;
  String get linkUrl => links.isEmpty ? '' : links.first.url;
  int get endTime => times.first.end;
  String get timeNote => times.first.note;
}

Block _block({
  String id = 'abc',
  String title = '标题',
  String body = '正文\n第二行',
  int start = 1000,
  int end = 0,
  List<String> images = const [],
  String timeNote = '',
  String source = '',
  String linkText = '',
  String linkUrl = '',
}) {
  return Block(
    id: id,
    title: title,
    body: body,
    times: [BlockTime(start: start, end: end, note: timeNote)],
    images: images,
    source: source,
    links: linkUrl.isEmpty
        ? const []
        : [BlockLink(text: linkText, url: linkUrl)],
  );
}

void main() {
  test('版本号比较', () {
    expect(compareVersions('1.1.0', '1.0.0'), greaterThan(0));
    expect(compareVersions('1.1', '1.1.0'), 0);
    expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
    expect(compareVersions('1.1.0', '1.1.0+3'), 0);
    expect(compareVersions('1.1.0-beta', '1.1.0'), 0);
    expect(compareVersions('2.0', '1.99.99'), greaterThan(0));
  });

  test('公告 JSON 往返', () {
    final b = _block(
      end: 2000,
      images: ['0123456789.jpg'],
      timeNote: '报名时间',
      source: '609',
      linkText: '通知',
      linkUrl: 'https://a.com/x',
    );
    final back = Block.fromJson(b.toJson());
    expect(back.body, '正文\n第二行');
    expect(back.times.first.end, 2000);
    expect(back.images, ['0123456789.jpg']);
    expect(back.times.first.note, '报名时间');
    expect(back.source, '609');
    expect(back.links.first.text, '通知');
    expect(back.links.first.url, 'https://a.com/x');
    expect(back.times.first.isRange, isTrue);
    expect(back.times.first.label, '报名时间');
    expect(back.hasLink, isTrue);
    expect(back.linkLabel, '通知');

    // 1.5.x 的旧缓存只有 sort_time 时也能读出来
    final old = Block.fromJson({
      'id': 'x',
      'title': 't',
      'body': '',
      'sort_time': 1,
    });
    expect(old.body, '');
    expect(old.times.single.start, 1);
  });

  test('链接说明为空时显示「相关链接」', () {
    final b = _block(linkUrl: 'https://a.com');
    expect(b.hasLink, isTrue);
    expect(b.linkLabel, '相关链接');
    final empty = _block();
    expect(empty.hasLink, isFalse);
  });

  test('时间点状态：24h 内即将截止，到点即过期', () {
    const start = 100000;
    final b = _block(start: start);
    expect(b.phaseAt(start - 90000), BlockPhase.normal);
    expect(b.phaseAt(start - 86400), BlockPhase.soon);
    expect(b.phaseAt(start - 1), BlockPhase.soon);
    expect(b.phaseAt(start), BlockPhase.expired);
    expect(b.phaseAt(start + 1), BlockPhase.expired);
    expect(b.times.first.phaseLabel(BlockPhase.soon), '即将截止');
    expect(b.times.first.phaseLabel(BlockPhase.expired), '已截止');
  });

  test('时间段状态：进行中 / 即将开始 / 已结束', () {
    const start = 100000;
    const end = 200000;
    final b = _block(start: start, end: end);
    expect(b.phaseAt(start - 90000), BlockPhase.normal);
    expect(b.phaseAt(start - 86400), BlockPhase.soon);
    expect(b.phaseAt(start), BlockPhase.ongoing);
    expect(b.phaseAt(end), BlockPhase.ongoing);
    expect(b.phaseAt(end + 1), BlockPhase.expired);
    expect(b.times.first.phaseLabel(BlockPhase.soon), '即将开始');
    expect(b.times.first.phaseLabel(BlockPhase.ongoing), '正在进行');
    expect(b.times.first.phaseLabel(BlockPhase.expired), '已结束');
  });

  test('按当前生效时间的先后排序，过期公告始终排在最末', () {
    final a = _block(id: 'a', title: '未来', start: 3000);
    final b = _block(id: 'b', title: '过期', start: 1000);
    final c = _block(id: 'c', title: '进行中', start: 1500, end: 5000);
    final ordered = orderForDisplay([b, a, c], 2000);
    expect(ordered.map((e) => e.id).toList(), ['c', 'a', 'b']);
  });

  test('第一段时间结束后按下一段时间排到前面', () {
    final multi = Block(
      id: 'm',
      title: '两场',
      body: '',
      times: const [
        BlockTime(start: 1000, end: 2000),
        BlockTime(start: 6000, end: 7000),
      ],
    );
    final other = _block(id: 'o', start: 4000);
    // 10:00 前两场都还没开始：多时间公告排在前
    expect(orderForDisplay([other, multi], 500).map((e) => e.id).toList(), [
      'm',
      'o',
    ]);
    // 第一场结束后按第二场（6000）算，应排在 4000 之后
    expect(orderForDisplay([multi, other], 3000).map((e) => e.id).toList(), [
      'o',
      'm',
    ]);
  });

  test('多个时间：只显示第一个未结束的，全部结束才算过期', () {
    final b = Block(
      id: 'm',
      title: 't',
      body: '',
      times: const [
        BlockTime(start: 1000, note: '第一场'),
        BlockTime(start: 2000, end: 3000, note: '第二场'),
      ],
    );
    expect(b.activeTimeAt(500).start, 1000);
    expect(b.activeTimeAt(1500).start, 2000);
    expect(b.phaseAt(1500), BlockPhase.soon);
    expect(b.phaseAt(2500), BlockPhase.ongoing);
    expect(b.phaseAt(3500), BlockPhase.expired);
    expect(b.activeTimeAt(3500).start, 2000);
    expect(b.activeTimeAt(1500).label, '第二场');
  });

  test('已完成排在正常和已过期之间', () {
    final a = _block(id: 'a', start: 3000);
    final c = _block(id: 'c', start: 2500);
    final e = _block(id: 'e', start: 1000);
    final ordered = orderForDisplay([e, a, c], 2000, completed: {'c'});
    expect(ordered.map((e) => e.id).toList(), ['a', 'c', 'e']);
  });

  test('内容比较只看业务字段', () {
    final a = _block(start: 1000, timeNote: '截止');
    final same = _block(start: 1000, timeNote: '截止');
    final edited = _block(start: 1000, timeNote: '改期');
    expect(a.sameContent(same), isTrue);
    expect(a.sameContent(edited), isFalse);
  });

  test('TXT 新格式导出后能原样导入', () {
    final point = DateTime(2026, 12, 1, 10);
    final start = DateTime(2026, 12, 1, 11, 30);
    final end = DateTime(2027, 1, 25, 1);
    int sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

    final blocks = [
      _block(id: 'a', title: '点名', body: '晚上九点\n带学生证', start: sec(point)),
      _block(
        id: 'b',
        title: '实验室',
        body: '',
        start: sec(start),
        end: sec(end),
        images: ['0123456789.jpg'],
        source: '609',
        linkText: '通知',
        linkUrl: 'https://a.com/x',
      ),
    ];
    final text = buildExportText(blocks);
    expect(text, startsWith('点名\n晚上九点\n带学生证\n截止时间 2026-12-01 10:00'));
    expect(
      text,
      contains(
        '\n\n实验室\n出处 609\n通知 https://a.com/x\n[图片]\n'
        '时间 2026-12-01 11:30 - 2027-01-25 01:00',
      ),
    );
    // 单时间点不应出现波浪线
    expect(text, isNot(contains('~')));

    final parsed = parseExportText(text);
    expect(parsed.length, 2);
    expect(parsed[0].title, '点名');
    expect(parsed[0].body, '晚上九点\n带学生证');
    expect(parsed[0].timeNote, '');
    expect(parsed[0].endTime, 0);
    expect(parsed[1].title, '实验室');
    expect(parsed[1].body, '');
    expect(parsed[1].timeNote, '');
    expect(parsed[1].source, '609');
    expect(parsed[1].linkText, '通知');
    expect(parsed[1].linkUrl, 'https://a.com/x');
    expect(parsed[1].endTime, sec(end));
  });

  test('TXT 支持自定义时间说明和空正文', () {
    final t = DateTime(2026, 12, 1, 11);
    final block = _block(
      title: '空内容',
      body: '',
      start: t.millisecondsSinceEpoch ~/ 1000,
      timeNote: '报名截止',
    );
    final text = buildExportText([block]);
    expect(text, '空内容\n报名截止 2026-12-01 11:00');
    final parsed = parseExportText(text);
    expect(parsed.single.body, '');
    expect(parsed.single.timeNote, '报名截止');
    expect(parsed.single.endTime, 0);
  });

  test('导入非导出文件会报错', () {
    expect(() => parseExportText('随便一段文字'), throwsFormatException);
  });
}
