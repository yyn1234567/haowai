import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'about_page.dart';
import 'account.dart';
import 'api.dart';
import 'app_dialog.dart';
import 'board_store.dart';
import 'default_actions.dart';
import 'display_settings.dart';
import 'export_txt.dart';
import 'model.dart';
import 'native.dart';
import 'onboarding_page.dart';
import 'popup_settings.dart';
import 'reminder.dart';
import 'theme.dart';
import 'ui.dart';

// 设置页：显示 / 默认行为（登录后）/ 权限 / 数据 / 关于。
// showJoinEntry 时（离线状态）顶部“成为262的一员”
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.api,
    required this.currentVersion,
    required this.onCheckUpdate,
    this.showJoinEntry = false,
  });

  final Api api;
  final String currentVersion;
  final Future<void> Function() onCheckUpdate;
  final bool showJoinEntry;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SectionDivider extends StatelessWidget {
  const _SectionDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: AppSpace.gutter),
      child: Divider(height: 1),
    );
  }
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  bool _busy = false;
  bool? _calendarOn;
  bool? _tray;
  Future<void> _pairCode() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final data = await widget.api.createPairCode(await accountDevice());
      final expires = DateTime.fromMillisecondsSinceEpoch(
        (data['expires_at'] as int) * 1000,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isWindowsClient ? '配对手机' : '配对电脑'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                data['code'] as String,
                style: const TextStyle(fontSize: 28, letterSpacing: 4),
              ),
              const SizedBox(height: 12),
              Text('有效期至 ${DateFormat('HH:mm:ss').format(expires)}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) _snack(e is ApiException ? e.message : '生成配对码失败');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _online => accountStore.online;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    bodyDisplayController.addListener(_refresh);
    defaultActions.addListener(_refresh);
    reminderStore.addListener(_refresh);
    accountStore.addListener(_refresh);
    _loadCalendarPermission();
    if (isWindowsClient) {
      Native.closeToTray().then((v) {
        if (mounted) setState(() => _tray = v);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    bodyDisplayController.removeListener(_refresh);
    defaultActions.removeListener(_refresh);
    reminderStore.removeListener(_refresh);
    accountStore.removeListener(_refresh);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadCalendarPermission();
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadCalendarPermission() async {
    final granted = await Native.calendarPermission();
    if (granted) await reminderStore.markCalendarGranted();
    if (mounted) setState(() => _calendarOn = granted);
  }

  // 权限行：“去开启”跳系统设置
  Future<void> _openCalendar() async {
    await Native.openCalendarSettings();
  }

  Future<void> _onJoin() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const OnboardingPage(canCancel: true)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _pickTheme() async {
    final mode = await showAppChoiceDialog<ThemeMode>(
      context: context,
      title: '深色模式',
      selected: themeController.value,
      choices: [
        for (final mode in ThemeMode.values)
          AppChoice(
            value: mode,
            label: ThemeController.label(mode),
            icon: switch (mode) {
              ThemeMode.system => Icons.brightness_auto_outlined,
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
            },
          ),
      ],
    );
    if (mode == null) return;
    await themeController.setMode(mode);
    if (mounted) setState(() {});
  }

  // ---------- 外观：首页正文显示 ----------

  Future<void> _pickBodyDisplay() async {
    final current = bodyDisplayController.mode;
    final mode = await showAppChoiceDialog<BodyDisplayMode>(
      context: context,
      title: '正文显示',
      selected: current,
      choices: [
        for (final m in BodyDisplayMode.values)
          AppChoice(
            value: m,
            label: switch (m) {
              BodyDisplayMode.auto => '自动折叠',
              BodyDisplayMode.hidden => '不显示',
              BodyDisplayMode.lines => '手动设置',
              BodyDisplayMode.full => '全部展开',
            },
            icon: switch (m) {
              BodyDisplayMode.auto => Icons.auto_awesome_outlined,
              BodyDisplayMode.hidden => Icons.visibility_off_outlined,
              BodyDisplayMode.lines => Icons.notes_rounded,
              BodyDisplayMode.full => Icons.unfold_more_rounded,
            },
          ),
      ],
    );
    if (mode == null) return;
    if (mode == BodyDisplayMode.lines) {
      final lines = await _askBodyLines();
      if (lines == null) return;
      await bodyDisplayController.setLines(lines);
    } else {
      await bodyDisplayController.setMode(mode);
    }
  }

  Future<int?> _askBodyLines() async {
    final controller = TextEditingController(
      text: '${bodyDisplayController.lines}',
    );
    var error = '';
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final colors = AppColors.of(ctx);
          return AlertDialog(
            titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 4),
            contentPadding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
            actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            title: const Text('正文行数'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: TextStyle(fontSize: 16, color: colors.title),
                  decoration: InputDecoration(
                    suffixText: '行',
                    errorText: error,
                    filled: true,
                    fillColor: colors.imagePlaceholder.withValues(alpha: 0.7),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final n = int.tryParse(controller.text.trim());
                  if (n == null || n < 1 || n > 50) {
                    setLocal(() => error = '请输入 1~50');
                    return;
                  }
                  Navigator.pop(ctx, n);
                },
                style: FilledButton.styleFrom(
                  backgroundColor: colors.primaryButton,
                  foregroundColor: colors.primaryButtonFg,
                ),
                child: const Text('确定'),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
    return result;
  }

  // ---------- 默认行为：覆盖 ----------
  Future<void> _pickOverwriteAction() async {
    final target = await showAppChoiceDialog<EditTarget>(
      context: context,
      title: '覆盖操作',
      selected: defaultActions.overwriteAction,
      choices: [
        for (final t in EditTarget.values)
          AppChoice(
            value: t,
            label: overwriteTargetLabel(t),
            icon: switch (t) {
              EditTarget.ask => Icons.help_outline,
              EditTarget.both => Icons.sync_rounded,
              EditTarget.cloud => Icons.cloud_upload_outlined,
              EditTarget.local => Icons.smartphone_outlined,
            },
          ),
      ],
    );
    if (target == null) return;
    await defaultActions.setOverwrite(target);
  }

  Future<void> _openAbout() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AboutPage(
          api: widget.api,
          currentVersion: widget.currentVersion,
          onCheckUpdate: widget.onCheckUpdate,
        ),
      ),
    );
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final candidates = boardStore.blocks;
      if (candidates.isEmpty) {
        _snack('没有可导出的公告');
        return;
      }
      final now = DateTime.now();
      if (!mounted) return;
      final result = await showDialog<({bool copy, List<Block> blocks})>(
        context: context,
        builder: (_) => ExportDialog(
          blocks: candidates,
          localOnly: {
            for (final b in candidates)
              if (boardStore.entryOf(b.id)?.localOnly == true) b.id,
          },
          now: now.millisecondsSinceEpoch ~/ 1000,
        ),
      );
      if (result == null || !mounted) return;
      final blocks = result.blocks;
      if (result.copy) {
        await Clipboard.setData(ClipboardData(text: buildCopyText(blocks)));
        if (mounted) _snack('已复制 ${blocks.length} 条公告');
        return;
      }
      final text = buildExportText(blocks);
      final name = '号外-${DateFormat('yyyyMMdd-HHmm').format(now)}.txt';
      final r = await Native.exportText(name, text);
      if (!mounted) return;
      if (r == 'ok') {
        _snack('已导出 ${blocks.length} 条公告');
      } else if (r == 'cancelled') {
        // 用户取消，不提示
      } else {
        _snack('导出失败：$r');
      }
    } catch (e) {
      if (mounted) _snack('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    String? text;
    try {
      text = await Native.importText();
    } on NativeException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack('导入失败：${e.message}');
      }
      return;
    }
    if (text == null || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    List<ImportedBlock> blocks;
    try {
      blocks = parseExportText(text);
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack('导入失败：${e.message}');
      }
      return;
    }
    if (!mounted) return;

    final ok = await showAppConfirm(
      context,
      title: '导入 ${blocks.length} 条公告？',
      confirmLabel: '导入',
    );
    if (!ok || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    var done = 0;
    try {
      final created = await boardStore.createBatch([
        for (final b in blocks)
          Block(
            id: '',
            title: b.title,
            body: b.body,
            times: b.times,
            source: b.source,
            links: b.links,
          ),
      ]);
      done = created.length;
      if (mounted) _snack('已导入 $done 条公告');
    } on BoardStoreException catch (e) {
      done = blocks.length;
      if (mounted) _snack('已导入 $done 条，本机保存失败：${e.message}');
    } catch (e) {
      if (mounted) _snack('已导入 $done 条，失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final calendarText = _calendarOn == null
        ? '…'
        : _calendarOn!
        ? '已开启'
        : '去开启';
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (widget.showJoinEntry)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.gutter,
                    ),
                    title: const Text('成为262的一员'),
                    trailing: const Icon(Icons.chevron_right, size: 18),
                    onTap: _onJoin,
                  ),
                const SectionHeader('显示'),
                _valueTile(
                  '正文显示',
                  bodyDisplayController.label,
                  _pickBodyDisplay,
                ),
                _valueTile(
                  '深色模式',
                  ThemeController.label(themeController.value),
                  _pickTheme,
                ),
                if (_online)
                  SwitchListTile(
                    title: const Text('接收普通弹窗'),
                    value: popupSettings.showNormal,
                    onChanged: (v) async {
                      await popupSettings.setShowNormal(v);
                      if (mounted) setState(() {});
                    },
                  ),
                const _SectionDivider(),
                if (_online) ...[
                  const SectionHeader('操作'),
                  _actionTile(
                    isWindowsClient ? '配对手机' : '配对电脑',
                    Icons.chevron_right,
                    _busy ? null : _pairCode,
                  ),
                  const _SectionDivider(),
                ],
                if (_online || isWindowsClient) ...[
                  const SectionHeader('默认行为'),
                  if (isWindowsClient)
                    SwitchListTile(
                      title: const Text('关闭时最小化到托盘'),
                      value: _tray ?? false,
                      onChanged: _tray == null
                          ? null
                          : (v) async {
                              await Native.setCloseToTray(v);
                              if (mounted) setState(() => _tray = v);
                            },
                    ),
                  if (_online)
                    _valueTile(
                      '覆盖操作',
                      defaultActions.overwriteLabel,
                      _pickOverwriteAction,
                    ),
                  const _SectionDivider(),
                ],
                const SectionHeader('权限'),
                _valueTile(
                  isWindowsClient ? '通知提醒' : '日历提醒',
                  calendarText,
                  _openCalendar,
                ),
                const _SectionDivider(),
                const SectionHeader('数据'),
                _actionTile(
                  '导入公告',
                  Icons.chevron_right,
                  _busy ? null : _import,
                ),
                _actionTile(
                  '导出公告',
                  Icons.chevron_right,
                  _busy ? null : _export,
                ),
                const _SectionDivider(),
                _actionTile('关于', Icons.chevron_right, _openAbout),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 右侧显示当前值 + 箭头：点开是选项弹窗
  Widget _valueTile(String title, String value, VoidCallback? onTap) {
    return ListTile(
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: ValueText(value),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right, size: 18),
        ],
      ),
      onTap: onTap,
    );
  }

  // 右侧是动作图标：点一下直接执行
  Widget _actionTile(String title, IconData icon, VoidCallback? onTap) {
    return ListTile(
      title: Text(title),
      trailing: Icon(icon, size: 18, color: AppColors.of(context).meta),
      onTap: onTap,
    );
  }
}

class ExportDialog extends StatefulWidget {
  const ExportDialog({
    super.key,
    required this.blocks,
    this.localOnly = const {},
    required this.now,
  });
  final List<Block> blocks;
  final Set<String> localOnly;
  final int now;
  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late final selected = {
    for (final b in widget.blocks)
      if (!widget.localOnly.contains(b.id) &&
          b.phaseAt(widget.now) != BlockPhase.expired)
        b,
  };
  void finish(bool copy) => Navigator.pop(context, (
    copy: copy,
    blocks: widget.blocks.where(selected.contains).toList(),
  ));
  @override
  Widget build(BuildContext context) {
    final all = selected.length == widget.blocks.length;
    return AlertDialog(
      title: const Text('导出公告'),
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      content: SizedBox(
        width: 380,
        height: MediaQuery.sizeOf(context).height * 0.5,
        child: Column(
          children: [
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('全选'),
              tristate: true,
              value: all
                  ? true
                  : selected.isEmpty
                  ? false
                  : null,
              onChanged: (_) => setState(() {
                if (all) {
                  selected.clear();
                } else {
                  selected.addAll(widget.blocks);
                }
              }),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: widget.blocks.length,
                itemBuilder: (context, i) {
                  final b = widget.blocks[i];
                  return CheckboxListTile(
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      b.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    value: selected.contains(b),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        selected.add(b);
                      } else {
                        selected.remove(b);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: selected.isEmpty ? null : () => finish(true),
          child: const Text('复制'),
        ),
        FilledButton(
          onPressed: selected.isEmpty ? null : () => finish(false),
          child: const Text('导出'),
        ),
      ],
    );
  }
}
