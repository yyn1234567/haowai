import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'account.dart';
import 'app_dialog.dart';
import 'block_images.dart';
import 'board_store.dart';
import 'edit_page.dart';
import 'groups.dart';
import 'links.dart';
import 'model.dart';
import 'native.dart';
import 'reminder.dart';
import 'reminder_ui.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'time_display.dart';

// 云端页预览底部的操作按钮；最后一个当主按钮
class PreviewAction {
  const PreviewAction({required this.label, required this.onPressed});

  final String label;
  final Future<void> Function() onPressed;
}

// 点击首页公告后先先进预览；完成在底部，编辑在右上角
class PreviewPage extends StatefulWidget {
  const PreviewPage({
    super.key,
    required this.api,
    required this.block,
    required this.nowSec,
    this.completed = false,
    this.onToggleCompleted,
    this.readOnly = false,
    this.actionLabel,
    this.onAction,
    this.actions,
    this.onDelete,
  });

  final Api api;
  final Block block;

  // 服务器校正后的当前时间，用来算“今天/明天”
  final int nowSec;

  // 完成状态只存本机，不改服务器
  final bool completed;
  final Future<void> Function(bool completed)? onToggleCompleted;

  // 只读预览：云端公告用，只展示内容 + 底部操作
  final bool readOnly;
  final String? actionLabel;
  final Future<void> Function()? onAction;
  final List<PreviewAction>? actions;
  final Future<void> Function()? onDelete;

  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  bool _editing = false;
  bool _toggling = false;
  bool _uploading = false;
  bool _actionBusy = false;
  late bool _completed;

  bool _pinned = false;
  late final int _openedAtMs;

  @override
  void initState() {
    super.initState();
    _completed = widget.completed;
    _pinned = reminderStore.isPinned(widget.block.id);
    _openedAtMs = DateTime.now().millisecondsSinceEpoch;
    reminderStore.addListener(_onReminderStoreChanged);
  }

  @override
  void dispose() {
    reminderStore.removeListener(_onReminderStoreChanged);
    super.dispose();
  }

  int get _nowSec =>
      widget.nowSec +
      (DateTime.now().millisecondsSinceEpoch - _openedAtMs) ~/ 1000;

  void _onReminderStoreChanged() {
    if (!mounted) return;
    setState(() {
      _pinned = reminderStore.isPinned(widget.block.id);
    });
  }

  Future<void> _edit() async {
    if (_editing) return;
    setState(() => _editing = true);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditPage(api: widget.api, block: widget.block),
      ),
    );
    if (!mounted) return;
    setState(() => _editing = false);
    if (changed == true) Navigator.of(context).pop(true);
  }

  Future<void> _toggleCompleted() async {
    if (_toggling) return;
    setState(() => _toggling = true);
    final next = !_completed;
    try {
      await widget.onToggleCompleted?.call(next);
      if (!mounted) return;
      if (next) unawaited(HapticFeedback.lightImpact());
      setState(() => _completed = next);
      Navigator.of(context).pop(false);
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  // ---------- 置顶 / 提醒 ----------

  Future<void> _togglePin() async {
    await reminderStore.setPinned(widget.block.id, !_pinned);
    unawaited(HapticFeedback.lightImpact());
  }

  Future<void> _openReminder(BlockTime time) async {
    final next = await showReminderTimesDialog(
      context,
      isRange: time.isRange,
      current: reminderStore.leadsOf(widget.block.id, time.start),
    );
    if (next == null || !mounted) return;
    await reminderStore.setLeads(widget.block.id, time.start, next);
    if (next.isNotEmpty) await _ensureCalendar();
  }

  // ---------- 上传 / 权限 ----------

  Future<void> _upload() async {
    if (_uploading) return;
    if (!accountStore.online) {
      _snack('离线模式不能上传');
      return;
    }
    final entry = boardStore.entryOf(widget.block.id);
    if (entry == null) return;

    // 已经上传过且没有改动：只调“允许同群成员修改/删除”
    if (entry.uploaded && !entry.dirty) {
      final allow = await _pickPermission(entry.allowOthers);
      if (allow == null || !mounted || allow == entry.allowOthers) return;
      setState(() => _uploading = true);
      try {
        await boardStore.setAllowOthers(widget.block.id, allow);
        final result = await syncEngine.pushEdit(widget.block.id);
        if (!mounted) return;
        setState(() => _uploading = false);
        _afterPermission(result);
      } on ApiException catch (e) {
        if (!mounted) return;
        setState(() => _uploading = false);
        _snack('保存失败：${e.message}');
      } catch (e) {
        if (!mounted) return;
        setState(() => _uploading = false);
        _snack('保存失败：$e');
      }
      return;
    }

    final picked = await _pickGroup(entry);
    if (picked == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final result = await syncEngine.upload(
        widget.block.id,
        groupId: picked.$1,
        allowOthers: picked.$2,
      );
      if (!mounted) return;
      setState(() => _uploading = false);
      switch (result.status) {
        case UploadStatus.uploaded:
          setState(() {});
          unawaited(HapticFeedback.lightImpact());
          _snack('已上传');
          return;
        case UploadStatus.serverNewer:
          await _resolveUploadConflict(result);
          return;
        case UploadStatus.failed:
          _snack('上传失败：${result.message}');
          return;
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      _snack('上传失败：${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      _snack('上传失败：$e');
    }
  }

  void _afterPermission(UploadResult result) {
    switch (result.status) {
      case UploadStatus.uploaded:
        setState(() {});
        _snack('已保存');
      case UploadStatus.serverNewer:
        _snack('云端又更新了，请重新处理');
      case UploadStatus.failed:
        _snack('保存失败：${result.message}');
    }
  }

  Future<bool?> _pickPermission(bool allow) {
    var value = allow;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('公告权限'),
          content: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('允许同群成员修改/删除'),
            value: value,
            onChanged: (v) => setLocal(() => value = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, value),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  // 选一个群上传；已上传的公告群锁定，不能再换群
  Future<(String, bool)?> _pickGroup(StoredBlock entry) async {
    final groups = groupStore.groups;
    if (groups.isEmpty) {
      _snack('还没有加入群组');
      return null;
    }
    final bound = entry.uploaded ? entry.groupId : '';
    var selected = groups.any((g) => g.id == bound)
        ? bound
        : groups.any((g) => g.id == entry.groupId)
        ? entry.groupId
        : groups.any((g) => g.isPublic)
        ? groups.firstWhere((g) => g.isPublic).id
        : groups.first.id;
    var allow = entry.allowOthers;
    return showDialog<(String, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('上传到群组'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final g in groups)
                  RadioListTile<String>(
                    dense: true,
                    value: g.id,
                    groupValue: selected,
                    onChanged: bound.isNotEmpty && g.id != bound
                        ? null
                        : (v) {
                            if (v != null) setDlg(() => selected = v);
                          },
                    title: Text(g.name),
                  ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('允许同群成员修改/删除'),
                  value: allow,
                  onChanged: (v) => setDlg(() => allow = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, (selected, allow)),
              child: const Text('上传'),
            ),
          ],
        ),
      ),
    );
  }

  // 服务器已有同 id 的不同内容：默认取消，用户明确选择后才动数据
  Future<void> _resolveUploadConflict(UploadResult result) async {
    var current = result;
    while (current.status == UploadStatus.serverNewer && mounted) {
      final server = current.server;
      if (server == null) return;
      final choice = await showAppChoiceDialog<String>(
        context: context,
        title: '服务器上已有这条公告',
        choices: const [
          AppChoice(
            value: 'server',
            label: '使用服务器版本',
            icon: Icons.cloud_download_outlined,
          ),
          AppChoice(
            value: 'local',
            label: '保留本地并覆盖',
            icon: Icons.cloud_upload_outlined,
          ),
        ],
      );
      if (choice == null || !mounted) return;
      if (choice == 'server') {
        await syncEngine.useServerVersion(widget.block.id, server);
        if (!mounted) return;
        _snack('已使用服务器版本');
        Navigator.of(context).pop(true);
        return;
      }
      current = await syncEngine.keepLocalUpload(widget.block.id, server);
      if (!mounted) return;
      if (current.status == UploadStatus.uploaded) {
        setState(() {});
        _snack('已上传');
        return;
      }
      if (current.status == UploadStatus.failed) {
        _snack('上传失败：${current.message}');
        return;
      }
    }
  }

  Future<void> _runAction() async {
    final action = widget.onAction;
    if (action == null || _actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await action();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionBusy = false);
      _snack('操作失败：$e');
    }
  }

  // 云端预览右上角的删除：直接从云端删掉这条
  Future<void> _deleteFromCloud() async {
    final onDelete = widget.onDelete;
    if (onDelete == null || _actionBusy) return;
    final ok = await showAppConfirm(
      context,
      title: '从云端删除？',
      message: '其他设备也将看不到此公告',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _actionBusy = true);
    try {
      await onDelete();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionBusy = false);
      _snack('删除失败：$e');
    }
  }

  Future<void> _runCustom(PreviewAction action) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await action.onPressed();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionBusy = false);
      _snack('操作失败：$e');
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _ensureCalendar() async {
    if (await Native.calendarPermission()) {
      // 权限已开时也主动同步一次，避免刚才 track 的同步早于权限检查
      await reminderStore.markCalendarGranted();
      reminderStore.refresh();
      return;
    }
    if (!mounted) return;
    if (!reminderStore.calendarAsked) {
      await reminderStore.markCalendarAsked();
      final r = await Native.requestCalendarPermission();
      if (!mounted) return;
      if (r == 'granted') {
        await reminderStore.markCalendarGranted();
        reminderStore.refresh();
        return;
      }
    }
    // 只有开过又被关掉才提示；从没开过的不打扰
    if (!mounted || !reminderStore.calendarEverGranted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('日历权限被关闭'),
          action: SnackBarAction(
            label: '重新开启',
            onPressed: () async {
              final r = await Native.requestCalendarPermission();
              if (r == 'granted') {
                await reminderStore.markCalendarGranted();
                reminderStore.refresh();
              }
            },
          ),
        ),
      );
  }

  Widget _readOnlyBar(AppColors colors) {
    final actions = widget.actions;
    if (actions == null || actions.isEmpty) {
      return FilledButton(
        onPressed: _actionBusy ? null : _runAction,
        style: FilledButton.styleFrom(
          backgroundColor: colors.primaryButton,
          foregroundColor: colors.primaryButtonFg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: _actionBusy
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.primaryButtonFg,
                ),
              )
            : Text(
                widget.actionLabel ?? '接收',
                style: const TextStyle(fontSize: 16),
              ),
      );
    }

    Widget button(PreviewAction action, bool primary) {
      final fg = primary ? colors.primaryButtonFg : colors.title;
      final label = _actionBusy && primary
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
            )
          : Text(
              action.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15),
            );
      final onPressed = _actionBusy ? null : () => _runCustom(action);
      if (primary) {
        return FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: colors.primaryButton,
            foregroundColor: colors.primaryButtonFg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: label,
        );
      }
      return OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          side: BorderSide(color: colors.divider),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: label,
      );
    }

    if (actions.length == 1) return button(actions.first, true);
    return Row(
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: button(actions[i], i == actions.length - 1)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final block = widget.block;
    final nowSec = _nowSec;

    return Scaffold(
      appBar: AppBar(
        title: const Text('预览公告'),
        actions: [
          if (widget.readOnly && widget.onDelete != null)
            IconButton(
              tooltip: '从云端删除',
              onPressed: _actionBusy ? null : _deleteFromCloud,
              icon: Icon(Icons.delete_outline, size: 21, color: colors.danger),
            ),
          if (!widget.readOnly)
            IconButton(
              tooltip: '同步 / 提交',
              onPressed: _uploading ? null : _upload,
              icon: _uploading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_outlined, size: 21),
            ),
          if (!widget.readOnly)
            IconButton(
              tooltip: _pinned ? '取消置顶' : '置顶',
              onPressed: _togglePin,
              icon: Icon(
                _pinned ? Icons.push_pin : Icons.push_pin_outlined,
                size: 21,
                color: _pinned
                    ? Theme.of(context).colorScheme.primary
                    : colors.body,
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    block.title,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: colors.title,
                    ),
                  ),
                ),
                if (_completed) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colors.expiredBg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '已完成',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: colors.expiredFg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (block.body.isNotEmpty) ...[
              const SizedBox(height: 20),
              SelectionArea(
                child: Text(
                  block.body,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.7,
                    color: colors.body,
                  ),
                ),
              ),
            ],
            if (block.source.isNotEmpty) ...[
              const SizedBox(height: 18),
              SelectionArea(child: _SourceLine(source: block.source)),
            ],
            if (block.hasLink) ...[
              for (final link in block.links) ...[
                const SizedBox(height: 2),
                _LinkRow(link: link),
              ],
            ],
            if (block.images.isNotEmpty) ...[
              const SizedBox(height: 14),
              BlockImages(
                api: widget.api,
                names: block.images,
                singleImageMaxHeight: MediaQuery.sizeOf(context).height * 0.55,
                onTap: (i) =>
                    showBlockImagePreview(context, widget.api, block.images, i),
              ),
            ],
            const SizedBox(height: 24),
            _TimeBlock(
              times: block.times,
              nowSec: nowSec,
              baseNowSec: widget.nowSec,
              openedAtMs: _openedAtMs,
              reminders: reminderStore.remindersOf(block.id),
              pinned: _pinned,
              readOnly: widget.readOnly,
              onRemind: _openReminder,
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: widget.readOnly
              ? _readOnlyBar(colors)
              : Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _toggling ? null : _toggleCompleted,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _completed
                              ? colors.title
                              : colors.ongoingFg,
                          side: BorderSide(
                            color: _completed
                                ? colors.divider
                                : colors.ongoingFg,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _toggling
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: _completed
                                      ? colors.title
                                      : colors.ongoingFg,
                                ),
                              )
                            : Text(
                                _completed ? '标记为未完成' : '标记为完成',
                                style: const TextStyle(fontSize: 16),
                              ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _editing ? null : _edit,
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.primaryButton,
                          foregroundColor: colors.primaryButtonFg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _editing
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colors.primaryButtonFg,
                                ),
                              )
                            : const Text('编辑', style: TextStyle(fontSize: 16)),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _SourceLine extends StatelessWidget {
  const _SourceLine({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '出处 ',
            style: TextStyle(fontSize: 13, color: colors.meta),
          ),
          TextSpan(
            text: source,
            style: TextStyle(fontSize: 15, height: 1.5, color: colors.body),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.link});

  final BlockLink link;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: () => openLink(context, link.url),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            Icon(Icons.link_rounded, size: 14, color: colors.meta),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: link.label,
                      style: TextStyle(fontSize: 14, color: colors.title),
                    ),
                    const TextSpan(text: '  '),
                    TextSpan(
                      text: link.url,
                      style: TextStyle(
                        fontSize: 14,
                        color: primary,
                        decoration: TextDecoration.underline,
                        decorationColor: primary,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right, size: 18, color: colors.meta),
          ],
        ),
      ),
    );
  }
}

// 时间说明 + 时间：全部时间按顺序展开；已结束/已截止的置灰
class _TimeBlock extends StatelessWidget {
  const _TimeBlock({
    required this.times,
    required this.nowSec,
    required this.baseNowSec,
    required this.openedAtMs,
    required this.reminders,
    required this.pinned,
    required this.readOnly,
    required this.onRemind,
  });

  final List<BlockTime> times;
  final int nowSec;
  final int baseNowSec;
  final int openedAtMs;
  final Map<int, List<int>> reminders;
  final bool pinned;
  final bool readOnly;
  final ValueChanged<BlockTime> onRemind;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    var activeIndex = times.length - 1;
    for (var i = 0; i < times.length; i++) {
      if (times[i].phaseAt(nowSec) != BlockPhase.expired) {
        activeIndex = i;
        break;
      }
    }

    final children = <Widget>[];
    for (var i = 0; i < times.length; i++) {
      final t = times[i];
      final expired = t.phaseAt(nowSec) == BlockPhase.expired;
      final leads = reminders[t.start] ?? const <int>[];
      final notice = leads.isEmpty ? null : reminderNoticeText(t, leads);
      final showNotice = !readOnly && notice != null;
      final showCountdown =
          !readOnly &&
          !expired &&
          (leads.isNotEmpty || (pinned && i == activeIndex));
      final showButton = !readOnly && leads.isEmpty && !expired;

      if (i > 0) children.add(const SizedBox(height: 14));
      children.add(
        Text(
          t.label,
          style: TextStyle(
            fontSize: 13,
            color: expired ? colors.expiredFg : colors.meta,
          ),
        ),
      );
      children.add(const SizedBox(height: 4));
      children.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                formatPreviewTimeOf(t, nowSec),
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  fontWeight: FontWeight.w500,
                  color: expired ? colors.expiredFg : colors.title,
                ),
              ),
            ),
            if (showButton)
              TextButton(
                onPressed: () => onRemind(t),
                style: TextButton.styleFrom(
                  foregroundColor: primary,
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text(
                  '提醒',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ),
          ],
        ),
      );

      if (showCountdown) {
        children.add(const SizedBox(height: 4));
        children.add(
          Align(
            alignment: Alignment.centerRight,
            child: _CountdownText(
              start: t.start,
              end: t.end,
              baseNowSec: baseNowSec,
              openedAtMs: openedAtMs,
              color: primary,
            ),
          ),
        );
      }
      if (showNotice) {
        children.add(const SizedBox(height: 4));
        children.add(
          Align(
            alignment: Alignment.centerRight,
            child: InkWell(
              onTap: () => onRemind(t),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  notice,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: expired ? colors.expiredFg : primary,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

// 倒计时自己每秒刷新，只重建这一小段文字，不重建整页
class _CountdownText extends StatefulWidget {
  const _CountdownText({
    required this.start,
    required this.end,
    required this.baseNowSec,
    required this.openedAtMs,
    required this.color,
  });

  final int start;
  final int end;
  final int baseNowSec;
  final int openedAtMs;
  final Color color;

  @override
  State<_CountdownText> createState() => _CountdownTextState();
}

class _CountdownTextState extends State<_CountdownText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int get _nowSec =>
      widget.baseNowSec +
      (DateTime.now().millisecondsSinceEpoch - widget.openedAtMs) ~/ 1000;

  String? _text() {
    final now = _nowSec;
    final isRange = widget.end > widget.start;
    if (isRange) {
      if (now > widget.end) return null;
    } else {
      if (now >= widget.start) return null;
    }
    final ongoing = isRange && now >= widget.start;
    final target = ongoing ? widget.end : widget.start;
    final remain = target - now;
    if (remain <= 0) return null;
    final label = ongoing ? '距离结束' : (isRange ? '距离开始' : '距离截止');
    return '$label ${_formatRemain(remain)}';
  }

  String _formatRemain(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    // 不满一天精确到秒，超过一天精确到分
    if (d > 0) return '$d 天 $h 小时 $m 分';
    if (h > 0) return '$h 小时 $m 分 $s 秒';
    if (m > 0) return '$m 分 $s 秒';
    return '$s 秒';
  }

  @override
  Widget build(BuildContext context) {
    final text = _text();
    if (text == null) return const SizedBox.shrink();
    return Text(
      text,
      textAlign: TextAlign.right,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: widget.color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
