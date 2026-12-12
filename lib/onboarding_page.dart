import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'api.dart';
import 'board_store.dart';
import 'groups.dart';
import 'list_page.dart';
import 'native.dart';
import 'theme.dart';
import 'ui.dart';

// 首次进入：第 1 页认人，第 2 页选群组。离线模式跳过第 2 页。
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, this.canCancel = false});

  // 从个人中心“登录”进来时可以退回主界面
  final bool canCancel;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _page = PageController();
  final _initials = TextEditingController();
  final _username = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    groupStore.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    groupStore.removeListener(_refresh);
    _page.dispose();
    _initials.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _next() async {
    final initials = _initials.text.trim().toLowerCase();
    final username = _username.text.trim();
    if (!RegExp(r'^[a-z]{1,8}$').hasMatch(initials)) {
      _snack('首字母格式不对');
      return;
    }
    if (username.isEmpty) {
      _snack('用户名不能为空');
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      var device = await Native.deviceId();
      if (device.isEmpty) device = boardStore.deviceId;
      final raw = await appApi.session(
        initials: initials,
        username: username,
        device: device,
      );
      final token = (raw['token'] as String?) ?? '';
      final member = (raw['member'] as Map?) ?? const {};
      if (token.isEmpty) {
        throw ApiException('服务器返回了看不懂的内容');
      }
      final account = Account(
        memberId: (member['id'] as String?) ?? '',
        username: (member['username'] as String?) ?? username,
        initials: (member['initials'] as String?) ?? initials,
        token: token,
      );
      await accountStore.signIn(account);
      groupStore.applyRaw(raw);
      if (!mounted) return;
      setState(() => _busy = false);
      FocusManager.instance.primaryFocus?.unfocus();
      await _page.nextPage(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('$e');
    }
  }

  Future<void> _offline() async {
    await accountStore.enterOffline();
    groupStore.reset();
    if (!mounted) return;
    _enterMain();
  }

  void _enterMain() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const ListPage()),
      (_) => false,
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _createGroup() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建群组'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 20,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await groupStore.create(name);
      if (!mounted) return;
      final g = groupStore.myGroup;
      if (g != null && g.code.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('识别码 ${g.code}'),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      }
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _joinByCode() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('加入群组'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('查找'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.length != 6 || !mounted) return;
    try {
      final g = await groupStore.lookup(code);
      if (!mounted) return;
      if (g.joined) {
        _snack('已经在群里');
        return;
      }
      if (g.pending) {
        _snack('已申请，等待群主同意');
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(g.name),
          content: Text('群主 ${g.creator}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('申请加入'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await groupStore.requestJoin(g.id, code: code);
      _snack('已申请，等待群主同意');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _requestJoin(GroupInfo g) async {
    try {
      await groupStore.requestJoin(g.id);
      _snack('已申请，等待群主同意');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: PageView(
          controller: _page,
          physics: const NeverScrollableScrollPhysics(),
          children: [_firstPage(colors), _secondPage(colors)],
        ),
      ),
    );
  }

  Widget _firstPage(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.canCancel)
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back),
              ),
            )
          else
            const SizedBox(height: 40),
          const Spacer(flex: 2),
          Text(
            '号外',
            style: TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
              color: colors.title,
            ),
          ),
          const SizedBox(height: 52),
          const AppLabel('名字首字母'),
          TextField(
            controller: _initials,
            autocorrect: false,
            textCapitalization: TextCapitalization.none,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
            ],
            decoration: const InputDecoration(border: OutlineInputBorder()),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: AppSpace.l),
          const AppLabel('用户名'),
          TextField(
            controller: _username,
            maxLength: 12,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              counterText: '',
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _next(),
          ),
          const SizedBox(height: AppSpace.xl),
          FilledButton(
            onPressed: _busy ? null : _next,
            style: FilledButton.styleFrom(
              backgroundColor: colors.primaryButton,
              foregroundColor: colors.primaryButtonFg,
              minimumSize: const Size.fromHeight(48),
            ),
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('继续'),
          ),
          const Spacer(flex: 3),
          TextButton(
            onPressed: _busy ? null : _offline,
            style: TextButton.styleFrom(foregroundColor: colors.meta),
            child: const Text('进入离线模式'),
          ),
          const SizedBox(height: AppSpace.m),
        ],
      ),
    );
  }

  Widget _secondPage(AppColors colors) {
    final groups = groupStore.groups;
    final discover = groupStore.discover;
    final pending = groupStore.pending;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter,
            AppSpace.m,
            AppSpace.gutter,
            0,
          ),
          child: Row(
            children: [
              Text(
                '群组',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: colors.title,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              const SectionHeader('将加入的群组'),
              for (final g in groups) _groupRow(g, colors),
              if (pending.isNotEmpty) ...[
                const SectionHeader('申请中'),
                for (final g in pending)
                  ListTile(
                    title: Text(g.name),
                    subtitle: Text('群主 ${g.creator}'),
                    trailing: Text(
                      '待同意',
                      style: TextStyle(fontSize: 12, color: colors.meta),
                    ),
                  ),
              ],
              if (discover.isNotEmpty) ...[
                const SectionHeader('可加入的群组'),
                for (final g in discover)
                  ListTile(
                    title: Text(g.name),
                    subtitle: Text('群主 ${g.creator}'),
                    trailing: g.pending
                        ? Text(
                            '待同意',
                            style: TextStyle(fontSize: 12, color: colors.meta),
                          )
                        : TextButton(
                            onPressed: () => _requestJoin(g),
                            child: const Text('申请'),
                          ),
                  ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.gutter,
                  AppSpace.l,
                  AppSpace.gutter,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: groupStore.canCreate ? _createGroup : null,
                        child: const Text('新建群组'),
                      ),
                    ),
                    const SizedBox(width: AppSpace.m),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _joinByCode,
                        child: const Text('加入群组'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter,
            AppSpace.s,
            AppSpace.gutter,
            AppSpace.m,
          ),
          child: FilledButton(
            onPressed: _enterMain,
            style: FilledButton.styleFrom(
              backgroundColor: colors.primaryButton,
              foregroundColor: colors.primaryButtonFg,
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('进入'),
          ),
        ),
      ],
    );
  }

  Widget _groupRow(GroupInfo g, AppColors colors) {
    return ListTile(
      title: Row(
        children: [
          Flexible(child: Text(g.name)),
          if (g.isOwner) ...[
            const SizedBox(width: 6),
            Text('我创建的', style: TextStyle(fontSize: 11, color: colors.meta)),
          ],
        ],
      ),
      subtitle: g.isPublic
          ? null
          : Text(
              '群主 ${g.creator}',
              style: TextStyle(fontSize: 12, color: colors.meta),
            ),
    );
  }
}
