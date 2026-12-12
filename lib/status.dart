import 'package:flutter/material.dart';

import 'theme.dart';

// 首页右上角状态条的几种状态。idle 表示不显示
enum AppStatus { idle, offline, connecting, synced, failed, updating, checking }

extension AppStatusView on AppStatus {
  String? get label => switch (this) {
    AppStatus.idle => null,
    AppStatus.offline => '离线',
    AppStatus.connecting => '同步中',
    AppStatus.synced => '已同步',
    AppStatus.failed => '同步失败',
    AppStatus.updating => '更新中',
    AppStatus.checking => '检查更新',
  };
}

Color statusColor(AppStatus status, BuildContext context) {
  final colors = AppColors.of(context);
  return switch (status) {
    AppStatus.idle => Colors.transparent,
    AppStatus.offline => colors.meta,
    AppStatus.connecting || AppStatus.checking => colors.meta,
    AppStatus.synced => colors.ongoingFg,
    AppStatus.updating => Theme.of(context).colorScheme.primary,
    AppStatus.failed => colors.danger,
  };
}
