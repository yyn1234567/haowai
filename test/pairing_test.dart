import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/api.dart';
import 'package:haowai/theme.dart';
import 'package:haowai/onboarding_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('注册、补绑与配对使用同一平台标识，配对保留前导零', () async {
    final calls = <String>[];
    final api = Api(
      'https://example.invalid',
      client: MockClient((request) async {
        final body = jsonDecode(request.body);
        expect(body['device'], '123456789abc');
        expect(body['platform'], Platform.isWindows ? 'windows' : 'android');
        calls.add(request.url.path);
        if (request.url.path.endsWith('pair-code')) {
          expect(request.headers['X-Member-Token'], 'member-token');
          return http.Response('{"code":"00123456"}', 200);
        }
        if (request.url.path.endsWith('/pair')) {
          expect(body['code'], '00123456');
          expect(request.headers.containsKey('X-Member-Token'), isFalse);
        }
        return http.Response('{}', 200);
      }),
    );
    const device = '123456789abc';
    await api.session(name: '甲', nickname: '乙', device: device);
    api.memberToken = 'member-token';
    await api.bindDevice(device);
    final result = await api.createPairCode(device);
    api.memberToken = null;
    await api.pairDevice(device, result['code']);
    expect(calls, [
      '/api/session',
      '/api/account/device',
      '/api/account/pair-code',
      '/api/account/pair',
    ]);
  }, skip: kAppKey.isEmpty);
  testWidgets('配对登录仅接受八位数字', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: lightTheme, home: const OnboardingPage()),
    );
    await tester.tap(find.text('配对码登录'));
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    final submit = find.widgetWithText(FilledButton, '登录');
    await tester.enterText(input, 'abc0002345');
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(input, '00123456');
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
