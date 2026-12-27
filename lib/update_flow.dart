import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_dialog.dart';
import 'lanzou.dart';
import 'model.dart';
import 'native.dart';
import 'release_verifier.dart';
import 'status.dart';
import 'theme.dart';
import 'update_service.dart';

// 检查到新版本后的交互：提示 -> 下载 -> 安装
class UpdateFlow {
  UpdateFlow({
    required this.service,
    required this.currentVersion,
    required this.setStatus,
  });

  final UpdateService service;
  final String currentVersion;
  final void Function(AppStatus) setStatus;

  // 弹“发现新版本”。用户点“立即更新”后开始下载
  Future<bool> prompt(BuildContext context, UpdateInfo info) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 6),
        contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        title: Text('发现新版本 ${info.version}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本 $currentVersion',
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (info.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  info.notes.trim(),
                  style: const TextStyle(fontSize: 14, height: 1.6),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(Platform.isWindows ? '关闭' : '稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.of(ctx).primaryButton,
              foregroundColor: AppColors.of(ctx).primaryButtonFg,
            ),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );

    // true = 用户点“稍后”（本次启动不再提示）；返回键/点空白 = false（下次启动再问）
    if (go != true) return go == false;
    if (!context.mounted) return false;
    await _downloadAndInstall(context, info);
    return false;
  }

  Future<void> _downloadAndInstall(
    BuildContext context,
    UpdateInfo info,
  ) async {
    debugPrint('update: start ${info.version} ${info.url}');
    final received = ValueNotifier<int>(0);
    final total = ValueNotifier<int>(-1);
    final cancel = _CancelToken();
    var _lastLoggedMb = 0;

    var dialogOpen = true;
    void closeDialog() {
      debugPrint('update: closeDialog open=$dialogOpen');
      if (!dialogOpen) return;
      dialogOpen = false;
      Navigator.of(context, rootNavigator: true).pop();
    }

    setStatus(AppStatus.updating);
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PopScope(
          canPop: false,
          child: _DownloadDialog(
            version: info.version,
            received: received,
            total: total,
            onCancel: () {
              cancel.cancelled = true;
              closeDialog();
            },
          ),
        ),
      ),
    );
    debugPrint('update: dialog pushed');

    try {
      verifyRelease(info);
      final file = await service.download(
        info,
        onProgress: (r, t) {
          received.value = r;
          total.value = t;
          if (r ~/ (8 * 1024 * 1024) != _lastLoggedMb) {
            _lastLoggedMb = r ~/ (8 * 1024 * 1024);
            debugPrint('update: progress $r/$t');
          }
        },
        isCancelled: () => cancel.cancelled,
      );
      if (!context.mounted) return;
      closeDialog();
      setStatus(AppStatus.idle);
      final size = await file.length();
      debugPrint('update: downloaded ${file.path} (${size}B)');
      if (!context.mounted) return;
      // 下载完调起系统安装器
      await _install(context, info, file);
    } on InvalidRelease {
      closeDialog();
      setStatus(AppStatus.idle);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('更新校验失败')));
      }
    } on UpdateCancelled {
      debugPrint('update: cancelled');
      closeDialog();
      setStatus(AppStatus.idle);
    } on LanzouException catch (e) {
      debugPrint('update: lanzou error ${e.message}');
      closeDialog();
      setStatus(AppStatus.idle);
      if (!context.mounted) return;
      await _fallback(context, info, e.message);
    } catch (e) {
      debugPrint('update: error $e');
      closeDialog();
      setStatus(AppStatus.idle);
      if (!context.mounted) return;
      await _fallback(context, info, '下载失败：$e');
    } finally {
      received.dispose();
      total.dispose();
    }
  }

  Future<void> _install(
    BuildContext context,
    UpdateInfo info,
    File file,
  ) async {
    await verifyInstaller(info, file, windows: Platform.isWindows);
    if (!context.mounted) return;
    if (Platform.isWindows) {
      await _installWindows(file);
      return;
    }
    final r = await Native.installApk(file.path);
    switch (r) {
      case 'ok':
      case 'ok_miui':
        setStatus(AppStatus.idle);
        if (context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(const SnackBar(content: Text('请按提示完成安装')));
        }
        return;
      case 'need_permission':
        if (!context.mounted) return;
        final go = await showAppConfirm(
          context,
          title: '需要安装权限',
          message: '安装请求被系统阻止，请在设置里允许“安装未知应用”',
          confirmLabel: '前往',
        );
        if (!go) return;
        await Native.openInstallSettings();
        if (!context.mounted) return;
        final again = await showAppConfirm(
          context,
          title: '确认已授予安装权限',
          confirmLabel: '继续安装',
        );
        if (again && context.mounted) {
          await _install(context, info, file);
        }
        return;
      default:
        if (!context.mounted) return;
        await _fallback(context, info, '系统没有打开安装界面（$r）');
    }
  }

  Future<void> _installWindows(File file) async {
    try {
      await Process.start(file.path, const ['/update'], runInShell: false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      exit(0);
    } catch (e) {
      throw StateError('无法启动安装程序：$e');
    }
  }

  // 自动流程失败的兜底方法：复制提取码 + 用浏览器打开下载页
  Future<void> _fallback(
    BuildContext context,
    UpdateInfo info,
    String reason,
  ) async {
    var copied = false;
    if (info.downloadPassword.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: info.downloadPassword));
      copied = true;
    }
    if (!context.mounted) return;
    final go = await showAppConfirm(
      context,
      title: '自动更新失败',
      message:
          '$reason\n\n请打开浏览器手动下载'
          '${copied ? '，提取码已经复制到剪贴板' : ''}。',
      confirmLabel: '打开浏览器',
    );
    if (go) {
      await Native.openUrl(info.downloadUrl);
    }
  }
}

class _CancelToken {
  bool cancelled = false;
}

class _DownloadDialog extends StatelessWidget {
  const _DownloadDialog({
    required this.version,
    required this.received,
    required this.total,
    required this.onCancel,
  });

  final String version;
  final ValueNotifier<int> received;
  final ValueNotifier<int> total;
  final VoidCallback onCancel;

  static String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 6),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      title: Text('正在下载 $version'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ValueListenableBuilder<int>(
            valueListenable: total,
            builder: (_, t, __) => ValueListenableBuilder<int>(
              valueListenable: received,
              builder: (_, r, __) {
                final hasTotal = t > 0;
                final progress = hasTotal ? (r / t).clamp(0.0, 1.0) : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        backgroundColor: AppColors.of(context).divider,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      hasTotal
                          ? '${(progress! * 100).toStringAsFixed(0)}% · ${_mb(r)} / ${_mb(t)} MB'
                          : '已下载 ${_mb(r)} MB',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.of(context).meta,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 6),
        ],
      ),
      actions: [TextButton(onPressed: onCancel, child: const Text('取消'))],
    );
  }
}
