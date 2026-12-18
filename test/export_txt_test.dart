import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/export_txt.dart';
import 'package:haowai/model.dart';

extension on ImportedBlock {
  String get linkText => links.isEmpty ? '' : links.first.text;
  String get linkUrl => links.isEmpty ? '' : links.first.url;
  int get sortTime => times.first.start;
  int get endTime => times.first.end;
  String get timeNote => times.first.note;
}

int _sec(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

Block _block({
  String title = '测试公告',
  String body = '',
  String source = '',
  String linkText = '',
  String linkUrl = '',
  List<String> images = const [],
  String timeNote = '',
  int? start,
  int end = 0,
}) {
  return Block(
    id: 'x',
    title: title,
    body: body,
    times: [
      BlockTime(
        start: start ?? _sec(DateTime(2026, 12, 1, 23, 59)),
        end: end,
        note: timeNote,
      ),
    ],
    images: images,
    source: source,
    links: linkUrl.isEmpty
        ? const []
        : [BlockLink(text: linkText, url: linkUrl)],
  );
}

void main() {
  test('导出：出处、链接、图片、时间说明和时间同一行，没有 🔗', () {
    final b = _block(
      title: '安全知识竞赛',
      source: '609',
      linkText: '报名表',
      linkUrl: 'https://example.com/notice',
      images: const ['0123456789.jpg'],
      timeNote: '截止时间',
    );
    expect(buildExportText([b]), '''
安全知识竞赛
出处 609
报名表 https://example.com/notice
[图片]
截止时间 2026-12-01 23:59''');
  });

  test('导出：链接说明为空写「相关链接」，行首不再有“链接”前缀', () {
    final b = _block(linkUrl: 'https://a.com/x');
    final text = buildExportText([b]);
    expect(text, contains('相关链接 https://a.com/x'));
    expect(text, isNot(contains('\n链接 ')));
  });

  test('导出：多个时间全部列出，导入后数量一致', () {
    final b = Block(
      id: 'x',
      title: '多时间',
      body: '',
      times: [
        BlockTime(start: _sec(DateTime(2026, 12, 1, 10)), note: '报名截止'),
        BlockTime(
          start: _sec(DateTime(2026, 12, 2, 8)),
          end: _sec(DateTime(2026, 12, 2, 10)),
        ),
      ],
    );
    final text = buildExportText([b]);
    expect(text, contains('报名截止 2026-12-01 10:00'));
    expect(text, contains('\n时间 2026-12-02 08:00 - 2026-12-02 10:00'));

    final imported = parseExportText(text).single;
    expect(imported.times.length, 2);
    expect(imported.times[0].note, '报名截止');
    expect(imported.times[1].note, '');
    expect(imported.times[1].isRange, isTrue);
    expect(imported.sortTime, _sec(DateTime(2026, 12, 1, 10)));
  });

  test('导出：时间段用 - 连接', () {
    final b = _block(
      title: '值班',
      start: _sec(DateTime(2026, 12, 4, 9)),
      end: _sec(DateTime(2026, 12, 5, 9)),
      timeNote: '时间',
    );
    expect(buildExportText([b]), '''
值班
时间 2026-12-04 09:00 - 2026-12-05 09:00''');
  });

  test('导出再导入：字段完整，默认时间说明存空', () {
    final b = _block(
      body: '第一行\n第二行',
      source: '609',
      linkText: '报名表',
      linkUrl: 'https://example.com/notice',
      images: const ['0123456789.jpg'],
    );
    final imported = parseExportText(buildExportText([b])).single;
    expect(imported.title, '测试公告');
    expect(imported.body, '第一行\n第二行');
    expect(imported.source, '609');
    expect(imported.linkText, '报名表');
    expect(imported.linkUrl, 'https://example.com/notice');
    expect(imported.timeNote, '');
    expect(imported.sortTime, b.times.first.start);
    expect(imported.endTime, 0);
  });

  test('导入：链接说明为空、正文为空也能解析', () {
    final imported = parseExportText('''
标题
链接 https://a.com/x
截止时间 2026-12-01 23:59''').single;
    expect(imported.title, '标题');
    expect(imported.body, '');
    expect(imported.linkText, '');
    expect(imported.linkUrl, 'https://a.com/x');
    expect(imported.timeNote, '');
  });

  test('导入：多条公告按空行分开', () {
    final blocks = parseExportText('''
第一条
截止时间 2026-12-01 23:59

第二条
时间 2026-12-04 09:00 - 2026-12-05 09:00''');
    expect(blocks.length, 2);
    expect(blocks.first.title, '第一条');
    expect(blocks.first.endTime, 0);
    expect(blocks.last.title, '第二条');
    expect(blocks.last.endTime, _sec(DateTime(2026, 12, 5, 9)));
  });

  test('导入：自定义时间说明保留', () {
    final blocks = parseExportText('''
标题
报名截止 2026-12-01 23:59''');
    expect(blocks.single.timeNote, '报名截止');
  });

  test('导出：多个链接按顺序各占一行，导入后数量一致', () {
    final b = Block(
      id: 'x',
      title: '多链接',
      body: '正文',
      times: [BlockTime(start: _sec(DateTime(2026, 12, 1, 10)), note: '截止')],
      links: const [
        BlockLink(text: '通知', url: 'https://a.com/1'),
        BlockLink(text: '', url: 'https://a.com/2'),
        BlockLink(text: '报名', url: 'https://a.com/3'),
      ],
    );
    final text = buildExportText([b]);
    expect(
      text,
      contains(
        '通知 https://a.com/1\n'
        '相关链接 https://a.com/2\n'
        '报名 https://a.com/3',
      ),
    );
    final imported = parseExportText(text).single;
    expect(imported.links.length, 3);
    expect(imported.links[0].text, '通知');
    expect(imported.links[1].text, '');
    expect(imported.links[2].url, 'https://a.com/3');
  });

  test('导入：同一公告两个时间开始时间相同会报错', () {
    expect(
      () => parseExportText('''
标题
时间 2026-12-01 10:00
截止时间 2026-12-01 10:00'''),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('开始时间相同'),
        ),
      ),
    );
  });

  test('导入：超过 20 个时间被拒绝', () {
    final lines = <String>['标题'];
    for (var i = 0; i < 21; i++) {
      lines.add('时间 2026-12-${(i + 1).toString().padLeft(2, '0')} 10:00');
    }
    expect(
      () => parseExportText(lines.join('\n')),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('时间超过 20 个'),
        ),
      ),
    );
  });

  test('导入：正文超过 5000 码点被拒绝', () {
    final text = '标题\n${'字' * 5001}\n截止时间 2026-12-01 23:59';
    expect(
      () => parseExportText(text),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('正文超过 5000 个字'),
        ),
      ),
    );
  });

  test('导出再导入：正文里像时间/出处/链接/图片标记的行原样保留', () {
    final b = _block(
      title: '有歧义正文',
      body:
          '普通正文\n'
          '集合时间 2026-12-02 08:30\n'
          '截止时间 2026-12-02 08:30 - 2026-12-02 09:30\n'
          '出处 609\n'
          '参考资料 https://example.com/a\n'
          '链接 说明 https://a.com/x\n'
          '[图片]',
    );
    final text = buildExportText([b]);
    final imported = parseExportText(text).single;
    expect(imported.title, '有歧义正文');
    expect(imported.body, b.body);
    expect(imported.source, '');
    expect(imported.links, isEmpty);
    expect(imported.times.length, 1);
    expect(imported.times.first.start, b.times.first.start);
    expect(imported.times.first.end, 0);
    expect(imported.timeNote, '');
  });

  test('导出再导入：正文以反斜杠开头的行不被吞掉', () {
    final b = _block(body: r'普通\n\不是转义\n\\两个');
    final imported = parseExportText(buildExportText([b])).single;
    expect(imported.body, b.body);
  });

  test('导出再导入：带歧义正文的多条公告仍然分开', () {
    final first = _block(title: '第一条', body: '说明\n集合时间 2026-12-02 08:30');
    final second = _block(title: '第二条', body: '正文');
    final blocks = parseExportText(buildExportText([first, second]));
    expect(blocks.length, 2);
    expect(blocks.first.title, '第一条');
    expect(blocks.first.body, '说明\n集合时间 2026-12-02 08:30');
    expect(blocks.last.title, '第二条');
    expect(blocks.last.body, '正文');
  });
}
