import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/limits.dart';
import 'package:haowai/model.dart';

String? _check({
  String title = '标题',
  String body = '',
  String source = '',
  List<BlockTime>? times,
  List<BlockLink> links = const [],
  List<String> images = const [],
}) => validateBlockDraft(
  title: title,
  body: body,
  source: source,
  times: times ?? const [BlockTime(start: 1000)],
  links: links,
  images: images,
);

void main() {
  test('正文字段按码点限制 5000', () {
    expect(_check(body: '字' * 5000), isNull);
    expect(_check(body: '字' * 5001), '内容最多 5000 个字');
    // 组合字符：字形簇 1 个、码点 2 个，也要按码点算。
    expect(_check(body: 'a\u0301' * 2500), isNull);
    expect(_check(body: 'a\u0301' * 2501), '内容最多 5000 个字');
  });

  test('标题、出处、时间说明、链接说明按码点限制', () {
    expect(_check(title: '题' * 40), isNull);
    expect(_check(title: '题' * 41), '标题最多 40 个字');
    expect(_check(source: '源' * 40), isNull);
    expect(_check(source: '源' * 41), '出处最多 40 个字');
    expect(
      _check(times: [BlockTime(start: 1000, note: '说' * 31)]),
      '时间说明最多 30 个字',
    );
    expect(
      _check(
        links: [BlockLink(text: '链' * 21, url: 'https://a.com')],
      ),
      '链接说明最多 20 个字',
    );
    expect(
      _check(
        links: [BlockLink(text: '', url: 'https://a.com/${'x' * 1000}')],
      ),
      '链接地址最多 1000 个字',
    );
  });

  test('时间最多 20 个，且开始时间不能重复', () {
    final times = [
      for (var i = 0; i < 20; i++) BlockTime(start: 1000 + i.toInt()),
    ];
    expect(_check(times: times), isNull);
    expect(
      _check(times: [...times, const BlockTime(start: 99999)]),
      '最多 20 个时间',
    );
    expect(
      _check(
        times: const [
          BlockTime(start: 1000, note: '一'),
          BlockTime(start: 1000, note: '二'),
        ],
      ),
      '有两个时间开始时间相同，请调整',
    );
    expect(
      _check(
        times: const [
          BlockTime(start: 1000),
          BlockTime(start: 1000, end: 2000),
        ],
      ),
      '有两个时间开始时间相同，请调整',
    );
  });

  test('链接和图片数量上限', () {
    final links = [
      for (var i = 0; i < 10; i++)
        BlockLink(text: '链$i', url: 'https://a.com/$i'),
    ];
    expect(_check(links: links), isNull);
    expect(
      _check(
        links: [
          ...links,
          const BlockLink(url: 'https://a.com/x'),
        ],
      ),
      '最多 10 个链接',
    );
    final images = [for (var i = 0; i < 9; i++) '0123456789abcdef$i.jpg'];
    expect(_check(images: images), isNull);
    expect(_check(images: [...images, 'extra.jpg']), '最多 9 张图片');
  });
}
