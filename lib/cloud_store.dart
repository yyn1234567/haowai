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
  final Map<String, int> _cursors = {};
  String _epoch = '';

  int verifiedCursor(String groupId, int cursor, String epoch) =>
      _epoch == epoch && _cursors[groupId] == cursor ? cursor : 0;
  File? _file;
  File? _tmp;
  bool _loaded = false;
  Future<void> _queue = Future.value();
  bool _saveScheduled = false;
  bool _readOnly = false;
  bool _dirty = false;
  int _revision = 0;

  bool get loaded => _loaded;
  bool get dirty => _dirty;
  int get revision => _revision;
  List<CloudEntry> get entries => List.unmodifiable(_entries.values);
  CloudEntry? entryOf(String id) => _entries[id];

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  Future<void> load() async {
    if (_loaded) return;
    if (_override != null) {
      _file = _override;
    } else {
      final dir = await (Platform.isWindows
          ? getApplicationSupportDirectory()
          : getApplicationDocumentsDirectory());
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
    final items = obj['items'];
    if (items is! List) return;
    for (final item in items) {
      if (item is! Map) continue;
      try {
        final entry = CloudEntry.fromJson(Map<String, dynamic>.from(item));
        if (entry.id.isEmpty || (!entry.deleted && entry.block == null))
          continue;
        _entries[entry.id] = entry;
      } catch (_) {}
    }
    if (_entries.length != items.length || items.length != obj['count']) return;
    _epoch = obj['epoch'] as String;
    _cursors.addAll(Map<String, int>.from(obj['cursors'] as Map));
  }

  // 把一次拉取的结果合并进镜像；deleted 行也保留，用来提示“云端已删除”
  void applyPull(String groupId, PullData data) {
    if (_epoch != data.epoch) {
      _epoch = data.epoch;
      _cursors.clear();
      _dirty = true;
    }
    if ((_cursors[groupId] ?? 0) != data.rev) {
      _cursors[groupId] = data.rev;
      _dirty = true;
    }
    if (data.items.isEmpty) return;
    _dirty = true;
    for (final rb in data.items) {
      if (rb.id.isEmpty) continue;
      _entries[rb.id] = CloudEntry.fromRemote(rb);
    }
  }

  void putRemote(RemoteBlock rb) {
    if (rb.id.isEmpty) return;
    _entries[rb.id] = CloudEntry.fromRemote(rb);
    _dirty = true;
  }

  void forget(String id) {
    if (_entries.remove(id) != null) _dirty = true;
  }

  // 某个群全量同步/换代时只清这个群的镜像
  void removeGroup(String groupId) {
    final before = _entries.length;
    _entries.removeWhere((_, e) => e.groupId == groupId);
    if (_entries.length != before) _dirty = true;
  }

  // 没有本地对应公告的墓碑没有展示意义，顺手清掉
  void pruneTombstones(bool Function(CloudEntry entry) keep) {
    final before = _entries.length;
    _entries.removeWhere((_, e) => e.deleted && !keep(e));
    if (_entries.length != before) _dirty = true;
  }

  void clear() {
    if (_entries.isEmpty && _cursors.isEmpty) return;
    _epoch = '';
    _cursors.clear();
    _entries.clear();
    _dirty = true;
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
    if (!_dirty) return;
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
      _dirty = false;
      try {
        final raw = jsonEncode({
          'schema': _schema,
          'epoch': _epoch,
          'cursors': _cursors,
          'count': _entries.length,
          'items': _entries.values.map((e) => e.toJson()).toList(),
        });
        await file.parent.create(recursive: true);
        await tmp.writeAsString(raw, flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        _dirty = true;
      }
    });
    return _queue;
  }
}

final cloudStore = CloudStore();
