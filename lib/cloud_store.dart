import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'model.dart';

// 云端某一条公告在当前镜像里的状态；墓碑（deleted）只留元数据
class CloudEntry {
  const CloudEntry({
    required this.id,
    required this.block,
    required this.version,
    required this.updatedAt,
    required this.updatedBy,
    required this.deleted,
    this.announcementId = '',
    this.groupId = '',
    this.authorId = '',
    this.author = '',
    this.allowOthers = true,
    this.originId = '',
    this.groupName = '',
    this.updatedByName = '',
    this.createdAt = 0,
  });

  final String id;
  final Block? block;
  final int version;
  final int updatedAt;
  final String updatedBy;
  final bool deleted;
  final String announcementId;
  final String groupId;
  final String authorId;
  final String author;
  final bool allowOthers;
  final String originId;
  final String groupName;
  final String updatedByName;
  final int createdAt;

  factory CloudEntry.fromRemote(RemoteBlock rb) => CloudEntry(
    id: rb.id,
    block: rb.block,
    version: rb.version,
    updatedAt: rb.updatedAt,
    updatedBy: rb.updatedBy,
    deleted: rb.deleted,
    announcementId: rb.announcementId.isNotEmpty ? rb.announcementId : rb.id,
    groupId: rb.groupId,
    authorId: rb.authorId,
    author: rb.author,
    allowOthers: rb.allowOthers,
    originId: rb.originId,
    groupName: rb.groupName,
    updatedByName: rb.updatedByName,
    createdAt: rb.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'version': version,
    'updated_at': updatedAt,
    'updated_by': updatedBy,
    'deleted': deleted,
    'announcement_id': announcementId,
    'group_id': groupId,
    'author_id': authorId,
    'author': author,
    'allow_others': allowOthers,
    'origin_id': originId,
    'group_name': groupName,
    'updated_by_name': updatedByName,
    'created_at': createdAt,
    if (block != null) 'block': block!.toJson(),
  };

  factory CloudEntry.fromJson(Map<String, dynamic> j) {
    final deleted = (j['deleted'] as bool?) ?? false;
    final raw = j['block'];
    return CloudEntry(
      id: (j['id'] as String?) ?? '',
      block: deleted || raw is! Map
          ? null
          : Block.fromJson(Map<String, dynamic>.from(raw)),
      version: (j['version'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      updatedBy: (j['updated_by'] as String?) ?? '',
      deleted: deleted,
      announcementId: ((j['announcement_id'] as String?) ?? '').isNotEmpty
          ? (j['announcement_id'] as String)
          : (j['id'] as String?) ?? '',
      groupId: (j['group_id'] as String?) ?? '',
      authorId: (j['author_id'] as String?) ?? '',
      author: (j['author'] as String?) ?? '',
      allowOthers: (j['allow_others'] as bool?) ?? true,
      originId: (j['origin_id'] as String?) ?? '',
      groupName: (j['group_name'] as String?) ?? '',
      updatedByName: (j['updated_by_name'] as String?) ?? '',
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    );
  }
}

// 云端镜像：把每次拉取到的服务端公告行攒在本地，云端页只读这份缓存
class CloudStore extends ChangeNotifier {
  CloudStore({File? file}) : _override = file;

  final File? _override;

  static const _schema = 3;

  final Map<String, CloudEntry> _entries = {};
  File? _file;
  File? _tmp;
  bool _loaded = false;
  Future<void> _queue = Future.value();
  bool _saveScheduled = false;
  bool _readOnly = false;

  bool get loaded => _loaded;
  List<CloudEntry> get entries => List.unmodifiable(_entries.values);
  CloudEntry? entryOf(String id) => _entries[id];

  Future<void> load() async {
    if (_loaded) return;
    if (_override != null) {
      _file = _override;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      _file = File('${dir.path}${Platform.pathSeparator}cloud.json');
    }
    _tmp = File('${_file!.path}.tmp');
    try {
      if (await _file!.exists()) {
        final raw = await _file!.readAsString();
        if (raw.trim().isNotEmpty) {
          _parse(raw);
          if (_readOnly) await _setAsideFuture();
        }
      }
    } catch (_) {}
    _loaded = true;
    notifyListeners();
  }

  void _parse(String raw) {
    final obj = jsonDecode(raw);
    if (obj is! Map) return;
    final schema = (obj['schema'] as num?)?.toInt() ?? 1;
    // 更高版本写的镜像：先只读，把原文件改名保留，再按当前格式重建
    if (schema > _schema) {
      _readOnly = true;
      return;
    }
    _entries.clear();
    for (final item in (obj['items'] as List?) ?? const []) {
      if (item is! Map) continue;
      try {
        final entry = CloudEntry.fromJson(Map<String, dynamic>.from(item));
        if (entry.id.isEmpty) continue;
        _entries[entry.id] = entry;
      } catch (_) {}
    }
    // 1.x 的云端镜像没有群；旧数据重放
    if (schema < 2) {
      for (final e in _entries.values) {
        if (e.groupId.isNotEmpty) continue;
        _entries[e.id] = CloudEntry(
          id: e.id,
          block: e.block,
          version: e.version,
          updatedAt: e.updatedAt,
          updatedBy: e.updatedBy,
          deleted: e.deleted,
          announcementId: e.announcementId,
          groupId: 'g609',
          authorId: e.authorId,
          author: e.author,
          allowOthers: e.allowOthers,
          originId: e.originId,
          groupName: e.groupName,
          updatedByName: e.updatedByName,
          createdAt: e.createdAt,
        );
      }
    }
  }

  // 把一次拉取的结果合并进镜像；deleted 行也保留，用来提示“云端已删除”
  void applyPull(PullData data) {
    for (final rb in data.items) {
      if (rb.id.isEmpty) continue;
      _entries[rb.id] = CloudEntry.fromRemote(rb);
    }
  }

  void putRemote(RemoteBlock rb) {
    if (rb.id.isEmpty) return;
    _entries[rb.id] = CloudEntry.fromRemote(rb);
  }

  // 本机成功推上去之后，镜像立刻对齐，不用等下一次拉取
  void notePush(
    Block block,
    int version,
    int updatedAt,
    String updatedBy, {
    String groupId = '',
    String authorId = '',
    String author = '',
    bool allowOthers = true,
    String updatedByName = '',
    int createdAt = 0,
  }) {
    _entries[block.id] = CloudEntry(
      id: block.id,
      block: block,
      version: version,
      updatedAt: updatedAt,
      updatedBy: updatedBy,
      deleted: false,
      announcementId: block.id,
      groupId: groupId,
      authorId: authorId,
      author: author,
      allowOthers: allowOthers,
      updatedByName: updatedByName,
      createdAt: createdAt,
    );
  }

  void forget(String id) {
    _entries.remove(id);
  }

  // 某个群全量同步/换代时只清这个群的镜像
  void removeGroup(String groupId) {
    _entries.removeWhere((_, e) => e.groupId == groupId);
  }

  // 没有本地对应公告的墓碑没有展示意义，顺手清掉
  void pruneTombstones(bool Function(CloudEntry entry) keep) {
    _entries.removeWhere((_, e) => e.deleted && !keep(e));
  }

  void clear() {
    _entries.clear();
  }

  // 把未来版本的镜像挪到一边，避免后面的保存覆盖它；挪不动就保持只读
  Future<void> _setAsideFuture() async {
    final file = _file;
    if (file == null) return;
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await file.rename('${file.path}.future-$stamp');
      _readOnly = false;
    } catch (_) {}
  }

  Future<void> commit() async {
    notifyListeners();
    await _save();
  }

  Future<void> _save() {
    if (_readOnly) return Future.value();
    _saveScheduled = true;
    _queue = _queue.then((_) async {
      if (!_saveScheduled) return;
      _saveScheduled = false;
      final file = _file;
      final tmp = _tmp;
      if (file == null || tmp == null) return;
      try {
        final raw = jsonEncode({
          'schema': _schema,
          'items': _entries.values.map((e) => e.toJson()).toList(),
        });
        await file.parent.create(recursive: true);
        await tmp.writeAsString(raw, flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        // 云端镜像只影响展示，写失败不影响本机公告
      }
    });
    return _queue;
  }
}

final cloudStore = CloudStore();
