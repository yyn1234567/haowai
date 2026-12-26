import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PathMetric;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account.dart';
import 'api.dart';
import 'app_dialog.dart';
import 'block_images.dart';
import 'board_store.dart';
import 'cloud_page.dart';
import 'cloud_store.dart';
import 'display_settings.dart';
import 'edit_page.dart';
import 'groups.dart';
import 'hidden_page.dart';
import 'hidden_store.dart';
import 'model.dart';
import 'native.dart';
import 'popup_flow.dart';
import 'popup_inbox.dart';
import 'popup_settings.dart';
import 'preview_page.dart';
import 'profile_page.dart';
import 'reminder.dart';
import 'settings_page.dart';
import 'status.dart';
import 'sync_dialog.dart';
import 'sync_engine.dart';
import 'sync_scheduler.dart';
import 'theme.dart';
import 'time_display.dart';
import 'ui.dart';
import 'update_flow.dart';
import 'update_service.dart';

const _completedKey = 'completed_ids_v1';

class ListPage extends StatefulWidget {
  const ListPage({super.key});

  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> with WidgetsBindingObserver {
  late final Api _api = appApi;
  late SharedPreferences _prefs;

  List<Block> _items = const [];
  bool _loading = true;

  // 服务器时间 - 本机时间，用来修正手机时钟
  int _serverOffset = 0;
  int _lastServerNow = 0;

  // 本机版本号
  String _version = '2.3.1';
  String? _skippedVersion;
  bool _checkingUpdate = false;
  bool _booted = false;
  int _reminderRev = 0;

  // 本机“已完成”的公告 id，只存这台手机
  final Set<String> _completed = {};

  final ScrollController _scrollController = ScrollController();

  // 0 = 我的，1 = 云端
  int _tab = 0;

  final ValueNotifier<AppStatus> _status = ValueNotifier(AppStatus.idle);
  Timer? _statusTimer;
  Timer? _clockTimer;
  int _lastTickNow = 0;
  bool _permissionPrompted = false;

  // 本机保存失败提示、日历同步防抖、前台定时同步
  int _lastSaveErrorSeq = 0;
  Timer? _calendarDebounce;
  bool _calendarSyncing = false;
  bool _calendarDirty = false;
  int _lastCalendarError = 0;
  late final _scheduler = SyncScheduler(_runSync);
  bool _creating = false;
  bool _started = false;
  bool _showing = false;
  Future<void> _pending() async {
    if (_showing || !mounted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _showing = true;
    try {
      await PopupFlow(api: _api, device: boardStore.deviceId).showPending(
        context,
        items: popupInbox.loaded ? popupInbox.allItems : null,
      );
    } finally {
      _showing = false;
    }
  }

  Set<String> _desktopItems() => {
    for (final p in popupInbox.allItems)
      if (!p.read && (p.important || popupSettings.showNormal)) 'p:${p.id}',
    for (final m in groupStore.messages)
      if (!m.read) 'm:${m.id}',
    for (final i in groupStore.invites) 'i:${i.groupId}',
    for (final c in syncEngine.cloudItems)
      if (!hiddenStore.contains(c.id)) 'c:${c.id}:${c.changeTime}',
  };
  Future<void> _desktopRefresh(Set<String> previous) async {
    await popupInbox.load(force: true);
    if (!mounted || !_started) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      await _pending();
    } else {
      final count = _desktopItems().difference(previous).length;
      if (count > 0) await Native.notify('号外', '收到 $count 条新消息');
    }
  }

  // 第一次打开 App 的标题引导
  bool _guide =
      !accountStore.guideSeen || const bool.fromEnvironment('FORCE_GUIDE');

  // 标题和 AppBar 各挂一个 key
  final GlobalKey _titleKey = GlobalKey();
  final _homeKey = GlobalKey();
  Rect? _guideTitle;
  bool? _lastPermission;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reminderStore.addListener(_onReminderChanged);
    bodyDisplayController.addListener(_onBodyDisplayChanged);
    boardStore.addListener(_onStoreChanged);
    syncEngine.addListener(_onEngineChanged);
    hiddenStore.addListener(_onHiddenChanged);
    _reminderRev = reminderStore.calendarRevision;
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    _scheduler.setForeground(Platform.isWindows || resumed);
    if (resumed && _booted) {
      unawaited(_recheckPermission());
      unawaited(_scheduler.request(silent: true));
    }
  }

  void _onReminderChanged() {
    if (!mounted) return;
    if (reminderStore.calendarRevision != _reminderRev) {
      _reminderRev = reminderStore.calendarRevision;
      _scheduleCalendarSync();
    }
    setState(() {});
  }

  void _onBodyDisplayChanged() {
    if (mounted) setState(() {});
  }

  void _onHiddenChanged() {
    if (mounted) setState(() {});
  }

  void _onStoreChanged() {
    if (!mounted) return;
    _refreshItems();
    _checkSaveError();
    _scheduleCalendarSync();
    setState(() {});
  }

  void _onEngineChanged() {
    if (!mounted) return;
    if (syncEngine.serverNow > 0 && syncEngine.serverNow != _lastServerNow) {
      _lastServerNow = syncEngine.serverNow;
      final localNow = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      _serverOffset = syncEngine.serverNow - localNow;
    }
    setState(() {});
    if (syncEngine.syncing) return;
    if (syncEngine.error != null) {
      _setStatus(
        isConnectionFailure(syncEngine.error)
            ? AppStatus.offline
            : AppStatus.failed,
        autoClear: false,
      );
      return;
    }
    if (_status.value == AppStatus.connecting ||
        _status.value == AppStatus.failed) {
      _setStatus(AppStatus.synced);
    }
  }

  // 日历同步防抖：批量导入、连续编辑时合并成一次原生调用
  void _scheduleCalendarSync() {
    if (!boardStore.loaded || boardStore.readOnly) return;
    _calendarDebounce?.cancel();
    if (isWindowsClient) {
      unawaited(_syncReminders());
      return;
    }
    _calendarDebounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(_syncReminders());
    });
  }

  Future<void> _syncReminders() async {
    if (!boardStore.loaded || boardStore.readOnly) return;
    if (_calendarSyncing) {
      _calendarDirty = true;
      return;
    }
    // 本地库是完整快照；空列表 + 有提醒时仍保护一下，避免异常数据清空日历
    if (_items.isEmpty && reminderStore.hasReminders) return;
    _calendarSyncing = true;
    try {
      final result = await reminderStore.syncNative(_items, _nowSec);
      if (!result.ok) {
        if (result.code != _lastCalendarError) {
          _lastCalendarError = result.code;
          _showCalendarError(result);
        }
      } else {
        _lastCalendarError = 0;
      }
    } finally {
      _calendarSyncing = false;
      if (mounted && _calendarDirty) {
        _calendarDirty = false;
        _scheduleCalendarSync();
      }
    }
  }

  void _showCalendarError(CalendarSyncResult result) {
    if (!mounted) return;
    // 只有“开过又被关掉”才提示
    if (result.code == -1) _lastPermission = false;
    if (result.code == -1 && !reminderStore.calendarEverGranted) return;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (result.code == -1) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(isWindowsClient ? '通知权限被关闭' : '日历权限被关闭'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '前往开启',
            onPressed: _openCalendarSettings,
          ),
        ),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(result.message),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: '重试', onPressed: _scheduleCalendarSync),
      ),
    );
  }

  Future<void> _openCalendarSettings() async {
    await Native.openCalendarSettings();
  }

  // 启动时检查日历权限：被关掉过才提示，按钮前往系统设置
  Future<void> _checkCalendarPermission(bool granted) async {
    if (granted) {
      await reminderStore.markCalendarGranted();
      return;
    }
    if (!reminderStore.calendarEverGranted) return;
    if (_permissionPrompted || !mounted) return;
    _permissionPrompted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isWindowsClient ? '通知权限已关闭' : '日历权限已关闭'),
          content: isWindowsClient ? null : const Text('公告提醒需要日历权限，请前往设置开启'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('前往'),
            ),
          ],
        ),
      );
      if (go == true) await Native.openCalendarSettings();
    });
  }

  Future<void> _recheckPermission() async {
    if (!mounted) return;
    final granted = await Native.calendarPermission();
    if (!mounted) return;
    final changed = _lastPermission != granted;
    _lastPermission = granted;
    if (granted && (!isWindowsClient || changed)) {
      await reminderStore.markCalendarGranted();
      reminderStore.refresh();
    }
  }

  void _checkSaveError() {
    final seq = boardStore.saveErrorSeq;
    if (seq == _lastSaveErrorSeq) return;
    _lastSaveErrorSeq = seq;
    final message = boardStore.saveError;
    if (message == null || !mounted) return;
    final readOnly = boardStore.readOnly;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            duration: Duration(seconds: readOnly ? 12 : 8),
            action: readOnly
                ? null
                : SnackBarAction(label: '重试', onPressed: _retrySave),
          ),
        );
    });
  }

  Future<void> _retrySave() async {
    try {
      await boardStore.retrySave();
      _snack('已保存');
    } catch (e) {
      _snack('$e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    reminderStore.removeListener(_onReminderChanged);
    bodyDisplayController.removeListener(_onBodyDisplayChanged);
    boardStore.removeListener(_onStoreChanged);
    syncEngine.removeListener(_onEngineChanged);
    hiddenStore.removeListener(_onHiddenChanged);
    _statusTimer?.cancel();
    _clockTimer?.cancel();
    _calendarDebounce?.cancel();
    _scheduler.dispose();
    _scrollController.dispose();
    _status.dispose();
    super.dispose();
  }

  int get _nowSec =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 + _serverOffset;

  Future<void> _boot() async {
    _prefs = await SharedPreferences.getInstance();

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) _version = info.version;
    } catch (_) {}

    unawaited(UpdateService.cleanupCache());

    _loadCompleted();
    if (!boardStore.loaded) await boardStore.load();
    if (!cloudStore.loaded) await cloudStore.load();
    final calendarGranted = await Native.calendarPermission();
    _lastPermission = calendarGranted;
    if (calendarGranted) await reminderStore.markCalendarGranted();
    _reminderRev = reminderStore.calendarRevision;
    _refreshItems();
    if (!mounted) return;
    setState(() => _loading = false);
    _checkSaveError();
    _scheduleCalendarSync();

    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final now = _nowSec;
      final prev = _lastTickNow;
      _lastTickNow = now;
      if (prev == 0) return;
      // 只有跨越“即将开始/正在进行/已结束”边界或切换了当前时间才重绘
      for (final b in _items) {
        if (b.phaseAt(now) != b.phaseAt(prev) ||
            !b.activeTimeAt(now).sameAs(b.activeTimeAt(prev))) {
          setState(() {});
          break;
        }
      }
    });

    _booted = true;
    _lastTickNow = _nowSec;
    if (!accountStore.online) {
      _setStatus(AppStatus.offline, autoClear: false);
      unawaited(_checkCalendarPermission(calendarGranted));
      return;
    }
    final binding = _bindDevice();
    // 第一次同步显示「同步中」
    await _sync();
    final valid = await binding;
    if (!mounted || !valid) return;
    unawaited(_checkCalendarPermission(calendarGranted));
    await popupInbox.load();
    if (!mounted) return;
    await _pending();
    _started = true;
    await _checkUpdate();
  }

  void _showApprovedToasts() {
    final message = groupStore.takeApprovalMessage();
    if (message != null) _snack(message);
  }

  void _refreshItems() {
    _items = boardStore.blocks;
    if (boardStore.readOnly) return;
    final ids = boardStore.ids;
    _pruneCompleted(ids);
    unawaited(reminderStore.prune(ids));
  }

  // ---------- 已完成（只存本机） ----------

  void _loadCompleted() {
    try {
      final list = _prefs.getStringList(_completedKey);
      if (list != null) _completed.addAll(list);
    } catch (_) {}
  }

  Future<void> _saveCompleted() async {
    try {
      await _prefs.setStringList(_completedKey, _completed.toList());
    } catch (_) {}
  }

  void _pruneCompleted(Set<String> ids) {
    final before = _completed.length;
    _completed.removeWhere((id) => !ids.contains(id));
    if (_completed.length != before) unawaited(_saveCompleted());
  }

  Future<void> _setCompleted(String id, bool completed) async {
    if (completed) {
      _completed.add(id);
      unawaited(HapticFeedback.lightImpact());
    } else {
      _completed.remove(id);
    }
    if (mounted) setState(() {});
    await _saveCompleted();
  }

  // ---------- 状态栏 ----------

  void _setStatus(AppStatus s, {bool autoClear = true}) {
    if (!mounted) return;
    _statusTimer?.cancel();
    _status.value = s;
    if (autoClear && (s == AppStatus.synced || s == AppStatus.checking)) {
      _statusTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && _status.value == s) _status.value = AppStatus.idle;
      });
    }
  }

  // ---------- 同步 ----------

  // 后台定时同步用 silent：只在失败时亮状态条，成功就安静地收尾
  Future<void> _sync() => _scheduler.request();

  Future<bool> _runSync(bool silent) async {
    if (!mounted) return false;
    if (!accountStore.online) {
      _setStatus(AppStatus.offline, autoClear: false);
      return true;
    }
    final before = Platform.isWindows && _started ? _desktopItems() : null;
    final was = _status.value;
    if (!silent) _setStatus(AppStatus.connecting, autoClear: false);
    await syncEngine.sync();
    if (!mounted) return false;
    if (syncEngine.error == null) {
      final visibleBefore = groupStore.visibleIds.toSet();
      await groupStore.load(force: true, maxAge: const Duration(seconds: 30));
      if (!mounted) return false;
      if (!setEquals(visibleBefore, groupStore.visibleIds.toSet())) {
        await syncEngine.sync();
        if (!mounted) return false;
      }
    }
    _showApprovedToasts();
    _scheduleCalendarSync();
    unawaited(popupReads.flush(_api, boardStore.deviceId));
    if (before != null) {
      unawaited(_desktopRefresh(before));
    } else {
      unawaited(popupInbox.load(force: true));
    }
    setState(() {});
    if (syncEngine.error != null) {
      _setStatus(
        isConnectionFailure(syncEngine.error)
            ? AppStatus.offline
            : AppStatus.failed,
        autoClear: false,
      );
      return false;
    }
    if (silent) {
      if (was == AppStatus.connecting ||
          was == AppStatus.offline ||
          was == AppStatus.failed) {
        _setStatus(AppStatus.synced);
      }
      return true;
    }
    _setStatus(AppStatus.synced);
    return true;
  }

  // 失败状态可点开看原因并重试，不自动消失
  Future<void> _showSyncError() async {
    final reason = syncEngine.error ?? '连接失败';
    final action = await showAppChoiceDialog<String>(
      context: context,
      title: '同步失败',
      message: reason,
      choices: const <AppChoice<String>>[],
      actions: const [AppDialogAction(label: '重试', value: 'retry')],
      cancelLabel: '关闭',
    );
    if (action == 'retry' && mounted) await _sync();
  }

  // 检查更新。manual=true 时给反馈
  Future<void> _checkUpdate({bool manual = false}) async {
    if (_checkingUpdate || !_booted) return;
    if (!accountStore.online) {
      if (manual) _snack('当前是离线状态');
      return;
    }
    _checkingUpdate = true;
    if (manual) _setStatus(AppStatus.checking);
    try {
      final info = await UpdateService(_api).latest();
      if (!mounted) return;
      if (info == null) {
        if (manual) _snack('未查询到最新版本');
        return;
      }
      if (compareVersions(info.version, _version) <= 0) {
        if (manual) _snack('已经是最新版本');
        return;
      }
      if (!manual && _skippedVersion == info.version) return;
      if (!manual && !(ModalRoute.of(context)?.isCurrent ?? true)) return;

      final flow = UpdateFlow(
        service: UpdateService(_api),
        currentVersion: _version,
        setStatus: _setStatus,
      );
      final later = await flow.prompt(context, info);
      if (later) _skippedVersion = info.version;
    } on ApiException catch (e) {
      if (manual && mounted) _snack('检查更新失败：${e.message}');
    } catch (e) {
      if (manual && mounted) _snack('检查更新失败：$e');
    } finally {
      _checkingUpdate = false;
    }
  }

  Future<void> _openEditor([Block? block]) async {
    if (_creating) return;
    _creating = true;
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => EditPage(api: _api, block: block),
        ),
      );
      if (changed == true && mounted) {
        // 新建的本地公告不上云；只有改到已同步公告时才尽快推上去
        if (block != null) unawaited(_scheduler.request(afterWrite: true));
      }
    } finally {
      _creating = false;
    }
  }

  Future<void> _openPreview(Block block) async {
    final entry = boardStore.entryOf(block.id);
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          api: _api,
          block: block,
          nowSec: _nowSec,
          completed: _completed.contains(block.id),
          onToggleCompleted: (v) => _setCompleted(block.id, v),
          onOpenSyncScope: entry == null
              ? null
              : () => _openSyncScope(block.id),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (changed == true) unawaited(_scheduler.request(afterWrite: true));
  }

  Future<void> _openSyncScope(String id) async {
    final groups = groupStore.visibleGroups;
    if (groups.isEmpty) {
      _snack('还没有加入群组');
      return;
    }
    final current = syncEngine.syncGroupsOf(id);
    // 只看这台设备当前认识的群：换设备/群列表没刷新时，不把看不见的绑定一起删掉
    final valid = {for (final g in groups) g.id};
    final visibleCurrent = current.where(valid.contains).toSet();
    final uploaded = visibleCurrent.isNotEmpty;
    final picked = await showSyncScopeDialog(
      context,
      title: uploaded ? '同步范围' : '同步公告',
      groups: groups,
      selected: uploaded ? visibleCurrent : syncScopePrefs.defaults(groups),
      initial: uploaded ? visibleCurrent : null,
      confirmLabel: uploaded ? '更新' : '同步',
    );
    if (picked == null || !mounted) return;
    if (uploaded && setEquals(picked, visibleCurrent)) return;
    _setStatus(AppStatus.connecting, autoClear: false);
    try {
      await syncEngine.setSyncGroups(id, picked);
      await syncScopePrefs.save(picked);
      if (!mounted) return;
      _setStatus(AppStatus.synced);
      _snack(picked.isEmpty ? '已仅存本地' : (uploaded ? '同步范围已更新' : '已同步'));
    } on ApiException catch (e) {
      if (mounted) _setStatus(AppStatus.idle);
      _snack(e.message);
    } catch (e) {
      if (mounted) _setStatus(AppStatus.idle);
      _snack('$e');
    }
  }

  Future<bool> _bindDevice() async {
    final previous = accountStore.account;
    if (!accountStore.online) return false;
    final device = await accountDevice();
    try {
      await _api.bindDevice(device);
    } on ApiException catch (e) {
      if (mounted &&
          previous == accountStore.account &&
          e.status == 401 &&
          e.message == '请重新登录') {
        await accountStore.enterOffline();
        groupStore.reset();
        await popupInbox.load();
        if (mounted) {
          _setStatus(AppStatus.offline, autoClear: false);
          setState(() => _tab = 0);
          _snack(e.message);
        }
        return false;
      }
      if (mounted && !isConnectionFailure(e.message)) _snack(e.message);
    } catch (_) {}
    return accountStore.online;
  }

  Future<void> _dismissGuide() async {
    if (!_guide) return;
    setState(() => _guide = false);
    await accountStore.markGuideSeen();
  }

  Future<void> _openTitle() async {
    if (_guide) {
      setState(() => _guide = false);
      await accountStore.markGuideSeen();
    }
    if (!mounted) return;
    if (accountStore.offline) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SettingsPage(
            api: _api,
            currentVersion: _version,
            onCheckUpdate: () => _checkUpdate(manual: true),
            showJoinEntry: true,
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ProfilePage(
            api: _api,
            currentVersion: _version,
            onCheckUpdate: () => _checkUpdate(manual: true),
          ),
        ),
      );
    }
    if (!mounted) return;
    _showApprovedToasts();
    setState(() {});
  }

  // 显示顺序 = 按时间排的正常 + 已完成 + 已过期；置顶的在组内置顶
  List<Block> _displayList(int now) => orderForDisplay(
    _items,
    now,
    completed: _completed,
    pinned: reminderStore.pinned,
  );

  // ---------- 云端页操作 ----------

  Future<void> _receive(CloudItem item) async {
    final targets = groupStore.groups
        .where((g) => !g.isPublic && !item.groupIds.contains(g.id))
        .toList();
    if (targets.isNotEmpty) {
      final choice = await showTransferDialog(context, targets: targets);
      if (!mounted || choice == null) return;
      if (choice == transferLocalValue) {
        await syncEngine.adopt(item.id);
        return;
      }
      await syncEngine.adoptTransfer(item, choice);
      return;
    }
    await syncEngine.adopt(item.id);
  }

  // 云端公告在线编辑
  Future<void> _editCloudItem(CloudItem item) async {
    final block = item.block;
    if (block == null) {
      _snack('这条公告已被删除');
      return;
    }
    final groupId = item.entry.groupId;
    final entry = boardStore.entryOf(block.id);
    final known = entry?.versionFor(groupId) ?? 0;
    var version = item.entry.version;
    if (known > version) version = known;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditPage(
          api: _api,
          block: block,
          cloud: CloudEditTarget(
            remoteId: item.entry.id,
            groupId: groupId,
            version: version,
          ),
        ),
      ),
    );
    if (changed == true && mounted) setState(() {});
  }

  Future<void> _openCloudPreview(CloudItem item) async {
    final block = item.block ?? item.local;
    if (block == null) return;
    final hidden = hiddenStore.contains(item.id);
    final actions = <PreviewAction>[
      PreviewAction(
        label: hidden ? '取消隐藏' : '隐藏',
        onPressed: () async {
          if (hidden) {
            await hiddenStore.unhide(item.id);
          } else {
            await hiddenStore.hide(item.id);
          }
        },
      ),
    ];
    switch (item.tag) {
      case CloudTag.added:
        actions.add(
          PreviewAction(label: '接收', onPressed: () => _receive(item)),
        );
      case CloudTag.modified:
        actions.add(
          PreviewAction(
            label: '另存为新公告',
            onPressed: () => syncEngine.adoptKeepMine(item.id),
          ),
        );
        actions.add(
          PreviewAction(
            label: '覆盖',
            onPressed: () => syncEngine.adopt(item.id),
          ),
        );
      case CloudTag.conflict:
        actions.add(
          PreviewAction(
            label: '存为两份',
            onPressed: () => syncEngine.splitApart(item.id),
          ),
        );
        actions.add(
          PreviewAction(
            label: '使用云端',
            onPressed: () => syncEngine.useCloud(item.id),
          ),
        );
      case CloudTag.removed:
        actions.add(
          PreviewAction(
            label: '保留本地',
            onPressed: () => syncEngine.keepLocal(item.id),
          ),
        );
        actions.add(
          PreviewAction(
            label: '删除本地',
            onPressed: () => syncEngine.removeLocal(item.id),
          ),
        );
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          api: _api,
          block: block,
          nowSec: _nowSec,
          readOnly: true,
          actions: actions,
          onEdit: item.tag == CloudTag.removed
              ? null
              : () => _editCloudItem(item),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _openHidden() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => HiddenPage(onOpen: _openCloudPreview)),
    );
    if (mounted) setState(() {});
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    final online = accountStore.online;
    final cloudItems = syncEngine.cloudItems;
    final tab = online ? _tab : 0;
    final wide =
        Platform.isWindows && online && MediaQuery.sizeOf(context).width >= 900;
    final cloud = online
        ? _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : CloudPage(
                  items: cloudItems,
                  nowSec: _nowSec,
                  onRefresh: () => _sync(),
                  onOpen: _openCloudPreview,
                  hiddenIds: hiddenStore.ids,
                  groupNameOf: groupStore.nameOf,
                  conflicts: boardStore.conflicts,
                  onClearConflicts: () => boardStore.clearConflicts(),
                )
        : const SizedBox.shrink();
    final home = Stack(
      key: _homeKey,
      children: [
        Scaffold(
          appBar: AppBar(
            titleSpacing: AppSpace.gutter,
            title: GestureDetector(
              onTap: _openTitle,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '号外',
                  key: _titleKey,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            actions: [
              if (Platform.isWindows && online)
                IconButton(
                  tooltip: '同步 (F5)',
                  onPressed: _sync,
                  icon: const Icon(Icons.refresh),
                ),
              ValueListenableBuilder<AppStatus>(
                valueListenable: _status,
                builder: (_, status, _) => _StatusBadge(
                  status: status,
                  onTap: status == AppStatus.failed ? _showSyncError : null,
                ),
              ),
              const SizedBox(width: AppSpace.m),
            ],
            bottom: online && !wide
                ? _HomeTabs(
                    tab: tab,
                    cloudCount: cloudItems
                        .where((e) => !hiddenStore.contains(e.id))
                        .length,
                    onChanged: (i) => setState(() => _tab = i),
                  )
                : null,
          ),
          body: wide
              ? Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          ListTile(
                            title: const Text('我的'),
                            trailing: IconButton(
                              tooltip: '新建 (Ctrl+N)',
                              onPressed: () => _openEditor(),
                              icon: const Icon(Icons.add),
                            ),
                          ),
                          Expanded(child: _buildMine()),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: Column(
                        children: [
                          ListTile(
                            title: Text(
                              '云端  ${cloudItems.where((e) => !hiddenStore.contains(e.id)).length}',
                            ),
                            trailing: IconButton(
                              tooltip: '隐藏',
                              onPressed: _openHidden,
                              icon: const Icon(Icons.visibility_off_outlined),
                            ),
                          ),
                          Expanded(
                            child: PrimaryScrollController.none(child: cloud),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : IndexedStack(
                  index: tab,
                  children: [
                    _buildMine(),
                    if (online) cloud else const SizedBox.shrink(),
                  ],
                ),
          floatingActionButton: wide
              ? null
              : tab == 0
              ? Padding(
                  padding: const EdgeInsets.only(right: 6, bottom: 8),
                  child: FloatingActionButton(
                    onPressed: () {
                      unawaited(HapticFeedback.lightImpact());
                      _openEditor();
                    },
                    shape: const CircleBorder(),
                    child: const Icon(Icons.add, size: 30),
                  ),
                )
              : Padding(
                  // 使用低对比度的背景色
                  padding: const EdgeInsets.only(right: 6, bottom: 8),
                  child: FloatingActionButton(
                    onPressed: () {
                      unawaited(HapticFeedback.lightImpact());
                      _openHidden();
                    },
                    backgroundColor: AppColors.of(context).imagePlaceholder,
                    foregroundColor: AppColors.of(context).meta,
                    elevation: 0,
                    shape: const CircleBorder(),
                    child: const Text(
                      '隐',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
        ),
        if (_guide) _buildGuide(context),
      ],
    );
    if (!Platform.isWindows) return home;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _openEditor(),
        if (online) const SingleActivator(LogicalKeyboardKey.f5): _sync,
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _openTitle,
      },
      child: Focus(autofocus: true, child: home),
    );
  }

  // 第一次打开 App 的标题引导
  Widget _buildGuide(BuildContext context) {
    final colors = AppColors.of(context);
    final media = MediaQuery.of(context);
    final titleRect =
        _guideTitle ??
        Rect.fromLTWH(
          media.padding.left + 20,
          media.padding.top + 14,
          60,
          kToolbarHeight - 28,
        );
    final labelLeft = math.min(
      media.size.width - 150,
      math.max(titleRect.right + 84, media.size.width * 0.3),
    );
    final labelTop = titleRect.bottom + 42;
    final blurTop = titleRect.bottom + 10;
    final start = Offset(labelLeft - 10, labelTop + 9);
    final end = Offset(titleRect.right + 4, titleRect.bottom - 4);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_guide) return;
      final title = _titleKey.currentContext?.findRenderObject();
      final home = _homeKey.currentContext?.findRenderObject();
      if (title is! RenderBox || !title.hasSize || home is! RenderBox) return;
      final rect =
          title.localToGlobal(Offset.zero, ancestor: home) & title.size;
      if (rect != _guideTitle) setState(() => _guideTitle = rect);
    });
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: blurTop,
            bottom: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissGuide,
              child: ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.18),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: blurTop,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissGuide,
              child: const ColoredBox(color: Colors.transparent),
            ),
          ),
          Positioned.fromRect(
            rect: titleRect.inflate(10),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openTitle,
              child: const ColoredBox(color: Colors.transparent),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _GuideArrowPainter(
                  start: start,
                  end: end,
                  color: colors.primaryButton,
                ),
              ),
            ),
          ),
          Positioned(
            left: start.dx + 4,
            top: start.dy - 9,
            child: IgnorePointer(
              child: Text(
                '从此打开设置哦',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.primaryButton,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMine() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_items.isEmpty) {
      final colors = AppColors.of(context);
      return RefreshIndicator(
        onRefresh: () => _sync(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(top: 140),
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.campaign_outlined,
                    size: 40,
                    color: colors.meta.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: AppSpace.m),
                  Text(
                    '还没有公告',
                    style: TextStyle(fontSize: 15, color: colors.meta),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final now = _nowSec;
    final display = _displayList(now);
    final showStatus = syncEngine.synced || !accountStore.online;
    final notices = showStatus ? syncEngine.noticeIds : const <String>{};
    return RefreshIndicator(
      onRefresh: () => _sync(),
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: display.length,
        itemBuilder: (context, i) {
          final b = display[i];
          return GestureDetector(
            key: ValueKey(b.id),
            onSecondaryTapUp: !Platform.isWindows
                ? null
                : (details) async {
                    final point = details.globalPosition;
                    final overlay =
                        Overlay.of(context).context.findRenderObject()
                            as RenderBox;
                    final action = await showMenu<String>(
                      context: context,
                      position: RelativeRect.fromRect(
                        overlay.globalToLocal(point) & Size.zero,
                        Offset.zero & overlay.size,
                      ),
                      items: const [
                        PopupMenuItem(value: 'open', child: Text('查看')),
                        PopupMenuItem(value: 'copy', child: Text('复制正文')),
                      ],
                    );
                    if (!mounted) return;
                    if (action == 'open') await _openPreview(b);
                    if (action == 'copy') {
                      await Clipboard.setData(ClipboardData(text: b.body));
                    }
                  },
            child: _BlockItem(
              block: b,
              phase: b.phaseAt(now),
              completed: _completed.contains(b.id),
              pinned: reminderStore.isPinned(b.id),
              uploaded: boardStore.entryOf(b.id)?.uploaded ?? false,
              showStatus: showStatus,
              changed: notices.contains(b.id),
              nowSec: now,
              api: _api,
              last: i == display.length - 1,
              onTap: () => _openPreview(b),
            ),
          );
        },
      ),
    );
  }
}

// 顶部“我的 / 云端”切换；云端还有公告没处理时在右侧显示数字
class _HomeTabs extends StatelessWidget implements PreferredSizeWidget {
  const _HomeTabs({
    required this.tab,
    required this.cloudCount,
    required this.onChanged,
  });

  final int tab;
  final int cloudCount;
  final ValueChanged<int> onChanged;

  @override
  Size get preferredSize => const Size.fromHeight(46);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.gutter,
        0,
        AppSpace.gutter,
        10,
      ),
      child: Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.imagePlaceholder,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            _segment(context, '我的', 0, null),
            _segment(context, '云端', 1, cloudCount),
          ],
        ),
      ),
    );
  }

  Widget _segment(BuildContext context, String label, int index, int? count) {
    final colors = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final selected = tab == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: selected ? scheme.surface : null,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? colors.title : colors.meta,
                  ),
                ),
                if (count != null && count > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// 右上角状态栏：状态变化时淡入淡出，宽度平滑收缩，到时间后渐进消失
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, this.onTap});

  final AppStatus status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = status.label;
    final color = statusColor(status, context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 420),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.centerRight,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) => SizeTransition(
        sizeFactor: animation,
        axis: Axis.horizontal,
        alignment: Alignment.centerLeft,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: label == null
          ? const SizedBox.shrink(key: ValueKey('idle'))
          : GestureDetector(
              key: ValueKey(label),
              onTap: onTap,
              behavior: HitTestBehavior.opaque,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40, maxWidth: 120),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (status == AppStatus.connecting)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: color,
                          ),
                        )
                      else
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: color),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({
    required this.phase,
    required this.label,
    this.gray = false,
    this.green = false,
  });

  final BlockPhase phase;
  final String label;
  final bool gray;
  final bool green;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final (bg, fg) = green
        ? (colors.ongoingBg, colors.ongoingFg)
        : gray
        ? (colors.expiredBg, colors.expiredFg)
        : switch (phase) {
            BlockPhase.ongoing => (colors.ongoingBg, colors.ongoingFg),
            BlockPhase.soon => (colors.soonBg, colors.soonFg),
            BlockPhase.expired => (colors.expiredBg, colors.expiredFg),
            BlockPhase.normal => (colors.expiredBg, colors.expiredFg),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: fg,
        ),
      ),
    );
  }
}

enum _SyncIconKind { changed, uploaded, local }

class _SyncStatusIcon extends StatelessWidget {
  const _SyncStatusIcon({required this.kind, required this.color});

  final _SyncIconKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = switch (kind) {
      _SyncIconKind.changed => Icons.circle_outlined,
      _SyncIconKind.uploaded => Icons.check_rounded,
      _SyncIconKind.local => Icons.cloud_off_outlined,
    };
    return TweenAnimationBuilder<double>(
      key: ValueKey(kind),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      builder: (context, value, child) => Opacity(opacity: value, child: child),
      child: Icon(icon, size: 13, color: color),
    );
  }
}

class _BlockItem extends StatelessWidget {
  const _BlockItem({
    required this.block,
    required this.phase,
    required this.completed,
    required this.pinned,
    required this.uploaded,
    required this.showStatus,
    required this.changed,
    required this.nowSec,
    required this.api,
    required this.last,
    required this.onTap,
  });

  final Block block;
  final BlockPhase phase;
  final bool completed;
  final bool pinned;
  final bool uploaded;
  final bool showStatus;
  final bool changed;
  final int nowSec;
  final Api api;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final expired = phase == BlockPhase.expired;
    final gray = expired || completed;
    final label = completed && !expired
        ? '已完成'
        : block.phaseLabelAt(nowSec, phase);
    final titleColor = gray ? colors.expiredFg : colors.title;
    final bodyColor = gray ? colors.expiredFg : colors.body;
    final metaColor = gray ? colors.expiredFg : colors.meta;
    final timeColor = gray
        ? colors.expiredFg
        : switch (phase) {
            BlockPhase.ongoing => colors.ongoingFg,
            BlockPhase.soon => colors.soonFg,
            BlockPhase.expired => colors.expiredFg,
            BlockPhase.normal => colors.meta,
          };
    final time = block.activeTimeAt(nowSec);
    final showDetails = bodyDisplayController.mode != BodyDisplayMode.hidden;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            block.title,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: titleColor,
                            ),
                          ),
                        ),
                        if (label != null) ...[
                          const SizedBox(width: 8),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: _PhaseChip(
                              phase: phase,
                              label: label,
                              gray: expired,
                              green: completed && !expired,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (block.body.isNotEmpty && showDetails) ...[
                      const SizedBox(height: 6),
                      _BodyPreview(
                        text: block.body,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.6,
                          color: bodyColor,
                        ),
                        mode: bodyDisplayController.mode,
                        lines: bodyDisplayController.lines,
                      ),
                    ],
                    if (showDetails && block.source.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '出处 ',
                              style: TextStyle(fontSize: 12, color: metaColor),
                            ),
                            TextSpan(
                              text: block.source,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.5,
                                color: bodyColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (showDetails && block.hasLink) ...[
                      for (final link in block.links) ...[
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(
                              Icons.link_rounded,
                              size: 13,
                              color: metaColor,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: link.label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: bodyColor,
                                      ),
                                    ),
                                    const TextSpan(text: '  '),
                                    TextSpan(
                                      text: link.url,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: metaColor,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    if (block.attachments.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${block.attachments.length}个附件',
                        style: TextStyle(fontSize: 13, color: colors.meta),
                      ),
                    ],
                    if (showDetails && block.images.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      BlockImages(
                        api: api,
                        names: block.images,
                        dimmed: gray,
                        singleImageMaxHeight: 240,
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${time.label}  ',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: metaColor,
                                  ),
                                ),
                                TextSpan(
                                  text: formatListTime(block, nowSec),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: timeColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (showStatus) ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: _SyncStatusIcon(
                              kind: changed
                                  ? _SyncIconKind.changed
                                  : uploaded
                                  ? _SyncIconKind.uploaded
                                  : _SyncIconKind.local,
                              color: changed
                                  ? colors.soonFg
                                  : uploaded
                                  ? colors.ongoingFg.withValues(alpha: 0.8)
                                  : metaColor,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // 置顶的细条做短、往内缩，避免看成屏幕边缘的滚动条
            if (pinned)
              Positioned(
                left: 8,
                top: 16,
                bottom: 16,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: colors.pinnedBar,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
          ],
        ),
        if (!last) Divider(height: 1, thickness: 1, indent: 20, endIndent: 20),
      ],
    );
  }
}

class _BodyPreview extends StatelessWidget {
  const _BodyPreview({
    required this.text,
    required this.style,
    required this.mode,
    required this.lines,
  });

  final String text;
  final TextStyle style;
  final BodyDisplayMode mode;
  final int lines;

  // 同一段文字、同一宽度和字号只量一次行数；滚动和重建时不再跑 TextPainter
  static final Map<String, int> _lineCache = {};
  static final List<String> _lineCacheOrder = [];

  int _lineCount(
    double width,
    TextStyle style,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final key =
        '${style.fontSize}|${style.fontWeight?.value}|${style.height}|'
        '${style.letterSpacing}|${style.wordSpacing}|${style.fontFamily}|'
        '${width.toStringAsFixed(1)}|${scaler.scale(1).toStringAsFixed(2)}|'
        '${direction.index}|$text';
    final hit = _lineCache[key];
    if (hit != null) return hit;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: width);
    final count = painter.computeLineMetrics().length;
    painter.dispose();
    _lineCache[key] = count;
    _lineCacheOrder.add(key);
    while (_lineCacheOrder.length > 200) {
      _lineCache.remove(_lineCacheOrder.removeAt(0));
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    if (mode == BodyDisplayMode.full) {
      return Text(text, style: style);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = _lineCount(
          constraints.maxWidth,
          style,
          MediaQuery.textScalerOf(context),
          Directionality.of(context),
        );

        final int cap;
        if (mode == BodyDisplayMode.lines) {
          cap = lines;
        } else {
          cap = count <= 10 ? count : 7;
        }
        if (cap <= 0 || count <= cap) {
          return Text(text, style: style);
        }

        final shown = cap + 1;
        final fadeStart = cap / shown;
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [
              Color(0xFFFFFFFF),
              Color(0xFFFFFFFF),
              Color(0x00FFFFFF),
            ],
            stops: [0, fadeStart, 1],
          ).createShader(rect),
          child: Text(
            text,
            style: style,
            maxLines: shown,
            overflow: TextOverflow.clip,
          ),
        );
      },
    );
  }
}

// 引导用的曲虚线
class _GuideArrowPainter extends CustomPainter {
  const _GuideArrowPainter({
    required this.start,
    required this.end,
    required this.color,
  });

  final Offset start;
  final Offset end;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final control = Offset(start.dx - 46, start.dy + 14);
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    PathMetric? last;
    for (final metric in path.computeMetrics()) {
      last = metric;
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 7, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 6;
      }
    }
    final tangent = last?.getTangentForOffset(math.max(0, last.length - 0.1));
    final direction = tangent == null || tangent.vector.distance == 0
        ? -math.pi / 2
        : math.atan2(tangent.vector.dy, tangent.vector.dx);
    for (final sign in const [-1.0, 1.0]) {
      final angle = direction + math.pi + sign * 0.5;
      final wing = end + Offset(math.cos(angle), math.sin(angle)) * 11;
      canvas.drawLine(end, wing, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GuideArrowPainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.color != color;
}
