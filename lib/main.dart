import 'attachments.dart';

import 'dart:async';
import 'dart:io';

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
  if (!accountStore.onboarded) await accountStore.enterOffline();
  if (accountStore.online) await groupStore.loadCache();
  Timer? attachments;
  Timer? images;
  void cleanAttachments() {
    attachments?.cancel();
    attachmentStore.pauseCleanup();
    attachments = Timer(const Duration(milliseconds: 250), () {
      if (!boardStore.canSweepResources || !cloudStore.loaded) return;
      unawaited(
        attachmentStore.sweep({
          for (final b in boardStore.resourceBlocks)
            for (final f in b.attachments) f.id,
          for (final c in boardStore.conflicts)
            for (final f in c.block.attachments) f.id,
          for (final c in cloudStore.entries)
            if (!c.deleted && c.block != null)
              for (final f in c.block!.attachments) f.id,
        }),
      );
    });
  }

  void cleanFiles() {
    cleanAttachments();
    images?.cancel();
    images = Timer(const Duration(seconds: 3), () {
      if (!boardStore.canSweepResources) return;
      final revision = boardStore.revision;
      unawaited(
        ImageStore.instance.sweep(
          {
            for (final b in boardStore.resourceBlocks) ...b.images,
            for (final c in boardStore.conflicts) ...c.block.images,
          },
          stillValid: () =>
              boardStore.revision == revision && boardStore.canSweepResources,
        ),
      );
    });
  }

  boardStore.addListener(cleanFiles);
  cloudStore.addListener(cleanAttachments);
  cleanFiles();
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
        builder: Platform.isWindows
            ? (context, child) {
                final media = MediaQuery.of(context);
                final width = media.size.width.clamp(0.0, 1280.0);
                return ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: Center(
                    child: SizedBox(
                      width: width,
                      child: MediaQuery(
                        data: media.copyWith(
                          size: Size(width, media.size.height),
                        ),
                        child: child!,
                      ),
                    ),
                  ),
                );
              }
            : null,
        home: const ListPage(),
      ),
    );
  }
}
