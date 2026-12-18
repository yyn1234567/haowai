import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/wechat_link.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('公众号文章链接', () {
    test('识别短链、长链和带参数的链接', () {
      expect(isWechatArticleUrl('https://mp.weixin.qq.com/s/abc'), isTrue);
      expect(
        isWechatArticleUrl(
          'http://mp.weixin.qq.com/s?__biz=MzA=&mid=1&idx=1&sn=abc#rd',
        ),
        isTrue,
      );
      expect(
        isWechatArticleUrl('https://MP.WEIXIN.QQ.COM/s/abc?from=singlemessage'),
        isTrue,
      );
    });

    test('其它链接不识别为公众号文章', () {
      expect(
        isWechatArticleUrl(
          'https://mp.weixin.qq.com/mp/profile_ext?action=home&__biz=MzA=',
        ),
        isFalse,
      );
      expect(isWechatArticleUrl('https://mp.weixin.qq.com/s/'), isFalse);
      expect(isWechatArticleUrl('https://mp.weixin.qq.com/sx/abc'), isFalse);
      expect(isWechatArticleUrl('https://weixin.qq.com/r/abc'), isFalse);
      expect(
        isWechatArticleUrl('https://mp.weixin.qq.com.evil.example/s/abc'),
        isFalse,
      );
      expect(
        isWechatArticleUrl(
          'https://example.com/?u=https://mp.weixin.qq.com/s/a',
        ),
        isFalse,
      );
      expect(isWechatArticleUrl('ftp://mp.weixin.qq.com/s/abc'), isFalse);
    });

    test('用文章地址换取微信深链', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response(
          jsonEncode({
            'base_resp': {'exportkey_token': '', 'ret': 0},
            'url': 'weixin://dl/business/?ticket=abc123',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      const url = 'https://mp.weixin.qq.com/s?__biz=MzA=&mid=1&idx=1&sn=abc#rd';

      expect(
        await wechatArticleDeepLink(url, client: client),
        'weixin://dl/business/?ticket=abc123',
      );
      expect(sent.method, 'POST');
      expect(sent.url.toString(), 'https://mp.weixin.qq.com/mp/jumptoweixin');
      expect(sent.headers['referer'], 'https://mp.weixin.qq.com/');
      expect(
        sent.headers['content-type'],
        contains('application/x-www-form-urlencoded'),
      );
      expect(sent.bodyFields, {'link': url, 'click_type': 'bar_praise'});
    });

    test('非文章链接不请求换票', () async {
      var called = false;
      final client = MockClient((request) async {
        called = true;
        return http.Response('{}', 200);
      });

      expect(
        await wechatArticleDeepLink(
          'https://mp.weixin.qq.com/mp/profile_ext?action=home',
          client: client,
        ),
        isNull,
      );
      expect(called, isFalse);
    });

    test('换票失败或返回异常时不给深链', () async {
      final responses = <Object>[
        http.Response('{"base_resp":{"ret":-2}}', 200),
        http.Response('{"base_resp":{"ret":0}}', 200),
        http.Response(
          '{"base_resp":{"ret":0},"url":"https://mp.weixin.qq.com/s/abc"}',
          200,
        ),
        http.Response(
          '{"base_resp":{"ret":0},"url":"weixin://dl/other/?ticket=abc"}',
          200,
        ),
        http.Response(
          '{"base_resp":{"ret":0},"url":"weixin://dl/business/?ticket="}',
          200,
        ),
        http.Response('<html>error</html>', 200),
        http.Response(
          '{"base_resp":{"ret":0},"url":"weixin://dl/business/?ticket=abc"}',
          502,
        ),
      ];
      for (final response in responses) {
        final client = MockClient((request) async => response as http.Response);
        expect(
          await wechatArticleDeepLink(
            'https://mp.weixin.qq.com/s/abc',
            client: client,
          ),
          isNull,
        );
      }
      final broken = MockClient((request) async => throw Exception('offline'));
      expect(
        await wechatArticleDeepLink(
          'https://mp.weixin.qq.com/s/abc',
          client: broken,
        ),
        isNull,
      );
    });
  });
}
