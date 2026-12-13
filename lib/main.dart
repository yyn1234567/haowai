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
import 'sync_dialog.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 启动时各模块的本地数据互不依赖，一起读，别一个个排队。
  await Future.wait([
    themeController.load(),
    reminderStore.load(),
    bodyDisplayController.load(),
    defaultActions.load(),
    popupSettings.load(),
    hiddenStore.load(),
    // 服务器地址要在公告库之前加载：图片缓存键和同步都依赖 appApi.baseUrl
    serverConfig.load(),
    syncScopePrefs.load(),
    boardStore.load(),
    cloudStore.load(),
    accountStore.load(),
  ]);
  // 2.0.1 起第一次启动直接进主界面（离线），引导只在点“成为262的一员”时打开。
  if (!accountStore.onboarded) await accountStore.enterOffline();
  // 群组列表是网络请求，绝不能挡在首屏前面：首页拉数据时再加载。
  if (accountStore.online) unawaited(groupStore.load());
  // 图片搬运/回收放到首帧之后，不影响启动。
  unawaited(ImageStore.instance.migrateFromTemp());
  runApp(const HaowaiApp());
  // 启动后回收没有被任何公告引用、且超过保护期的本地图片
  unawaited(
    ImageStore.instance.sweep({for (final b in boardStore.blocks) ...b.images}),
  );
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
