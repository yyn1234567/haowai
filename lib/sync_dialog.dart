import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'groups.dart';
import 'theme.dart';

// “同步公告 / 修改同步范围”弹窗里记住上次勾选；默认规则：
// 上次勾的 > 第一个加入的私有群 > 没有私有群才勾公共群。
class SyncScopePrefs {
  static const _key = 'sync_scope_last_v1';

  Set<String> _last = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final obj = jsonDecode(raw);
      if (obj is List) {
        _last = obj.whereType<String>().toSet();
      }
    } catch (_) {}
  }

  // 私有在前、公共在最后；同类型按加入时间从早到晚
  List<GroupInfo> ordered(List<GroupInfo> groups) {
    final list = List<GroupInfo>.of(groups);
    list.sort((a, b) {
      if (a.isPublic != b.isPublic) return a.isPublic ? 1 : -1;
      final ja = a.joinedAt > 0 ? a.joinedAt : a.createdAt;
      final jb = b.joinedAt > 0 ? b.joinedAt : b.createdAt;
      final c = ja.compareTo(jb);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
    return list;
  }

  Set<String> defaults(List<GroupInfo> groups) {
    final valid = {for (final g in groups) g.id};
    final remembered = _last.where(valid.contains).toSet();
    if (remembered.isNotEmpty) return remembered;
    final list = ordered(groups);
    for (final g in list) {
      if (!g.isPublic) return {g.id};
    }
    for (final g in list) {
      if (g.isPublic) return {g.id};
    }
    return {};
  }

  Future<void> save(Set<String> ids) async {
    _last = Set<String>.of(ids);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(ids.toList()));
    } catch (_) {}
  }
}

final syncScopePrefs = SyncScopePrefs();

// 多选群组：上云公告 / 修改同步范围共用
Future<Set<String>?> showSyncScopeDialog(
  BuildContext context, {
  required String title,
  required List<GroupInfo> groups,
  required Set<String> selected,
  Set<String>? initial,
  String confirmLabel = '同步',
}) {
  final ordered = syncScopePrefs.ordered(groups);
  final current = Set<String>.of(selected);
  final baseline = initial == null ? null : Set<String>.of(initial);
  final colors = AppColors.of(context);
  return showDialog<Set<String>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final unchanged = baseline != null && setEquals(current, baseline);
        return AlertDialog(
          title: Text(title),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
          contentPadding: const EdgeInsets.fromLTRB(0, 4, 4, 0),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.52,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final g in ordered)
                    Padding(
                      padding: const EdgeInsets.only(
                        left: 20,
                        right: 8,
                        bottom: 6,
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setLocal(() {
                          if (current.contains(g.id)) {
                            current.remove(g.id);
                          } else {
                            current.add(g.id);
                          }
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  g.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: colors.title,
                                  ),
                                ),
                              ),
                              Checkbox(
                                value: current.contains(g.id),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onChanged: (v) => setLocal(() {
                                  if (v == true) {
                                    current.add(g.id);
                                  } else {
                                    current.remove(g.id);
                                  }
                                }),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: unchanged ? null : () => Navigator.pop(ctx, current),
              style: FilledButton.styleFrom(
                backgroundColor: colors.primaryButton,
                foregroundColor: colors.primaryButtonFg,
                disabledBackgroundColor: colors.divider,
                disabledForegroundColor: colors.meta,
              ),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    ),
  );
}

// 接收别人公告后的去向：转到某个自己的群，或者只保存到本地
const transferLocalValue = '@local';

Future<String?> showTransferDialog(
  BuildContext context, {
  required List<GroupInfo> targets,
}) {
  final colors = AppColors.of(context);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('同步至其他群组？'),
      contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.52,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final g in syncScopePrefs.ordered(targets))
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(
                    g.name,
                    style: TextStyle(fontSize: 15, color: colors.title),
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: colors.meta,
                  ),
                  onTap: () => Navigator.pop(ctx, g.id),
                ),
              Divider(height: 16, color: colors.divider),
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                title: Text(
                  '仅保存至本地',
                  style: TextStyle(fontSize: 15, color: colors.title),
                ),
                trailing: Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: colors.meta,
                ),
                onTap: () => Navigator.pop(ctx, transferLocalValue),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}
