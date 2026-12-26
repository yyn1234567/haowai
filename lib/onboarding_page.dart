import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'api.dart';
import 'groups.dart';
import 'list_page.dart';
import 'theme.dart';
import 'ui.dart';

// 登录引导
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, this.canCancel = false});

  // 从离线设置进来时可以退回主界面
  final bool canCancel;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _page = PageController();
  final _name = TextEditingController();
  final _nickname = TextEditingController();

  bool _busy = false;
  bool _entering = false;
  // 正在执行的动作：create / join / request:群id
  String _action = '';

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
    _name.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    if (_busy) return;
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return _PairDialog();
      },
    );
    if (!mounted || code == null) return;
    setState(() => _busy = true);
    try {
      final raw = await appApi.pairDevice(await accountDevice(), code);
      await _applyLogin(raw, '');
      if (mounted) _enterMain();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(e is ApiException ? e.message : '$e');
    }
  }

  Future<void> _next() async {
    final name = _name.text.trim();
    final nickname = _nickname.text.trim();
    if (name.isEmpty) {
      _snack('请输入真实姓名');
      return;
    }
    if (nickname.isEmpty) {
      _snack('请取一个昵称');
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final device = await accountDevice();
      final raw = await appApi.session(
        name: name,
        nickname: nickname,
        device: device,
      );
      await _applyLogin(raw, nickname);
      await _goSecond();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final code = e.data?['code'];
      if (code == 'pair') {
        await _pair();
      } else if (code == 'device') {
        await _showAccountTaken();
      } else if (code == 'nickname') {
        final old = (e.data?['old_username'] as String?) ?? '';
        await _handleNicknameMismatch(name: name, nickname: nickname, old: old);
      } else if (_isIdentityConflict(e.message)) {
        await _showIdentityConflict(e.message);
      } else {
        _snack(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('$e');
    }
  }

  Future<void> _applyLogin(
    Map<String, dynamic> raw,
    String fallbackName,
  ) async {
    final token = (raw['token'] as String?) ?? '';
    final member = (raw['member'] as Map?) ?? const {};
    if (token.isEmpty) {
      throw ApiException('服务器返回了看不懂的内容');
    }
    final account = Account(
      memberId: (member['id'] as String?) ?? '',
      username: (member['username'] as String?) ?? fallbackName,
      token: token,
    );
    await accountStore.signIn(account);
    await groupStore.applySession(raw);
  }

  Future<void> _goSecond() async {
    if (!mounted) return;
    setState(() => _busy = false);
    FocusManager.instance.primaryFocus?.unfocus();
    await _page.nextPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  // 换设备 / 被顶号：只提示，不允许继续
  Future<void> _showAccountTaken() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('账号已被注册'),
        content: const Text('如果更换设备或者被顶号\n请联系开发者重置'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  // 昵称和之前不同：允许继续，但先确认是否应用新昵称
  Future<void> _handleNicknameMismatch({
    required String name,
    required String nickname,
    required String old,
  }) async {
    final oldName = old.isEmpty ? '（未知）' : old;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设置的昵称与之前不符'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('之前的昵称：$oldName'),
            const SizedBox(height: 10),
            const Text('是否应用新昵称？'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (apply != true || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (old.isEmpty) {
      setState(() => _busy = false);
      _snack('昵称与云端记录不一致，请联系开发者重置');
      return;
    }
    setState(() => _busy = true);
    try {
      final device = await accountDevice();
      // 先用旧昵称登录，再把昵称改成新的
      final raw = await appApi.session(
        name: name,
        nickname: old,
        device: device,
      );
      await _applyLogin(raw, old);
      await accountStore.rename(nickname);
      if (!mounted) return;
      await _goSecond();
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

  bool _isIdentityConflict(String message) =>
      message.contains('平行宇宙') || message.contains('盗号');

  Future<void> _showIdentityConflict(String message) async {
    final lines = message
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final title = lines.isEmpty ? '平行宇宙里发现了另一个你' : lines.first;
    final body = lines.length > 1
        ? lines.sublist(1).join('\n')
        : '盗号了？请联系开发者重置';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _enterMain() {
    if (_entering) return;
    setState(() => _entering = true);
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
    if (_action.isNotEmpty) return;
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
    setState(() => _action = 'create');
    try {
      await groupStore.create(name);
      // 新建完直接显示在新群组那一行
      if (mounted) _snack('群组已创建');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _action = '');
    }
  }

  Future<void> _joinInvited(GroupInfo g) async {
    if (_action.isNotEmpty) return;
    setState(() => _action = 'join:${g.id}');
    try {
      await groupStore.respondInvite(g.id, accept: true);
      _snack('已加入');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _action = '');
    }
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // 登录已经成功时按返回键，直接进主界面，不要退回离线状态的旧首页
    return PopScope(
      canPop: !accountStore.online,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && accountStore.online) _enterMain();
      },
      child: Scaffold(
        body: SafeArea(
          child: PageView(
            controller: _page,
            physics: const NeverScrollableScrollPhysics(),
            children: [_firstPage(colors), _secondPage(colors)],
          ),
        ),
      ),
    );
  }

  Widget _firstPage(AppColors colors) {
    final back = widget.canCancel
        ? IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back),
          )
        : const SizedBox(width: 48);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 48, child: Row(children: [back])),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.gutter,
              AppSpace.m,
              AppSpace.gutter,
              AppSpace.xl,
            ),
            children: [
              Text(
                '你是？',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: colors.title,
                ),
              ),
              const SizedBox(height: AppSpace.xl),
              Text(
                '确认你的身份',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.title,
                ),
              ),
              const SizedBox(height: AppSpace.s),
              TextField(
                controller: _name,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(hintText: '真实姓名'),
              ),
              const SizedBox(height: AppSpace.xl),
              Text(
                '起一个好听的昵称吧！',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.title,
                ),
              ),
              const SizedBox(height: AppSpace.s),
              TextField(
                controller: _nickname,
                maxLength: 12,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _next(),
                decoration: const InputDecoration(
                  hintText: 'Ｏ(≧▽≦)Ｏ ',
                  counterText: '',
                ),
              ),
              const SizedBox(height: AppSpace.xxl),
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
              TextButton(
                onPressed: _busy ? null : _pair,
                child: const Text('配对码登录'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _secondPage(AppColors colors) {
    final groups = groupStore.groups;
    final discover = groupStore.discover;
    final publicGroup = groups.where((g) => g.isPublic).firstOrNull;
    final privateGroups = groups.where((g) => !g.isPublic).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter,
            AppSpace.l,
            AppSpace.gutter,
            0,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '公告接收渠道',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: colors.title,
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.gutter,
                ),
                child: Text(
                  '将加入',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                    color: colors.meta,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              if (publicGroup == null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.gutter,
                    vertical: 8,
                  ),
                  child: Text(
                    '公共群组  —',
                    style: TextStyle(fontSize: 15, color: colors.meta),
                  ),
                )
              else
                _joinedRow(
                  colors,
                  name: publicGroup.name,
                  members: publicGroup.members,
                  owner: false,
                  creator: '',
                ),
              for (final g in privateGroups)
                _joinedRow(
                  colors,
                  name: g.name,
                  members: g.members,
                  owner: g.isOwner,
                  creator: g.creator,
                ),
              const SectionHeader('发现'),
              if (discover.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.gutter,
                    0,
                    AppSpace.gutter,
                    0,
                  ),
                  child: Text(
                    '暂无发现',
                    style: TextStyle(fontSize: 13, color: colors.meta),
                  ),
                ),
              for (final g in discover) _discoverRow(g, colors),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.gutter,
                  AppSpace.m,
                  AppSpace.gutter,
                  0,
                ),
                child: groupStore.canCreate
                    ? OutlinedButton(
                        onPressed: _action.isEmpty ? _createGroup : null,
                        child: _action == 'create'
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('新建群组'),
                      )
                    : const SizedBox.shrink(),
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
            onPressed: _entering ? null : _enterMain,
            style: FilledButton.styleFrom(
              backgroundColor: colors.primaryButton,
              foregroundColor: colors.primaryButtonFg,
              minimumSize: const Size.fromHeight(48),
            ),
            child: _entering
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('进入'),
          ),
        ),
      ],
    );
  }

  // 已经在里面的群：名字 + 人数 + 我创建的
  Widget _joinedRow(
    AppColors colors, {
    required String name,
    required int members,
    required bool owner,
    required String creator,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.gutter,
        vertical: 8,
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, color: colors.title),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$members 人',
            style: TextStyle(fontSize: 13, color: colors.meta),
          ),
          if (owner) ...[
            const SizedBox(width: 8),
            Text('我创建的', style: TextStyle(fontSize: 12, color: colors.meta)),
          ] else if (creator.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '群主 $creator',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colors.meta),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _discoverRow(GroupInfo g, AppColors colors) {
    final busy = _action == 'join:${g.id}';
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
      title: Row(
        children: [
          Flexible(
            child: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          Text(
            '${g.members} 人',
            style: TextStyle(fontSize: 13, color: colors.meta),
          ),
        ],
      ),
      subtitle: Text(
        '群主 ${g.creator}',
        style: TextStyle(fontSize: 12, color: colors.meta),
      ),
      trailing: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : TextButton(
              onPressed: _action.isEmpty ? () => _joinInvited(g) : null,
              child: const Text('加入'),
            ),
    );
  }
}

class _PairDialog extends StatefulWidget {
  @override
  State<_PairDialog> createState() => _PairDialogState();
}

class _PairDialogState extends State<_PairDialog> {
  String code = '';
  @override
  Widget build(BuildContext context) {
    void submit() {
      if (code.length == 8) Navigator.pop(context, code);
    }

    return AlertDialog(
      title: const Text('使用配对码登录'),
      content: TextField(
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 8,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onChanged: (value) => setState(() => code = value),
        onSubmitted: (_) => submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: code.length == 8 ? submit : null,
          child: const Text('登录'),
        ),
      ],
    );
  }
}
