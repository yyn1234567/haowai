import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'account.dart';
import 'board_store.dart';
import 'cloud_store.dart';
import 'default_actions.dart';
import 'display_settings.dart';
import 'groups.dart';
import 'hidden_store.dart';
import 'image_store.dart';
import 'list_page.dart';
import 'popup_settings.dart';
import 'reminder.dart';
import 'server_config.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await themeController.load();
  await reminderStore.load();
  await bodyDisplayController.load();
  await defaultActions.load();
  await popupSettings.load();
  await hiddenStore.load();
  // 服务器地址要在公告库之前加载：图片缓存键和同步都依赖 appApi.baseUrl
  await serverConfig.load();
  await boardStore.load();
  await cloudStore.load();
  await accountStore.load();
  // 2.0.1 起第一次启动直接进主界面（离线），引导只在点“成为262的一员”时打开。
  if (!accountStore.onboarded) await accountStore.enterOffline();
  if (accountStore.online) {
    await groupStore.load();
  }
  await ImageStore.instance.migrateFromTemp();
  // 启动后回收没有被任何公告引用、且超过保护期的本地图片
  unawaited(
    ImageStore.instance.sweep({for (final b in boardStore.blocks) ...b.images}),
  );
  runApp(const HaowaiApp());
}

class HaowaiApp extends StatelessWidget {
  const HaowaiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeController,
      builder: (context, mode, _) => MaterialApp(
        title: '号外',
        debugShowCheckedModeBanner: false,
        theme: lightTheme,
        darkTheme: darkTheme,
        themeMode: mode,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const ListPage(),
      ),
    );
  }
}
