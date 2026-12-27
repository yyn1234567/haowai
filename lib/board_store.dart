import 'attachments.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'model.dart';

// 本机保存到磁盘失败
class BoardStoreException implements Exception {
  BoardStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

// 编辑期间公告被别的页面改过，保存前拦下来，避免后一次覆盖前一次
class BoardConflictException implements Exception {
  const BoardConflictException();

  @override
  String toString() => '公告已被修改';
}

// 一次被服务器版本覆盖的本地内容，留着给用户找回
class ConflictCopy {
  const ConflictCopy({
    required this.time,
    required this.block,
    required this.reason,
  });

  // 记录时间（毫秒）
  final int time;
  final Block block;
  final String reason;

  Map<String, dynamic> toJson() => {
    'time': time,
    'reason': reason,
    'block': block.toJson(),
  };

  factory ConflictCopy.fromJson(Map<String, dynamic> j) => ConflictCopy(
    time: (j['time'] as num?)?.toInt() ?? 0,
    reason: (j['reason'] as String?) ?? '',
    block: Block.fromJson(
      Map<String, dynamic>.from((j['block'] as Map?) ?? const {}),
    ),
  );
}

// 一条公告在某个群里的云端副本：群 id -> 服务端行 id / 版本
class BlockBinding {
  const BlockBinding({
    required this.groupId,
    required this.remoteId,
    required this.version,
  });

  final String groupId;
  final String remoteId;
  final int version;
}

class PendingDelete {
  const PendingDelete(
    this.binding,
    this.memberId, {
    this.removeLocalId = '',
    this.removeLocalAt = 0,
  });
  final BlockBinding binding;
  final String memberId;
  final String removeLocalId;
  final int removeLocalAt;

  Map<String, dynamic> toJson() => {
    'group': binding.groupId,
    'id': binding.remoteId,
    'version': binding.version,
    'member': memberId,
    'local': removeLocalId,
    'updated': removeLocalAt,
  };

  static PendingDelete? parse(Object? raw) {
    if (raw
        case {
          'group': String group,
          'id': String id,
          'version': int version,
          'member': String member,
          'local': String local,
          'updated': int updated,
        }
        when group.isNotEmpty &&
            id.isNotEmpty &&
            member.isNotEmpty &&
            version >= 0) {
      return PendingDelete(
        BlockBinding(groupId: group, remoteId: id, version: version),
        member,
        removeLocalId: local,
        removeLocalAt: updated,
      );
    }
    return null;
  }
}

// 本地一条公告 + 同步元数据
//
// 一条公告可以同时同步到多个群：syncIds 保存每个群对应的服务端行 id，
// syncVersions 保存每个群最后一次对齐的版本。本地新公告两个表都是空的。
class StoredBlock {
  StoredBlock({
    required this.block,
    Map<String, String>? syncIds,
    Map<String, int>? syncVersions,
    bool dirty = false,
    Set<String>? pendingGroups,
    this.updatedAt = 0,
    this.updatedBy = '',
    this.authorId = '',
    this.originId = '',
    this.localOnly = false,
    String announcementId = '',
    Set<String>? conflictGroups,
  }) : pendingGroups =
           pendingGroups ??
           (dirty ? syncIds?.keys.toSet() : null) ??
           <String>{},
       syncIds = syncIds ?? <String, String>{},
       syncVersions = syncVersions ?? <String, int>{},
       announcementId = announcementId.isEmpty ? block.id : announcementId,
       conflictGroups = conflictGroups ?? <String>{};

  Block block;
  Block? localBefore;

  // 群 id -> 服务端公告 id
  final Map<String, String> syncIds;

  // 群 id -> 服务端版本号
  final Map<String, int> syncVersions;

  // 内容有改动还没推上去
  final Set<String> pendingGroups;
  bool get dirty => pendingGroups.isNotEmpty;
  set dirty(bool value) {
    pendingGroups.clear();
    if (!value) localBefore = null;
    if (value) pendingGroups.addAll(syncIds.keys);
  }

  int updatedAt;
  String updatedBy;

  // 发布者成员 id；空表示本机新建（自己）
  String authorId;

  // 本机主动只保留在本地，不再自动认领云端行
  bool localOnly;

  // 转存自哪条云端公告（服务端行 id）；用来在云端页去重
  String originId;

  // 一条公告跨群共用的逻辑 id；服务端每群单独一行
  String announcementId;

  // 与云端冲突、需要用户处理的群
  final Set<String> conflictGroups;

  bool get uploaded => syncIds.isNotEmpty;

  Set<String> get groups => syncIds.keys.toSet();

  int versionFor(String groupId) => syncVersions[groupId] ?? 0;

  String? remoteIdFor(String groupId) => syncIds[groupId];

  List<BlockBinding> get bindings => [
    for (final e in syncIds.entries)
      BlockBinding(
        groupId: e.key,
        remoteId: e.value,
        version: versionFor(e.key),
      ),
  ];

  Map<String, dynamic> toJson() => {
    ...block.toJson(),
    'sync_ids': syncIds,
    'sync_versions': syncVersions,
    'dirty': dirty,
    if (localBefore != null) 'local_before': localBefore!.toJson(),
    if (dirty) 'pending_groups': pendingGroups.toList(),
    'updatedAt': updatedAt,
    'updatedBy': updatedBy,
    'authorId': authorId,
    'localOnly': localOnly,
    'originId': originId,
    'announcementId': announcementId,
    'conflictGroups': conflictGroups.toList(),
  };

  factory StoredBlock.fromJson(Map<String, dynamic> j) {
    final block = Block.fromJson(j);
    final ids = <String, String>{};
    final versions = <String, int>{};
    final rawIds = j['sync_ids'];
    if (rawIds is Map) {
      rawIds.forEach((k, v) {
        if (k is String && v is String && k.isNotEmpty && v.isNotEmpty) {
          ids[k] = v;
        }
      });
    }
    final rawVersions = j['sync_versions'];
    if (rawVersions is Map) {
      rawVersions.forEach((k, v) {
        if (k is String && k.isNotEmpty && v is num) {
          versions[k] = v.toInt();
        }
      });
    }
    for (final k in ids.keys.toList()) {
      versions.putIfAbsent(k, () => 0);
    }
    return StoredBlock(
        block: block,
        syncIds: ids,
        syncVersions: versions,
        pendingGroups: j['pending_groups'] is List
            ? (j['pending_groups'] as List)
                  .whereType<String>()
                  .where(ids.containsKey)
                  .toSet()
            : null,
        dirty: (j['dirty'] as bool?) ?? false,
        updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
        updatedBy: (j['updatedBy'] as String?) ?? '',
        authorId: (j['authorId'] as String?) ?? '',
        originId: (j['originId'] as String?) ?? '',
        localOnly: (j['localOnly'] as bool?) ?? false,
        announcementId: (j['announcementId'] as String?) ?? '',
        conflictGroups: (((j['conflictGroups'] as List?) ?? const []))
            .whereType<String>()
            .toSet(),
      )
      ..localBefore = j['local_before'] is Map
          ? Block.fromJson(Map<String, dynamic>.from(j['local_before'] as Map))
          : null;
  }
}

// 本地公告库：这是客户端唯一的事实源
class BoardStore extends ChangeNotifier {
  BoardStore({File? file}) : _fileOverride = file;

  final File? _fileOverride;

  static const _schema = 8;

  static const _maxConflicts = 20;

  final Map<String, StoredBlock> _entries = {};
  List<String> _order = [];
  final Map<String, int> _cursors = {};
  final Map<String, PendingDelete> pendingDeletes = {};
  String _epoch = '';
  String _deviceId = '';
  bool _loaded = false;

  File? _file;
  File? _bak;
  File? _tmp;
  File? _conflictsFile;
  Future<void> _queue = Future.value();
  bool _saveScheduled = false;

  String? _saveError;
  int _saveErrorSeq = 0;
  bool _blockWrites = false;
  int _revision = 0;

  final List<ConflictCopy> _conflicts = [];

  bool get loaded => _loaded;
  String get epoch => _epoch;
  String get deviceId => _deviceId;
  int get revision => _revision;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  int cursorFor(String groupId) => _cursors[groupId] ?? 0;

  Map<String, int> get cursors => Map.unmodifiable(_cursors);

  // 最近一次落盘失败的原因；成功落盘后会清空
  String? get saveError => _saveError;
  int get saveErrorSeq => _saveErrorSeq;

  List<ConflictCopy> get conflicts => List.unmodifiable(_conflicts);

  // 按本机顺序返回公告
  List<Block> get blocks {
    final out = <Block>[];
    final seen = <String>{};
    for (final id in _order) {
      final e = _entries[id];
      if (e == null) continue;
      out.add(e.block);
      seen.add(id);
    }
    for (final e in _entries.values) {
      if (seen.add(e.block.id)) out.add(e.block);
    }
    return out;
  }

  Set<String> get ids => {for (final e in _entries.values) e.block.id};

  StoredBlock? entryOf(String id) => _entries[id];

  StoredBlock? entryForAnnouncement(String announcementId) {
    if (announcementId.isEmpty) return null;
    for (final e in _entries.values) {
      if ((e.announcementId.isEmpty ? e.block.id : e.announcementId) ==
          announcementId) {
        return e;
      }
    }
    return null;
  }

  // 全部条目，同步引擎做对账时用
  Iterable<StoredBlock> get allEntries => _entries.values;
  Iterable<Block> get resourceBlocks sync* {
    for (final e in allEntries) {
      yield e.block;
      if (e.localBefore != null) yield e.localBefore!;
    }
  }

  void finishCloudEdit(StoredBlock e) {
    final before = e.localBefore;
    if (before == null ||
        e.dirty ||
        !e.uploaded ||
        e.conflictGroups.isNotEmpty) {
      return;
    }
    e.localBefore = null;
    removeEntry(e.block.id);
    addLocalCopy(before);
  }

  // 数据文件异常时进入只读，避免把可恢复的数据覆盖成空库
  bool get readOnly => _blockWrites;
  bool get canSweepResources => loaded && !readOnly && saveError == null;

  // 内容有改动、且至少有一个云端副本的公告
  List<StoredBlock> get dirtyEntries => _entries.values
      .where((e) => e.dirty && e.uploaded)
      .toList(growable: false);

  // 找到某条服务端公告对应的本地公告（按群 + 服务端 id）
  StoredBlock? entryForRemote(String remoteId, String groupId) {
    for (final e in _entries.values) {
      if (e.syncIds[groupId] == remoteId) return e;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    await _resolveFiles();
    await _loadConflicts();

    final existing = <File>[];
    for (final f in [_file!, _tmp!, _bak!]) {
      try {
        if (await f.exists()) existing.add(f);
      } catch (_) {}
    }
    existing.sort((a, b) {
      final am = _mtimeMs(a);
      final bm = _mtimeMs(b);
      return bm.compareTo(am);
    });

    final texts = <File, String>{};
    for (final f in existing) {
      try {
        texts[f] = await f.readAsString();
      } catch (_) {}
    }

    // 先判断有没有更高版本写的数据：有就整体保留，只读，不覆盖
    var futureSchema = 0;
    final futureFiles = <File>[];
    for (final f in existing) {
      final text = texts[f];
      if (text == null) continue;
      final schema = _schemaOf(text);
      if (schema > _schema) {
        futureSchema = schema;
        futureFiles.add(f);
      }
    }

    if (futureSchema > 0) {
      for (final f in futureFiles) {
        await _preserveAsNewer(f, futureSchema);
      }
      _blockWrites = true;
      if (_deviceId.isEmpty) _deviceId = _newId();
      _fail('本机数据来自更高版本（$futureSchema），已保留原文件，当前为只读');
      _loaded = true;
      notifyListeners();
      return;
    }

    var parsed = false;
    var skipped = 0;
    File? parsedFile;
    for (final f in existing) {
      final text = texts[f];
      if (text == null || text.trim().isEmpty) continue;
      try {
        _entries.clear();
        _order = [];
        _cursors.clear();
        _epoch = '';
        _deviceId = '';
        skipped = _parse(text);
        parsed = true;
        parsedFile = f;
        break;
      } catch (_) {
        parsed = false;
      }
    }

    if (!parsed && existing.isNotEmpty) {
      // 有文件但一个都读不出来：只读保护，绝不写空库
      _entries.clear();
      _order = [];
      _cursors.clear();
      _epoch = '';
      _deviceId = _newId();
      _blockWrites = true;
      await _preserveCorrupt(existing.first);
      _fail('本机数据文件损坏，已进入只读模式；请先导出或联系开发者（骗你的联系了也没用）');
      _loaded = true;
      notifyListeners();
      return;
    }

    if (skipped > 0 && parsedFile != null) {
      // 单条坏数据不拖垮整库：跳过并留一份原始副本
      await _preserveCorrupt(parsedFile);
      _fail('有 $skipped 条公告无法读取，已跳过（原文件有副本）');
    }

    if (_deviceId.isEmpty) {
      _deviceId = _newId();
    }

    _loaded = true;
    // 正常从主文件加载时不回写；只有从备份恢复、跳过坏条目或首次创建时才写
    if (parsedFile == null || skipped > 0 || parsedFile.path != _file!.path) {
      try {
        await _save(throwOnError: false);
      } catch (_) {}
    }
    notifyListeners();
  }

  int _mtimeMs(File f) {
    try {
      return f.lastModifiedSync().millisecondsSinceEpoch;
    } catch (_) {
      return 0;
    }
  }

  int _schemaOf(String text) {
    try {
      if (text.trim().isEmpty) return 0;
      final obj = jsonDecode(text);
      if (obj is! Map) return 0;
      return (obj['schema'] as num?)?.toInt() ?? 1;
    } catch (_) {
      return 0;
    }
  }

  Future<bool> _preserveAsNewer(File f, int schema) async {
    final target =
        '${f.path}.newer-$schema-'
        '${DateTime.now().millisecondsSinceEpoch}';
    try {
      await f.rename(target);
      return true;
    } catch (_) {
      try {
        await f.copy(target);
        return true;
      } catch (_) {
        return false;
      }
    }
  }

  // 把读不出来的原始文件留一份，方便事后人工恢复
  Future<void> _preserveCorrupt(File f) async {
    final target = '${f.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}';
    try {
      await f.copy(target);
    } catch (_) {}
  }

  Future<void> _resolveFiles() async {
    if (_fileOverride != null) {
      _file = _fileOverride;
    } else {
      final dir = await (Platform.isWindows
          ? getApplicationSupportDirectory()
          : getApplicationDocumentsDirectory());
      _file = File('${dir.path}${Platform.pathSeparator}board.json');
    }
    _bak = File('${_file!.path}.bak');
    _tmp = File('${_file!.path}.tmp');
    _conflictsFile = File('${_file!.path}.conflicts.json');
  }

  // 返回被跳过的坏条目数量；单条坏数据不再拖垮整个文件
  int _parse(String raw) {
    final obj = jsonDecode(raw) as Map<String, dynamic>;
    final schema = (obj['schema'] as num?)?.toInt() ?? 1;
    if (schema > _schema) {
      throw FormatException('schema $schema');
    }
    _entries.clear();
    var skipped = 0;
    for (final e in (obj['blocks'] as List?) ?? const []) {
      if (e is! Map) {
        skipped++;
        continue;
      }
      try {
        final entry = StoredBlock.fromJson(Map<String, dynamic>.from(e));
        _entries[entry.block.id] = entry;
      } catch (_) {
        skipped++;
      }
    }
    _order = ((obj['order'] as List?) ?? const [])
        .whereType<String>()
        .where(_entries.containsKey)
        .toList();
    _appendMissingToOrder();
    _cursors.clear();
    final rawCursors = obj['cursors'];
    if (rawCursors is Map) {
      for (final e in rawCursors.entries) {
        final v = (e.value as num?)?.toInt();
        if (v != null) _cursors['${e.key}'] = v;
      }
    }
    pendingDeletes.clear();
    if (obj['pending_deletes'] case List rows) {
      for (final raw in rows) {
        final task = PendingDelete.parse(raw);
        if (task != null) pendingDeletes[task.binding.remoteId] = task;
      }
    }
    _epoch = (obj['epoch'] as String?) ?? '';
    _deviceId = (obj['device'] as String?) ?? '';
    return skipped;
  }

  void _appendMissingToOrder() {
    final seen = _order.toSet();
    for (final e in _entries.values) {
      if (!seen.add(e.block.id)) continue;
      _order.add(e.block.id);
    }
    _order = _order.where((id) {
      final e = _entries[id];
      return e != null;
    }).toList();
  }

  Map<String, dynamic> _toJson() => {
    'schema': _schema,
    'device': _deviceId,
    'cursors': _cursors,
    if (pendingDeletes.isNotEmpty)
      'pending_deletes': pendingDeletes.values.map((e) => e.toJson()).toList(),
    'epoch': _epoch,
    'order': _order,
    'blocks': _entries.values.map((e) => e.toJson()).toList(),
  };

  Future<void> _save({bool throwOnError = true}) {
    _saveScheduled = true;
    _queue = _queue.then((_) async {
      if (!_saveScheduled) return;
      _saveScheduled = false;
      try {
        await _saveNow();
        _clearSaveError();
      } catch (e) {
        _fail('保存到本机失败：$e');
      }
    });
    return _queue.then((_) {
      if (throwOnError && _saveError != null) {
        throw BoardStoreException(_saveError!);
      }
    });
  }

  // 等号：flush 在测试和退出前用；失败会抛出来
  Future<void> flush() => _save(throwOnError: true);

  Future<void> retrySave() async {
    try {
      await _save(throwOnError: true);
    } catch (_) {
      rethrow;
    }
  }

  void _fail(String message) {
    _saveError = message;
    _saveErrorSeq++;
    notifyListeners();
  }

  void _clearSaveError() {
    if (_saveError != null) {
      _saveError = null;
      notifyListeners();
    }
  }

  Future<void> _saveNow() async {
    if (_blockWrites) {
      throw BoardStoreException('检测到更高版本的数据文件，已停止写入');
    }
    final file = _file;
    final tmp = _tmp;
    final bak = _bak;
    if (file == null || tmp == null || bak == null) return;
    final raw = jsonEncode(_toJson());
    await file.parent.create(recursive: true);
    await tmp.writeAsString(raw, flush: true);
    if (await file.exists()) {
      try {
        if (await bak.exists()) await bak.delete();
        await file.rename(bak.path);
      } catch (_) {
        try {
          await file.delete();
        } catch (_) {
          // 主文件删不掉也没关系：.tmp 里是最新可解析版本，下次加载会选中它
          throw BoardStoreException('主文件无法替换');
        }
      }
    }
    await tmp.rename(file.path);
  }

  // ---------- 冲突副本 ----------

  Future<void> _loadConflicts() async {
    final f = _conflictsFile;
    if (f == null) return;
    try {
      if (!await f.exists()) return;
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return;
      final obj = jsonDecode(raw);
      if (obj is! List) return;
      _conflicts.clear();
      for (final item in obj) {
        if (item is! Map) continue;
        try {
          _conflicts.add(
            ConflictCopy.fromJson(Map<String, dynamic>.from(item)),
          );
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _conflictQueue = Future.value();

  Future<void> addConflictCopy(Block block, {String reason = ''}) =>
      _writeConflicts(
        () => [
          ConflictCopy(time: _nowMs(), block: block, reason: reason),
          ..._conflicts.take(_maxConflicts - 1),
        ],
      );

  Future<void> clearConflicts() => _writeConflicts(() => []);

  Future<void> _writeConflicts(List<ConflictCopy> Function() change) {
    final result = _conflictQueue.then((_) async {
      final f = _conflictsFile;
      if (f == null || _blockWrites) throw BoardStoreException('无法保存冲突记录');
      final next = change();
      try {
        await f.parent.create(recursive: true);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(jsonEncode(next), flush: true);
        await tmp.rename(f.path);
      } catch (_) {
        throw BoardStoreException('无法保存冲突记录');
      }
      _conflicts
        ..clear()
        ..addAll(next);
      notifyListeners();
    });
    _conflictQueue = result.catchError((Object _) {});
    return result;
  }

  Future<Block> saveConflictLocally(ConflictCopy copy) async {
    return saveDraft(copy.block, localOnly: true);
  }

  Future<Block> saveDraft(Block draft, {bool localOnly = false}) async {
    if (_blockWrites || !_loaded) throw BoardStoreException('无法保存公告');
    final block = addLocalCopy(draft, localOnly: localOnly);
    try {
      await flush();
    } on BoardStoreException {
      if (identical(entryOf(block.id)?.block, block)) {
        removeEntry(block.id);
        notifyListeners();
      }
      rethrow;
    }
    return block;
  }

  // ---------- 本机修改 ----------

  Future<Block> create({
    required String title,
    required String body,
    required List<BlockTime> times,
    List<String> images = const [],
    List<Attachment> attachments = const [],
    String source = '',
    List<BlockLink> links = const [],
  }) async {
    final block = _insert(
      title: title,
      body: body,
      times: times,
      images: images,
      attachments: attachments,
      source: source,
      links: links,
    );
    notifyListeners();
    await _save();
    return block;
  }

  // 批量导入：全部写进内存后只落盘一次
  Future<List<Block>> createBatch(List<Block> blocks) async {
    if (blocks.isEmpty) return const [];
    final out = <Block>[];
    for (final b in blocks) {
      out.add(
        _insert(
          title: b.title,
          body: b.body,
          times: b.times,
          images: b.images,
          attachments: b.attachments,
          source: b.source,
          links: b.links,
        ),
      );
    }
    notifyListeners();
    await _save();
    return out;
  }

  Block _insert({
    required String title,
    required String body,
    required List<BlockTime> times,
    required List<String> images,
    required List<Attachment> attachments,
    required String source,
    required List<BlockLink> links,
    String authorId = '',
  }) {
    final block = Block(
      id: _newId(),
      title: title,
      body: body,
      times: times,
      images: images,
      attachments: attachments,
      source: source,
      links: links,
    );
    _entries[block.id] = StoredBlock(
      block: block,
      updatedAt: _nowMs(),
      updatedBy: _deviceId,
      authorId: authorId,
    );
    _insertByTime(block.id);
    return block;
  }

  Future<void> update(
    String id, {
    int? expectedUpdatedAt,
    bool cloudOnly = false,
    bool localOnly = false,
    required String title,
    required String body,
    required List<BlockTime> times,
    List<String> images = const [],
    List<Attachment> attachments = const [],
    String source = '',
    List<BlockLink> links = const [],
  }) async {
    final e = _entries[id];
    if (e == null) throw const BoardConflictException();
    if (expectedUpdatedAt != null && e.updatedAt != expectedUpdatedAt) {
      throw const BoardConflictException();
    }
    final previous = StoredBlock.fromJson(e.toJson());
    e.localBefore = cloudOnly ? e.localBefore ?? e.block : null;
    if (localOnly) {
      e.syncIds.clear();
      e.syncVersions.clear();
      e.conflictGroups.clear();
      e.dirty = false;
      e.localOnly = true;
      e.announcementId = _newId();
    }
    e.block = Block(
      id: id,
      title: title,
      body: body,
      times: times,
      images: images,
      attachments: attachments,
      source: source,
      links: links,
    );
    e.updatedAt = _nowMs();
    e.updatedBy = _deviceId;
    if (e.uploaded) e.dirty = true;
    final submitted = e.block;
    try {
      await _save();
    } on BoardStoreException {
      if (identical(_entries[id], e) && identical(e.block, submitted)) {
        _entries[id] = previous;
        notifyListeners();
      }
      rethrow;
    }
    notifyListeners();
  }

  Future<void> delete(String id) async {
    final e = _entries[id];
    if (e == null) return;
    _entries.remove(id);
    _order.remove(id);
    notifyListeners();
    await _save();
  }

  // 为某个群补一条绑定（先写状态，真正上传由同步引擎完成）
  Future<void> setBinding(
    String id,
    String groupId,
    String remoteId,
    int version,
  ) async {
    final e = _entries[id];
    if (e == null || groupId.isEmpty || remoteId.isEmpty) return;
    e.syncIds[groupId] = remoteId;
    e.syncVersions[groupId] = version;
    e.conflictGroups.remove(groupId);
    e.localOnly = false;
    notifyListeners();
    await _save();
  }

  // 清掉已经不在的群（解散/退出后）：这些群里的副本不再需要对齐
  Future<void> pruneBindings(Set<String> validGroups) async {
    var changed = false;
    for (final e in _entries.values) {
      final stale = e.syncIds.keys
          .where((g) => !validGroups.contains(g))
          .toList(growable: false);
      if (stale.isEmpty) continue;
      for (final g in stale) {
        e.pendingGroups.remove(g);
        e.syncIds.remove(g);
        e.syncVersions.remove(g);
        e.conflictGroups.remove(g);
      }
      if (e.syncIds.isEmpty) e.dirty = false;
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await _save();
  }

  // 全量拉取后对账：这个群里已经不存在的服务端行，本机也不再算“已上云”
  Future<void> pruneGroupBindings(
    String groupId,
    Set<String> keepRemoteIds,
  ) async {
    var changed = false;
    for (final e in _entries.values) {
      final remoteId = e.syncIds[groupId];
      if (remoteId == null || keepRemoteIds.contains(remoteId)) continue;
      // version 0 是还没推上去的新绑定，不属于“全量同步后消失的旧行”
      if ((e.syncVersions[groupId] ?? 0) <= 0) continue;
      e.pendingGroups.remove(groupId);
      e.syncIds.remove(groupId);
      e.syncVersions.remove(groupId);
      e.conflictGroups.remove(groupId);
      if (e.syncIds.isEmpty) {
        e.dirty = false;
      }
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await _save();
  }

  Future<void> markDirty(String id) async {
    final e = _entries[id];
    if (e == null) return;
    e.dirty = true;
    notifyListeners();
    await _save();
  }

  // 把一份内容另存为新的本地公告（“分开/转存”时用），返回新公告
  Block addLocalCopy(
    Block source, {
    String authorId = '',
    String originId = '',
    bool localOnly = false,
  }) {
    final block = Block(
      id: _newId(),
      title: source.title,
      body: source.body,
      times: source.times,
      images: source.images,
      attachments: source.attachments,
      source: source.source,
      links: source.links,
    );
    _entries[block.id] = StoredBlock(
      block: block,
      updatedAt: _nowMs(),
      updatedBy: _deviceId,
      authorId: authorId,
      originId: originId,
      localOnly: localOnly,
    );
    _insertByTime(block.id);
    notifyListeners();
    return block;
  }

  // 接收云端公告：本机存一份只读副本，并记住它来自哪个群、哪个版本
  void adoptRemote(RemoteBlock rb) {
    final block = rb.block;
    final aid = rb.announcementId.isNotEmpty ? rb.announcementId : rb.id;
    var local = rb.groupId.isNotEmpty
        ? entryForRemote(rb.id, rb.groupId)
        : null;
    local ??= entryForAnnouncement(aid);
    local ??= _entries[rb.id];
    if (block == null) {
      if (local != null && local.syncIds.isEmpty) {
        _entries.remove(local.block.id);
        _order.remove(local.block.id);
      }
      return;
    }
    if (local == null) {
      final localId = aid.isNotEmpty ? aid : rb.id;
      final entry = StoredBlock(
        block: _copyBlock(block, localId),
        announcementId: aid,
        updatedAt: rb.updatedAt,
        updatedBy: rb.updatedBy,
        authorId: rb.authorId,
        originId: rb.originId,
      );
      if (rb.groupId.isNotEmpty) {
        entry.syncIds[rb.groupId] = rb.id;
        entry.syncVersions[rb.groupId] = rb.version;
      }
      _entries[localId] = entry;
      _insertByTime(localId);
      return;
    }
    local.block = _copyBlock(block, local.block.id);
    local.dirty = false;
    local.localOnly = false;
    local.conflictGroups.clear();
    local.updatedAt = rb.updatedAt;
    local.updatedBy = rb.updatedBy;
    if (rb.authorId.isNotEmpty) local.authorId = rb.authorId;
    if (aid.isNotEmpty) local.announcementId = aid;
    if (rb.originId.isNotEmpty && local.originId.isEmpty) {
      local.originId = rb.originId;
    }
    if (rb.groupId.isNotEmpty) {
      local.syncIds[rb.groupId] = rb.id;
      local.syncVersions[rb.groupId] = rb.version;
    }
  }

  void adoptRemoteContent(String id, String groupId, RemoteBlock rb) {
    final e = _entries[id];
    if (e == null) return;
    if (rb.block != null) e.block = _copyBlock(rb.block!, e.block.id);
    e.syncIds[groupId] = rb.id;
    e.syncVersions[groupId] = rb.version;
    e.conflictGroups.remove(groupId);
    if (rb.announcementId.isNotEmpty) e.announcementId = rb.announcementId;
    e.dirty = false;
    e.localOnly = false;
    e.updatedAt = rb.updatedAt;
    e.updatedBy = rb.updatedBy;
  }

  // 同一条公告的多个本地副本合并成一条
  bool mergeDuplicateAnnouncements() {
    var changed = false;
    final groups = <String, List<StoredBlock>>{};
    for (final e in _entries.values.toList()) {
      final aid = e.announcementId.isEmpty ? e.block.id : e.announcementId;
      groups.putIfAbsent(aid, () => []).add(e);
    }
    for (final entry in groups.entries) {
      final aid = entry.key;
      final list = entry.value;
      if (list.length < 2) {
        if (list.length == 1 && list.first.announcementId != aid) {
          list.first.announcementId = aid;
          changed = true;
        }
        continue;
      }
      var keep = list.firstWhere(
        (e) => e.block.id == aid,
        orElse: () => list.reduce((a, b) => b.updatedAt > a.updatedAt ? b : a),
      );
      for (final other in list) {
        if (identical(other, keep)) continue;
        for (final b in other.syncIds.entries) {
          keep.syncIds.putIfAbsent(b.key, () => b.value);
        }
        for (final v in other.syncVersions.entries) {
          keep.syncVersions.putIfAbsent(v.key, () => v.value);
        }
        keep.conflictGroups.addAll(other.conflictGroups);
        keep.pendingGroups.addAll(other.pendingGroups);
        if (keep.authorId.isEmpty) keep.authorId = other.authorId;
        if (keep.originId.isEmpty) keep.originId = other.originId;
        if (other.updatedAt > keep.updatedAt) {
          keep.block = _copyBlock(other.block, keep.block.id);
          keep.updatedAt = other.updatedAt;
          keep.updatedBy = other.updatedBy;
        }
        _entries.remove(other.block.id);
        _order.remove(other.block.id);
        changed = true;
      }
      keep.announcementId = aid;
    }
    return changed;
  }

  // ---------- 同步 ----------

  void removeEntry(String id) {
    _entries.remove(id);
    _order.remove(id);
  }

  Future<void> commit({
    Map<String, int>? cursors,
    String? epoch,
    bool notify = true,
  }) async {
    if (cursors != null) _cursors.addAll(cursors);
    if (epoch != null && epoch.isNotEmpty) _epoch = epoch;
    if (notify) notifyListeners();
    await _save();
  }

  // 切换服务器前清掉游标和代次：新服的 epoch 一定不同，下一次拉取必然全量
  Future<void> resetSyncState() async {
    _cursors.clear();
    _epoch = '';
    notifyListeners();
    await _save();
  }

  // 换服务器/重新登录后旧绑定全部失效：保留本地内容，清掉云端行 id 和同步标记
  Future<void> clearSyncBindings() async {
    var changed = pendingDeletes.isNotEmpty;
    pendingDeletes.clear();
    for (final e in _entries.values) {
      if (e.syncIds.isEmpty && e.syncVersions.isEmpty && !e.dirty) continue;
      e.syncIds.clear();
      e.syncVersions.clear();
      e.conflictGroups.clear();
      e.dirty = false;
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await _save();
  }

  // ---------- 小工具 ----------

  Block _copyBlock(Block b, String id) => Block(
    id: id,
    title: b.title,
    body: b.body,
    times: b.times,
    images: b.images,
    attachments: b.attachments,
    source: b.source,
    links: b.links,
  );

  void _insertByTime(String id) {
    final entry = _entries[id];
    if (entry == null) return;
    final start = entry.block.times.first.start;
    var at = _order.length;
    for (var i = 0; i < _order.length; i++) {
      final other = _entries[_order[i]];
      if (other == null) continue;
      if (other.block.times.first.start > start) {
        at = i;
        break;
      }
    }
    _order.insert(at, id);
  }

  int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  static final _rand = Random.secure();

  String _newId() {
    final bytes = List<int>.generate(8, (_) => _rand.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

final boardStore = BoardStore();
