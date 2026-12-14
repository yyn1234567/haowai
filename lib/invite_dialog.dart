import 'package:flutter/material.dart';

import 'api.dart';
import 'groups.dart';
import 'theme.dart';
import 'ui.dart';

Future<void> showGroupInvitePage(
  BuildContext context, {
  required GroupInfo group,
}) {
  return Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => _GroupInvitePage(group: group)));
}

enum _InviteStatus { invited, exists, notFound }

class _InviteRow {
  const _InviteRow({
    required this.key,
    required this.realName,
    this.username = '',
    required this.status,
    this.memberId = '',
  });

  final String key;
  final String realName;
  final String username;
  final _InviteStatus status;
  final String memberId;
}

class _GroupInvitePage extends StatefulWidget {
  const _GroupInvitePage({required this.group});

  final GroupInfo group;

  @override
  State<_GroupInvitePage> createState() => _GroupInvitePageState();
}

class _GroupInvitePageState extends State<_GroupInvitePage> {
  static const _maxNames = 10;

  final List<TextEditingController> _inputs = [TextEditingController()];
  final List<_InviteRow> _rows = [];
  final Set<String> _cancelling = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (final invite in widget.group.invites) {
      if (invite.memberId.isEmpty) continue;
      final key = 'm:${invite.memberId}';
      if (_rows.any((e) => e.key == key)) continue;
      _rows.add(
        _InviteRow(
          key: key,
          realName: invite.realName,
          username: invite.username,
          status: _InviteStatus.invited,
          memberId: invite.memberId,
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final c in _inputs) {
      c.dispose();
    }
    super.dispose();
  }

  String _nameOf(_InviteRow row) {
    final name = row.realName.trim();
    if (name.isNotEmpty) return name;
    final username = row.username.trim();
    if (username.isNotEmpty) return username;
    return '—';
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _addInput() {
    if (_inputs.length >= _maxNames || _busy) return;
    setState(() => _inputs.add(TextEditingController()));
  }

  void _removeInput(int index) {
    if (_inputs.length <= 1 || _busy) return;
    setState(() => _inputs.removeAt(index).dispose());
  }

  void _resetInputs() {
    final extras = _inputs.skip(1).toList(growable: false);
    _inputs.removeRange(1, _inputs.length);
    _inputs.first.clear();
    for (final c in extras) {
      c.dispose();
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final names = <String>[];
    for (final c in _inputs) {
      final name = c.text.trim();
      if (name.isEmpty) continue;
      if (name.runes.length > 20) {
        _snack('姓名最多 20 个字');
        return;
      }
      if (!names.contains(name)) names.add(name);
    }
    if (names.isEmpty) {
      _snack('请输入真实姓名');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _busy = true);
    try {
      final results = await groupStore.inviteNames(widget.group.id, names);
      if (!mounted) return;
      setState(() {
        final fresh = <_InviteRow>[];
        for (final result in results) {
          final realName = result.realName.trim().isNotEmpty
              ? result.realName.trim()
              : result.name.trim();
          if (result.invited) {
            if (result.memberId.isEmpty) continue;
            final key = 'm:${result.memberId}';
            _rows.removeWhere((e) => e.key == key);
            fresh.add(
              _InviteRow(
                key: key,
                realName: realName,
                username: result.username,
                status: _InviteStatus.invited,
                memberId: result.memberId,
              ),
            );
          } else if (result.exists) {
            final key = 'e:${result.memberId}';
            if (_rows.any((e) => e.key == key) ||
                fresh.any((e) => e.key == key)) {
              continue;
            }
            fresh.add(
              _InviteRow(
                key: key,
                realName: realName,
                username: result.username,
                status: _InviteStatus.exists,
                memberId: result.memberId,
              ),
            );
          } else {
            final shownName = result.name.trim().isNotEmpty
                ? result.name.trim()
                : realName;
            final key = 'n:$shownName';
            if (_rows.any((e) => e.key == key) ||
                fresh.any((e) => e.key == key)) {
              continue;
            }
            fresh.add(
              _InviteRow(
                key: key,
                realName: shownName,
                status: _InviteStatus.notFound,
              ),
            );
          }
        }
        _rows.insertAll(0, fresh);
        _resetInputs();
      });
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelInvite(_InviteRow row) async {
    if (_busy || _cancelling.contains(row.memberId)) return;
    setState(() => _cancelling.add(row.memberId));
    try {
      await groupStore.cancelInvite(widget.group.id, row.memberId);
      if (!mounted) return;
      setState(() => _rows.removeWhere((e) => e.key == row.key));
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _cancelling.remove(row.memberId));
    }
  }

  void _dismissRow(_InviteRow row) {
    if (_busy) return;
    setState(() => _rows.removeWhere((e) => e.key == row.key));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final hasPending = _rows.any((r) => r.status == _InviteStatus.invited);
    return Scaffold(
      appBar: AppBar(title: const Text('邀请成员')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter,
            AppSpace.s,
            AppSpace.gutter,
            AppSpace.xxl,
          ),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (!hasPending)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  '暂无进行中的邀请',
                  style: TextStyle(fontSize: 14, color: colors.meta),
                ),
              ),
            for (final row in _rows) _rowWidget(context, row),
            Divider(height: 36, color: colors.divider),
            const AppLabel('真实姓名'),
            for (var i = 0; i < _inputs.length; i++) _inputRow(i),
            if (_inputs.length > 1)
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: 40,
                  height: 44,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 44,
                    ),
                    onPressed: (_busy || _inputs.length >= _maxNames)
                        ? null
                        : _addInput,
                    icon: Icon(Icons.add, size: 20, color: colors.meta),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: colors.primaryButton,
              foregroundColor: colors.primaryButtonFg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _busy
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.primaryButtonFg,
                    ),
                  )
                : const Text('邀请', style: TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );
  }

  Widget _rowWidget(BuildContext context, _InviteRow row) {
    final colors = AppColors.of(context);
    final statusText = switch (row.status) {
      _InviteStatus.invited => '已邀请',
      _InviteStatus.exists => '已存在',
      _InviteStatus.notFound => '未找到',
    };
    final statusColor = switch (row.status) {
      _InviteStatus.invited => colors.ongoingFg,
      _InviteStatus.exists => colors.meta,
      _InviteStatus.notFound => colors.danger,
    };
    final cancelling =
        row.status == _InviteStatus.invited &&
        _cancelling.contains(row.memberId);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _nameOf(row),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, color: colors.title),
            ),
          ),
          const SizedBox(width: 8),
          Text(statusText, style: TextStyle(fontSize: 13, color: statusColor)),
          const SizedBox(width: 4),
          if (row.status == _InviteStatus.invited)
            SizedBox(
              width: 52,
              child: Align(
                alignment: Alignment.centerRight,
                child: cancelling
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton(
                        onPressed: _busy ? null : () => _cancelInvite(row),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('取消'),
                      ),
              ),
            )
          else if (row.status == _InviteStatus.notFound)
            SizedBox(
              width: 52,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy ? null : () => _dismissRow(row),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('确认'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _inputRow(int index) {
    final colors = AppColors.of(context);
    final removable = _inputs.length > 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: TextField(
                controller: _inputs[index],
                enabled: !_busy,
                maxLength: 20,
                textInputAction: TextInputAction.next,
                style: TextStyle(fontSize: 15, color: colors.title),
                decoration: const InputDecoration(counterText: ''),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 40,
            child: IconButton(
              onPressed: removable
                  ? () => _removeInput(index)
                  : (_inputs.length < _maxNames ? _addInput : null),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 40, height: 44),
              icon: Icon(
                removable ? Icons.remove : Icons.add,
                size: 20,
                color: colors.meta,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
