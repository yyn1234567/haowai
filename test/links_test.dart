import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/links.dart';

void main() {
  test('链接自动补协议', () {
    expect(normalizeUrl('example.com/a?b=1'), 'https://example.com/a?b=1');
    expect(normalizeUrl(' http://a.cn '), 'http://a.cn');
    expect(normalizeUrl('https://a.cn/x'), 'https://a.cn/x');
    expect(normalizeUrl(''), '');
  });

  test('非法链接返回 null', () {
    expect(normalizeUrl('not a url'), isNull);
    expect(normalizeUrl('https://'), isNull);
    expect(normalizeUrl('ftp://a.cn/x'), isNull);
  });
}
