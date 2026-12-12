import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PathMetric;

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
import 'groups_page.dart';
import 'hidden_store.dart';
import 'image_store.dart';
import 'model.dart';
import 'native.dart';
import 'onboarding_page.dart';
import 'popup_flow.dart';
import 'preview_page.dart';
import 'profile_page.dart';
import 'reminder.dart';
import 'status.dart';
import 'sync_engine.dart';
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

  // 本机版本号
  String _version = '1.6.1';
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

  // 本机保存失败提示、日历同步防抖、图片回收、前台定时同步
  int _lastSaveErrorSeq = 0;
  Timer? _calendarDebounce;
  bool _calendarSyncing = false;
  bool _calendarDirty = false;
  int _lastCalendarError = 0;
  Timer? _sweepTimer;
  Timer? _syncTimer;
  bool _resumed = true;
  int _failStreak = 0;
  DateTime _nextSyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _creating = false;
  bool _guide = !accountStore.guideSeen && accountStore.online;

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
    _resumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      unawaited(_syncReminders());
      unawaited(_sync(silent: true));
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
    // 只读（数据文件异常）时不要按空列表清掉已完成/提醒，否则会二次丢状态。
    if (!boardStore.readOnly) {
      _pruneCompleted();
      reminderStore.prune(boardStore.ids);
    }
    _checkSaveError();
    _scheduleImageSweep();
    _scheduleCalendarSync();
    setState(() {});
  }

  void _onEngineChanged() {
    if (!mounted) return;
    if (syncEngine.serverNow > 0) {
      final localNow = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      _serverOffset = syncEngine.serverNow - localNow;
    }
    setState(() {});
    if (syncEngine.syncing) return;
    if (syncEngine.error != null) {
      _setStatus(AppStatus.failed, autoClear: false);
      return;
    }
    if (_status.value == AppStatus.connecting ||
        _status.value == AppStatus.failed) {
      _setStatus(AppStatus.synced);
    }
  }

  // 日历同步防抖：批量导入、连续编辑时合并成一次原生调用。
  void _scheduleCalendarSync() {
    if (!boardStore.loaded) return;
    _calendarDebounce?.cancel();
    _calendarDebounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(_syncReminders());
    });
  }

  Future<void> _syncReminders() async {
    if (!boardStore.loaded) return;
    if (_calendarSyncing) {
      _calendarDirty = true;
      return;
    }
    // 本地库是完整快照；空列表 + 有提醒时仍保护一下，避免异常数据清空日历。
    if (_items.isEmpty && reminderStore.hasReminders) return;
    _calendarSyncing = true;
    try {
      final result = await reminderStore.syncNative(boardStore.blocks, _nowSec);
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
      if (_calendarDirty) {
        _calendarDirty = false;
        _scheduleCalendarSync();
      }
    }
  }

  void _showCalendarError(CalendarSyncResult result) {
    if (!mounted) return;
    // 只有“开过又被关掉”才提示；从没开过的不打扰。
    if (result.code == -1 && !reminderStore.calendarEverGranted) return;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (result.code == -1) {
      messenger.showSnackBar(
        SnackBar(
          content: const Text('日历权限被关闭'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: '重新开启', onPressed: _reopenCalendar),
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

  // 日历权限被关掉后点“重新开启”：再弹一次系统权限申请。
  Future<void> _reopenCalendar() async {
    final r = await Native.requestCalendarPermission();
    if (!mounted) return;
    if (r == 'granted') {
      await reminderStore.markCalendarGranted();
      reminderStore.refresh();
      _scheduleCalendarSync();
      return;
    }
    _snack('日历权限仍未开启');
  }

  // 只回收没有被任何未删除公告引用的本地图片；24 小时保护编辑中的图。
  void _scheduleImageSweep() {
    _sweepTimer?.cancel();
    _sweepTimer = Timer(const Duration(seconds: 3), () {
      unawaited(_sweepImages());
    });
  }

  Future<void> _sweepImages() async {
    if (!boardStore.loaded) return;
    final referenced = <String>{for (final b in boardStore.blocks) ...b.images};
    await ImageStore.instance.sweep(referenced);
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
    _sweepTimer?.cancel();
    _syncTimer?.cancel();
    _scrollController.dispose();
    _status.dispose();
    super.dispose();
  }

  int get _nowSec =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 + _serverOffset;

  Future<void> _boot() async {
    _prefs = await SharedPreferences.getInstance();
    try {
      await _prefs.remove('server');
    } catch (_) {}

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) _version = info.version;
    } catch (_) {}

    unawaited(UpdateService.cleanupCache());

    _loadCompleted();
    if (!boardStore.loaded) await boardStore.load();
    if (!cloudStore.loaded) await cloudStore.load();
    await reminderStore.attachBlocks(boardStore.blocks);
    if (await Native.calendarPermission()) {
      await reminderStore.markCalendarGranted();
    }
    _reminderRev = reminderStore.calendarRevision;
    _refreshItems();
    if (!boardStore.readOnly) {
      _pruneCompleted();
      reminderStore.prune(boardStore.ids);
    }
    if (!mounted) return;
    setState(() => _loading = false);
    _checkSaveError();
    _scheduleImageSweep();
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
    _startSyncTimer();
    // 老账号升级后补绑当前手机
    unawaited(_bindDevice());
    // 第一次同步显示「同步中」，避免用户不知道数据在更新。
    await _sync();
    if (!mounted) return;
    if (accountStore.online) {
      // 首页弹窗优先于更新提示：管理员发的公告先看，再问要不要更新。
      await PopupFlow(
        api: _api,
        device: boardStore.deviceId,
      ).showPending(context);
      await _checkUpdate();
    }
  }

  // 前台每 4 分钟同步一次；失败按 1/2/4/8/15 分钟退避，退到后台暂停。
  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_resumed || !_booted || _loading) return;
      if (DateTime.now().isBefore(_nextSyncAt)) return;
      unawaited(_sync(silent: true));
    });
  }

  void _refreshItems() {
    _items = boardStore.blocks;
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

  void _pruneCompleted() {
    if (boardStore.readOnly) return;
    final ids = boardStore.ids;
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

  // 后台定时同步用 silent：只在失败时亮状态条，成功就安静地收尾。
  Future<void> _sync({bool silent = false}) async {
    if (!mounted) return;
    if (!accountStore.online) {
      _setStatus(AppStatus.offline);
      return;
    }
    if (!silent) _setStatus(AppStatus.connecting, autoClear: false);
    await syncEngine.sync();
    if (!mounted) return;
    if (syncEngine.serverNow > 0) {
      final localNow = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      _serverOffset = syncEngine.serverNow - localNow;
    }
    _refreshItems();
    if (!boardStore.readOnly) {
      _pruneCompleted();
      reminderStore.prune(boardStore.ids);
    }
    _scheduleCalendarSync();
    unawaited(popupReads.flush(_api, boardStore.deviceId));
    setState(() {});
    if (syncEngine.error != null) {
      _failStreak++;
      final minutes = 1 << (_failStreak - 1).clamp(0, 4);
      _nextSyncAt = DateTime.now().add(
        Duration(minutes: minutes > 15 ? 15 : minutes),
      );
      _setStatus(AppStatus.failed, autoClear: false);
      return;
    }
    _failStreak = 0;
    _nextSyncAt = DateTime.now().add(const Duration(minutes: 4));
    if (silent) {
      if (_status.value == AppStatus.connecting) _setStatus(AppStatus.idle);
      return;
    }
    _setStatus(AppStatus.synced);
  }

  // 失败状态可点开看原因并重试，不自动消失。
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
        // 本地保存已经完成，这里只是尽快把已上传公告的改动推上去
        unawaited(_sync());
      }
    } finally {
      _creating = false;
    }
  }

  Future<void> _openPreview(Block block) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          api: _api,
          block: block,
          nowSec: _nowSec,
          completed: _completed.contains(block.id),
          onToggleCompleted: (v) => _setCompleted(block.id, v),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (changed == true) unawaited(_sync());
  }

  Future<void> _bindDevice() async {
    if (!accountStore.online) return;
    var device = await Native.deviceId();
    if (device.isEmpty) device = boardStore.deviceId;
    try {
      await _api.bindDevice(device);
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } catch (_) {}
  }

  Future<void> _openGroups() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const GroupsPage()));
    if (mounted) setState(() {});
  }

  Future<void> _openProfile() async {
    if (_guide) {
      setState(() => _guide = false);
      await accountStore.markGuideSeen();
    }
    if (!mounted) return;
    if (accountStore.offline) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const OnboardingPage(canCancel: true),
        ),
      );
      if (mounted) setState(() {});
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilePage(
          api: _api,
          currentVersion: _version,
          onCheckUpdate: () => _checkUpdate(manual: true),
        ),
      ),
    );
    if (!mounted) return;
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

  Future<void> _openCloudPreview(CloudItem item) async {
    final block = item.block;
    if (block == null) return;
    final onlyCloud = item.tag == CloudTag.added;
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
          PreviewAction(
            label: '接收',
            onPressed: () => syncEngine.adopt(item.id),
          ),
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
            label: '分开',
            onPressed: () => syncEngine.splitApart(item.id),
          ),
        );
        actions.add(
          PreviewAction(
            label: '用我的',
            onPressed: () async {
              final result = await syncEngine.useMine(item.id);
              if (result.status == UploadStatus.failed) {
                throw ApiException(result.message);
              }
              if (result.status == UploadStatus.serverNewer) {
                throw ApiException('云端又更新了，请重新处理');
              }
            },
          ),
        );
        actions.add(
          PreviewAction(
            label: '用云端',
            onPressed: () => syncEngine.useCloud(item.id),
          ),
        );
      case CloudTag.removed:
        break;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          api: _api,
          block: block,
          nowSec: _nowSec,
          readOnly: true,
          actions: actions,
          onDelete: onlyCloud
              ? () => syncEngine.deleteRemote(item.id)
              : () => syncEngine.deleteCloudOnly(item.id),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _removeCloudLocal(String id) async {
    final ok = await showAppConfirm(
      context,
      title: '删除本机这条？',
      message: '云端已经删除了它，删除后本机也不再保留',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await syncEngine.removeLocal(id);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _keepCloudLocal(String id) async {
    await syncEngine.keepLocal(id);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _clearConflicts() async {
    await boardStore.clearConflicts();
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
    final cloudItems = syncEngine.cloudItems;
    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            titleSpacing: AppSpace.gutter,
            title: GestureDetector(
              onTap: _openProfile,
              behavior: HitTestBehavior.opaque,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '号外',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            actions: [
              IconButton(
                tooltip: '群组',
                onPressed: _openGroups,
                icon: const Icon(Icons.groups_outlined, size: 22),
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
            bottom: _HomeTabs(
              tab: _tab,
              cloudCount: cloudItems.length,
              onChanged: (i) => setState(() => _tab = i),
            ),
          ),
          body: IndexedStack(
            index: _tab,
            children: [
              _buildMine(),
              if (_loading)
                const Center(child: CircularProgressIndicator(strokeWidth: 2))
              else
                CloudPage(
                  items: cloudItems,
                  nowSec: _nowSec,
                  onRefresh: () => _sync(),
                  onOpen: _openCloudPreview,
                  onRemoveLocal: _removeCloudLocal,
                  onKeepLocal: _keepCloudLocal,
                  hiddenIds: hiddenStore.ids,
                  onHide: (id) async {
                    await hiddenStore.hide(id);
                    if (mounted) setState(() {});
                  },
                  onUnhide: (id) async {
                    await hiddenStore.unhide(id);
                    if (mounted) setState(() {});
                  },
                  groupNameOf: groupStore.nameOf,
                  conflicts: boardStore.conflicts,
                  onClearConflicts: _clearConflicts,
                ),
            ],
          ),
          floatingActionButton: _tab == 0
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
              : null,
        ),
        if (_guide) _buildGuide(context),
      ],
    );
  }

  // 第一次登录的引导：背景虚化 + 指向左上角标题的曲虚线
  Widget _buildGuide(BuildContext context) {
    final colors = AppColors.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final width = MediaQuery.sizeOf(context).width;
    final start = Offset(width * 0.62, top + 220);
    final end = Offset(88, top + 46);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openProfile,
        child: Stack(
          children: [
            Positioned.fill(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.08)),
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
              left: start.dx - 8,
              top: start.dy + 16,
              child: IgnorePointer(
                child: Text(
                  '点这里进入个人中心',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.primaryButton,
                  ),
                ),
              ),
            ),
          ],
        ),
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
    return RefreshIndicator(
      onRefresh: () => _sync(),
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: display.length,
        itemBuilder: (context, i) {
          final b = display[i];
          return KeyedSubtree(
            key: ValueKey(b.id),
            child: _BlockItem(
              block: b,
              phase: b.phaseAt(now),
              completed: _completed.contains(b.id),
              pinned: reminderStore.isPinned(b.id),
              uploaded: boardStore.isUploaded(b.id),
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

// 顶部“我的 / 云端”切换；云端还有几条没处理时在右侧显示数字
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

class _BlockItem extends StatelessWidget {
  const _BlockItem({
    required this.block,
    required this.phase,
    required this.completed,
    required this.pinned,
    required this.uploaded,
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
                    if (block.body.isNotEmpty &&
                        bodyDisplayController.mode !=
                            BodyDisplayMode.hidden) ...[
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
                        if (!uploaded) ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.cloud_off_outlined,
                              size: 13,
                              color: metaColor,
                            ),
                          ),
                        ] else ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: colors.ongoingFg.withValues(alpha: 0.8),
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

        // 不超过 8 行完整显示；超过 8 行时折叠到 5 行，第 6 行渐隐
        final int cap;
        if (mode == BodyDisplayMode.lines) {
          cap = lines;
        } else {
          cap = count <= 8 ? count : 5;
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

// 引导用的曲虚线：从屏幕中间指向左上角标题，末端带箭头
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
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(
        start.dx - 90,
        start.dy - 170,
        end.dx + 150,
        end.dy + 180,
        end.dx,
        end.dy,
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    PathMetric? last;
    for (final metric in path.computeMetrics()) {
      last = metric;
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 8, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 6;
      }
    }
    final tangent = last?.getTangentForOffset(last.length);
    final direction = tangent == null || tangent.vector.distance == 0
        ? math.pi / 2
        : math.atan2(tangent.vector.dy, tangent.vector.dx);
    for (final sign in const [-1.0, 1.0]) {
      final angle = direction + math.pi + sign * 0.55;
      final wing = end + Offset(math.cos(angle), math.sin(angle)) * 14;
      canvas.drawLine(end, wing, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GuideArrowPainter oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.color != color;
}
