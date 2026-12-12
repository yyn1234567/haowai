import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/server_config.dart';

void main() {
  group('ServerConfig.normalize', () {
    test('原样保留带协议和端口的地址', () {
      expect(
        ServerConfig.normalize('http://yyn123.cn:8845'),
        'http://yyn123.cn:8845',
      );
    });

    test('去掉末尾斜杠', () {
      expect(
        ServerConfig.normalize('http://yyn123.cn:8845/'),
        'http://yyn123.cn:8845',
      );
      expect(
        ServerConfig.normalize('https://api.yyn123.cn/'),
        'https://api.yyn123.cn',
      );
    });

    test('没有协议时补 https', () {
      expect(
        ServerConfig.normalize('yyn123.cn:8845'),
        'https://yyn123.cn:8845',
      );
      expect(ServerConfig.normalize('api.yyn123.cn'), 'https://api.yyn123.cn');
    });

    test('允许中文域名', () {
      expect(ServerConfig.normalize('https://例子.中国'), isNotNull);
    });

    test('拒绝非 http/https 协议', () {
      expect(ServerConfig.normalize('ftp://yyn123.cn'), isNull);
      expect(ServerConfig.normalize('ws://yyn123.cn'), isNull);
    });

    test('拒绝带路径的地址', () {
      expect(ServerConfig.normalize('http://yyn123.cn/api'), isNull);
      expect(ServerConfig.normalize('yyn123.cn/dorm'), isNull);
    });

    test('拒绝 query 和 fragment', () {
      expect(ServerConfig.normalize('http://yyn123.cn?a=1'), isNull);
      expect(ServerConfig.normalize('http://yyn123.cn#top'), isNull);
    });

    test('拒绝空地址和空白', () {
      expect(ServerConfig.normalize(''), isNull);
      expect(ServerConfig.normalize('   '), isNull);
      expect(ServerConfig.normalize('http://a b.cn'), isNull);
    });

    test('拒绝没有主机的地址', () {
      expect(ServerConfig.normalize('http://'), isNull);
      expect(ServerConfig.normalize('https:///path'), isNull);
    });

    test('拒绝带账号密码的地址', () {
      expect(ServerConfig.normalize('https://user:pass@yyn123.cn'), isNull);
    });

    test('拒绝超长地址', () {
      expect(ServerConfig.normalize('https://${'a' * 200}.cn'), isNull);
    });
  });
}
