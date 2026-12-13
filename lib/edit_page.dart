import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'app_dialog.dart';
import 'board_store.dart';
import 'default_actions.dart';
import 'image_store.dart';
import 'image_preview.dart';
import 'limits.dart';
import 'links.dart';
import 'model.dart';
import 'native.dart';
import 'sync_engine.dart';
import 'theme.dart';
import 'time_display.dart';
import 'ui.dart';

// 新建 / 编辑公告。返回 true 表示有改动，调用方需要刷新列表
class EditPage extends StatefulWidget {
  const EditPage({super.key, required this.api, this.block, this.cloud});

  final Api api;
  final Block? block;

  // 云端公告直接在线编辑：只改某个群的那一条，不建本地公告
  final CloudEditTarget? cloud;

  @override
  State<EditPage> createState() => _EditPageState();
}

class CloudEditTarget {
  const CloudEditTarget({
    required this.remoteId,
    required this.groupId,
    required this.version,
  });

  final String remoteId;
  final String groupId;
  final int version;
}

class _EditPageState extends State<EditPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final TextEditingController _source;

  // 相关链接可以有多条；第一行右侧加号，其余行右侧减号
  late final List<_LinkEntry> _linkEntries;

  // 每条公告至少一个时间；每个时间自己选择“时间点/时间段”
  late final List<_TimeEntry> _entries;

  // 新建时用来判断有没有改过时间
  DateTime? _initialStart;

  // 打开编辑页时的版本时间；保存前比对，避免覆盖别处的修改
  int? _originalUpdatedAt;

  // 已有图片（本地库文件名）和本次新选、还没落盘的图片放在同一个列表里，
  late List<_EditorImage> _images;

  bool _saving = false;
  bool _picking = false;

  // 标题错误就地显示，不再只弹底部提示（键盘弹起时容易被挡）
  String? _titleError;

  bool get _isNew => widget.block == null;

  @override
  void initState() {
    super.initState();
    final b = widget.block;
    if (b != null) {
      final entry = boardStore.entryOf(b.id);
      _originalUpdatedAt = entry?.updatedAt;
    }
    _title = TextEditingController(text: b?.title ?? '');
    _body = TextEditingController(text: b?.body ?? '');
    _source = TextEditingController(text: b?.source ?? '');
    final existingLinks = b?.links ?? const <BlockLink>[];
    _linkEntries = existingLinks.isEmpty
        ? [_LinkEntry()]
        : [for (final l in existingLinks) _LinkEntry(text: l.text, url: l.url)];

    if (b == null) {
      final now = DateTime.now();
      final start = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
      );
      _initialStart = start;
      _entries = [
        _TimeEntry(
          note: TextEditingController(),
          start: start,
          end: start.add(const Duration(hours: 1)),
          isRange: false,
        ),
      ];
      _images = [];
    } else {
      _entries = [
        for (final t in b.times)
          _TimeEntry(
            note: TextEditingController(text: t.note),
            start: DateTime.fromMillisecondsSinceEpoch(t.start * 1000),
            end: t.isRange
                ? DateTime.fromMillisecondsSinceEpoch(t.end * 1000)
                : DateTime.fromMillisecondsSinceEpoch(t.start * 1000)
                      .add(const Duration(hours: 1)),
            isRange: t.isRange,
          ),
      ];
      _images = b.images.map(_EditorImage.remote).toList();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _source.dispose();
    for (final e in _linkEntries) {
      e.dispose();
    }
    for (final e in _entries) {
      e.dispose();
    }
    super.dispose();
  }

  List<String> get _remoteImageNames => _images
      .where((e) => !e.isLocal)
      .map((e) => e.name!)
      .toList(growable: false);

  bool get _hasLocalImages => _images.any((e) => e.isLocal);

  // 当前编辑中的时间；每个时间自己决定是否带结束时间
  List<BlockTime> _currentTimes() => [
    for (final e in _entries)
      BlockTime(
        start: e.start.millisecondsSinceEpoch ~/ 1000,
        end: e.isRange ? e.end.millisecondsSinceEpoch ~/ 1000 : 0,
        note: e.note.text.trim(),
      ),
  ];

  bool get _hasLinkInput => _linkEntries.any(
    (e) => e.text.text.trim().isNotEmpty || e.url.text.trim().isNotEmpty,
  );

  // 格式不对返回 null
  List<BlockLink>? _currentLinks() {
    final out = <BlockLink>[];
    for (final e in _linkEntries) {
      final text = e.text.text.trim();
      final raw = e.url.text.trim();
      if (text.isEmpty && raw.isEmpty) continue;
      final url = normalizeUrl(raw);
      if (url == null || url.isEmpty) return null;
      out.add(BlockLink(text: text, url: url));
    }
    return out;
  }

  bool _linksDirty(Block b) {
    final links = _currentLinks();
    if (links == null) return true;
    if (links.length != b.links.length) return true;
    for (var i = 0; i < links.length; i++) {
      if (!links[i].sameAs(b.links[i])) return true;
    }
    return false;
  }

  void _addLink() {
    if (_linkEntries.length >= 10) return;
    setState(() => _linkEntries.add(_LinkEntry()));
  }

  void _removeLink(int index) {
    if (_linkEntries.length <= 1) return;
    final entry = _linkEntries.removeAt(index);
    entry.dispose();
    setState(() {});
  }

  bool get _dirty {
    final b = widget.block;
    if (b == null) {
      if (_title.text.trim().isNotEmpty ||
          _body.text.trim().isNotEmpty ||
          _source.text.trim().isNotEmpty ||
          _hasLinkInput ||
          _images.isNotEmpty ||
          _entries.length > 1 ||
          _entries.any((e) => e.isRange) ||
          _entries.first.note.text.trim().isNotEmpty) {
        return true;
      }
      return _entries.first.start != _initialStart;
    }
    if (_title.text != b.title ||
        _body.text != b.body ||
        _source.text != b.source ||
        _linksDirty(b) ||
        !listEquals(_remoteImageNames, b.images) ||
        _hasLocalImages) {
      return true;
    }
    final now = _currentTimes();
    if (now.length != b.times.length) return true;
    for (var i = 0; i < now.length; i++) {
      if (!now[i].sameAs(b.times[i])) return true;
    }
    return false;
  }

  Future<void> _pickTime(int index, {required bool isStart}) async {
    final entry = _entries[index];
    final current = isStart ? entry.start : entry.end;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;

    final picked = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (isStart) {
        entry.start = picked;
        if (!entry.end.isAfter(entry.start)) {
          entry.end = entry.start.add(const Duration(hours: 1));
        }
      } else {
        entry.end = picked;
      }
    });
  }

  void _setRange(int index, bool range) {
    setState(() {
      final entry = _entries[index];
      entry.isRange = range;
      if (range && !entry.end.isAfter(entry.start)) {
        entry.end = entry.start.add(const Duration(hours: 1));
      }
    });
  }

  void _addTime() {
    if (_entries.length >= maxTimes) return;
    final last = _entries.last;
    final start = last.start.add(const Duration(hours: 1));
    setState(() {
      _entries.add(
        _TimeEntry(
          note: TextEditingController(),
          start: start,
          end: start.add(const Duration(hours: 1)),
          isRange: last.isRange,
        ),
      );
    });
  }

  void _removeTime(int index) {
    if (_entries.length <= 1) return;
    final entry = _entries.removeAt(index);
    entry.dispose();
    setState(() {});
  }

  Future<void> _pickImage() async {
    if (_picking || _images.length >= 9) return;
    setState(() => _picking = true);
    try {
      final bytes = await Native.pickImage();
      if (bytes == null || !mounted) return;
      // 只放在内存里，保存时才上传
      setState(() => _images.add(_EditorImage.local(bytes)));
    } on NativeException catch (e) {
      if (mounted) _snack(e.message);
    } catch (e) {
      if (mounted) _snack('读取图片失败：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _removeImage(int index) {
    setState(() => _images.removeAt(index));
    // 图片库按引用清理，不在这里删文件，避免误删其它公告共用的图。
  }

  void _previewImage(int index) {
    final items = <PreviewItem>[];
    for (final img in _images) {
      if (img.isLocal) {
        final bytes = img.bytes!;
        items.add(
          PreviewItem(
            image: MemoryImage(bytes),
            load: () async => bytes,
            filename: '号外-${DateTime.now().millisecondsSinceEpoch}.jpg',
          ),
        );
      } else {
        final name = img.name!;
        items.add(
          PreviewItem(
            image: CachedImageProvider(widget.api, name),
            load: () => loadImageBytes(widget.api, name),
            filename: '号外-$name',
          ),
        );
      }
    }
    showImagePreview(context, items, index);
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final body = _body.text.trim();
    final source = _source.text.trim();
    final links = _currentLinks();
    if (title.isEmpty) {
      setState(() => _titleError = '标题不能为空');
      return;
    }
    if (links == null) {
      _snack('链接格式有误');
      return;
    }
    final times = _currentTimes();
    final invalid = validateBlockDraft(
      title: title,
      body: body,
      source: source,
      times: times,
      links: links,
      images: _images.map((e) => e.name ?? 'pending').toList(),
    );
    if (invalid != null) {
      _snack(invalid);
      return;
    }

    final id = widget.block?.id;
    final entry = id == null ? null : boardStore.entryOf(id);
    final mine = entry == null || isOwnBlock(entry);
    final cloud = widget.cloud;
    final onBothSides =
        cloud == null && id != null && mine && entry != null && entry.uploaded;

    // 已经在云端的那条：先问清这次修改落到哪边（设置里可设默认）
    final preset = defaultActions.overwriteAction;
    var target = switch (preset) {
      EditTarget.ask => 'sync',
      EditTarget.both => 'sync',
      EditTarget.cloud => 'cloud',
      EditTarget.local => 'local',
    };
    if (onBothSides && preset == EditTarget.ask) {
      final picked = await showAppChoiceDialog<String>(
        context: context,
        title: '如何修改？',
        choices: const [
          AppChoice(value: 'sync', label: '同步修改', icon: Icons.sync_rounded),
          AppChoice(
            value: 'cloud',
            label: '仅将修改应用于云端',
            icon: Icons.cloud_upload_outlined,
          ),
          AppChoice(
            value: 'local',
            label: '仅将修改应用于本地',
            icon: Icons.smartphone_outlined,
          ),
        ],
      );
      if (picked == null) {
        if (mounted) _snack('已取消保存');
        return;
      }
      target = picked;
    }

    setState(() => _saving = true);
    try {
      // 图片先写进本地图片库，拿到内容哈希文件名再存公告
      final names = <String>[];
      for (final img in _images) {
        if (img.isLocal) {
          names.add(await ImageStore.instance.saveLocal(img.bytes!));
        } else {
          names.add(img.name!);
        }
      }

      if (_isNew) {
        await boardStore.create(
          title: title,
          body: body,
          times: times,
          images: names,
          source: source,
          links: links,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      // 云端公告在线编辑：只改这一个群里的那一条，作者仍是发布人
      if (cloud != null) {
        await syncEngine.editCloudBlock(
          Block(
            id: cloud.remoteId,
            title: title,
            body: body,
            times: times,
            images: names,
            source: source,
            links: links,
          ),
          remoteId: cloud.remoteId,
          groupId: cloud.groupId,
          baseVersion: cloud.version,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      final before = entry?.block;
      await boardStore.update(
        id!,
        expectedUpdatedAt: _originalUpdatedAt,
        title: title,
        body: body,
        times: times,
        images: names,
        source: source,
        links: links,
      );

      if (!onBothSides) {
        if (!mounted) return;
        Navigator.of(context).pop(true);
        return;
      }

      switch (target) {
        case 'sync':
          try {
            await syncEngine.pushEdit(id);
          } on ApiException catch (e) {
            if (mounted) _snack('已保存到本机，云端同步失败：${e.message}');
          }
        case 'cloud':
          try {
            await syncEngine.editCloudOnly(id, before!);
          } on ApiException catch (e) {
            if (mounted) _snack('云端同步失败：${e.message}');
          }
        case 'local':
          await syncEngine.editLocalOnly(id);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on BoardConflictException {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack('这条公告刚被改过，请返回重新打开');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack('保存失败：$e');
    }
  }

  Future<void> _delete() async {
    final block = widget.block!;
    final cloud = widget.cloud;

    // 云端公告：所有人都有权删，但删掉后整个群都看不到，先确认
    if (cloud != null) {
      final ok = await showAppConfirm(
        context,
        title: '删除这条云端公告？',
        message: '删除后群里的所有人都看不到',
        confirmLabel: '删除',
        destructive: true,
      );
      if (!ok || !mounted) return;
      setState(() => _saving = true);
      try {
        await syncEngine.deleteCloudBlock(
          remoteId: cloud.remoteId,
          groupId: cloud.groupId,
          baseVersion: cloud.version,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
      } catch (e) {
        if (!mounted) return;
        setState(() => _saving = false);
        _snack('删除失败：$e');
      }
      return;
    }

    final entry = boardStore.entryOf(block.id);
    final mine = entry == null || isOwnBlock(entry);
    final onBothSides = mine && entry != null && entry.uploaded;

    if (!onBothSides) {
      final ok = await showAppConfirm(
        context,
        title: '删除这条公告？',
        confirmLabel: '删除',
        destructive: true,
      );
      if (!ok || !mounted) return;
      setState(() => _saving = true);
      try {
        if (mine) {
          await syncEngine.deleteBlock(block.id);
        } else {
          await syncEngine.deleteLocalOnly(block.id);
        }
        if (!mounted) return;
        Navigator.of(context).pop(true);
      } catch (e) {
        if (!mounted) return;
        setState(() => _saving = false);
        _snack('删除失败：$e');
      }
      return;
    }

    // 删除落到哪边：设置里可设默认，默认每次询问
    final preset = defaultActions.deleteAction;
    var choice = switch (preset) {
      EditTarget.ask => null,
      EditTarget.both => 'both',
      EditTarget.cloud => 'cloud',
      EditTarget.local => 'local',
    };
    if (choice == null) {
      final picked = await showAppChoiceDialog<String>(
        context: context,
        title: '如何删除？',
        choices: const [
          AppChoice(
            value: 'both',
            label: '同步删除',
            icon: Icons.delete_outline,
            destructive: true,
          ),
          AppChoice(
            value: 'cloud',
            label: '仅删除云端',
            icon: Icons.cloud_off_outlined,
          ),
          AppChoice(
            value: 'local',
            label: '仅删除本地',
            icon: Icons.smartphone_outlined,
          ),
        ],
      );
      if (picked == null) return;
      choice = picked;
    }

    setState(() => _saving = true);
    try {
      switch (choice) {
        case 'both':
          await syncEngine.deleteBoth(block.id);
        case 'cloud':
          await syncEngine.deleteCloudOnly(block.id);
        case 'local':
          await syncEngine.deleteLocalOnly(block.id);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack('删除失败：$e');
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (!_dirty) {
          Navigator.of(context).pop();
          return;
        }
        final leave = await showAppConfirm(
          context,
          title: '放弃修改？',
          confirmLabel: '放弃',
          cancelLabel: '继续编辑',
          destructive: true,
        );
        if (leave && mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isNew ? '新建公告' : '编辑公告'),
          actions: [
            if (!_isNew)
              IconButton(
                tooltip: '删除',
                icon: Icon(
                  Icons.delete_outline,
                  size: 22,
                  color: colors.danger,
                ),
                onPressed: _saving ? null : _delete,
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            children: [
              const AppLabel('标题'),
              TextField(
                controller: _title,
                maxLength: 40,
                textInputAction: TextInputAction.next,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: colors.title,
                ),
                onChanged: (value) {
                  if (_titleError != null && value.trim().isNotEmpty) {
                    setState(() => _titleError = null);
                  } else if (_titleError == null && value.trim().length >= 32) {
                    setState(() {});
                  }
                },
                buildCounter:
                    (
                      context, {
                      required currentLength,
                      required isFocused,
                      required maxLength,
                    }) {
                      if (currentLength < 32) return const SizedBox.shrink();
                      return Text(
                        '$currentLength/$maxLength',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.meta.withValues(alpha: 0.7),
                        ),
                      );
                    },
                decoration: const InputDecoration(
                  counterText: '',
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
              if (_titleError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    _titleError!,
                    style: TextStyle(fontSize: 12, color: colors.danger),
                  ),
                ),
              const SizedBox(height: 20),
              const AppLabel('内容'),
              TextField(
                controller: _body,
                minLines: 10,
                maxLines: null,
                maxLength: maxBodyRunes,
                // maxLength 按字形簇计数；这里显示真正的码点数
                buildCounter:
                    (
                      context, {
                      required currentLength,
                      required isFocused,
                      required maxLength,
                    }) => Text(
                      '${_body.text.runes.length}/$maxBodyRunes',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.meta.withValues(alpha: 0.7),
                      ),
                    ),
                keyboardType: TextInputType.multiline,
                style: TextStyle(fontSize: 15, height: 1.6, color: colors.body),
                decoration: const InputDecoration(
                  filled: false,
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 20),
              const AppLabel('时间'),
              for (var i = 0; i < _entries.length; i++) _timeEntry(i),
              if (_entries.length > 1)
                _addRow(
                  key: 'add_time',
                  onPressed: _entries.length < maxTimes ? _addTime : null,
                ),
              const SizedBox(height: 12),
              const _SectionLabel('附加'),
              const SizedBox(height: 8),
              const AppLabel('出处'),
              _InputBox(controller: _source, maxLength: 40),
              const SizedBox(height: 12),
              const AppLabel('相关链接'),
              for (var i = 0; i < _linkEntries.length; i++) _linkEntry(i),
              if (_linkEntries.length > 1)
                _addRow(
                  key: 'add_link',
                  onPressed: _linkEntries.length < 10 ? _addLink : null,
                ),
              const SizedBox(height: 8),
              const AppLabel('图片'),
              _ImageEditor(
                api: widget.api,
                images: _images,
                picking: _picking,
                onAdd: _pickImage,
                onRemove: _removeImage,
                onPreview: _previewImage,
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                backgroundColor: colors.primaryButton,
                foregroundColor: colors.primaryButtonFg,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _saving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primaryButtonFg,
                      ),
                    )
                  : const Text('保存', style: TextStyle(fontSize: 16)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _timeEntry(int index) {
    final entry = _entries[index];
    final number = index + 1;
    final colors = AppColors.of(context);
    final removable = _entries.length > 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: _InputBox(
                controller: entry.note,
                hint: _entries.length > 1 ? '时间说明$number' : '时间说明',
                maxLength: 30,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Column(
              children: [
                Row(
                  children: [
                    _TimeTypeToggle(
                      key: ValueKey('time_type_$index'),
                      isRange: entry.isRange,
                      onChanged: (v) => _setRange(index, v),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _TimePickerBox(
                        value: entry.start,
                        onTap: () => _pickTime(index, isStart: true),
                      ),
                    ),
                  ],
                ),
                if (entry.isRange) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.only(left: 38),
                    child: _TimePickerBox(
                      value: entry.end,
                      onTap: () => _pickTime(index, isStart: false),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 32,
            child: IconButton(
              key: ValueKey(removable ? 'remove_time_$index' : 'add_time'),
              onPressed: removable
                  ? () => _removeTime(index)
                  : (_entries.length < maxTimes ? _addTime : null),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 44),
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

  Widget _linkEntry(int index) {
    final entry = _linkEntries[index];
    final number = index + 1;
    final colors = AppColors.of(context);
    final removable = _linkEntries.length > 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: _InputBox(
                controller: entry.text,
                hint: _linkEntries.length > 1 ? '链接说明$number' : '链接说明',
                maxLength: 20,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: _InputBox(
                controller: entry.url,
                hint: '链接',
                maxLength: 1000,
                keyboardType: TextInputType.url,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 32,
            child: IconButton(
              key: ValueKey(removable ? 'remove_link_$index' : 'add_link'),
              onPressed: removable
                  ? () => _removeLink(index)
                  : (_linkEntries.length < 10 ? _addLink : null),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 44),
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

  // 多值输入行下方的“+”单独占一行，和上面的“−”同一列
  Widget _addRow({required String key, VoidCallback? onPressed}) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          const Spacer(),
          SizedBox(
            width: 32,
            height: 44,
            child: IconButton(
              key: ValueKey(key),
              onPressed: onPressed,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 44),
              icon: Icon(Icons.add, size: 20, color: colors.meta),
            ),
          ),
        ],
      ),
    );
  }
}

// 编辑页里的一条相关链接
class _LinkEntry {
  _LinkEntry({String text = '', String url = ''})
    : text = TextEditingController(text: text),
      url = TextEditingController(text: url);

  final TextEditingController text;
  final TextEditingController url;

  void dispose() {
    text.dispose();
    url.dispose();
  }
}

class _ImageEditor extends StatelessWidget {
  const _ImageEditor({
    required this.api,
    required this.images,
    required this.picking,
    required this.onAdd,
    required this.onRemove,
    required this.onPreview,
  });

  final Api api;
  final List<_EditorImage> images;
  final bool picking;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;
  final void Function(int index) onPreview;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < images.length; i++)
          SizedBox(
            width: 88,
            height: 88,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => onPreview(i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: _thumbnail(context, images[i]),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Semantics(
                    button: true,
                    label: '移除图片',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onRemove(i),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: const BoxDecoration(
                                color: Color(0xB3000000),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close,
                                size: 15,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (images.length < 9)
          GestureDetector(
            onTap: picking ? null : onAdd,
            child: Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.divider),
                color: colors.imagePlaceholder,
              ),
              child: picking
                  ? const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 24,
                      color: colors.meta,
                    ),
            ),
          ),
      ],
    );
  }

  Widget _thumbnail(BuildContext context, _EditorImage img) {
    final colors = AppColors.of(context);
    if (img.isLocal) {
      return Image.memory(
        img.bytes!,
        fit: BoxFit.cover,
        cacheWidth: 260,
        errorBuilder: (_, _, _) => Container(
          color: colors.imagePlaceholder,
          alignment: Alignment.center,
          child: Icon(
            Icons.broken_image_outlined,
            size: 20,
            color: colors.meta,
          ),
        ),
      );
    }
    return CachedImage(
      api: api,
      name: img.name!,
      fit: BoxFit.cover,
      cacheWidth: 260,
    );
  }
}

// 编辑页里的图片：remote 是服务端文件名，local 是还没上传的内存图片
class _EditorImage {
  const _EditorImage.remote(this.name) : bytes = null;
  const _EditorImage.local(this.bytes) : name = null;

  final String? name;
  final Uint8List? bytes;

  bool get isLocal => name == null;
}

// 编辑页里的一个时间：说明输入框 + 开始/结束时间 + 自己的点/段类型
class _TimeEntry {
  _TimeEntry({
    required this.note,
    required this.start,
    required this.end,
    required this.isRange,
  });

  final TextEditingController note;
  DateTime start;
  DateTime end;
  bool isRange;

  void dispose() => note.dispose();
}

// 紧凑的“点/段”切换：点一下在时间点和时间段之间切换
class _TimeTypeToggle extends StatelessWidget {
  const _TimeTypeToggle({
    super.key,
    required this.isRange,
    required this.onChanged,
  });

  final bool isRange;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: isRange ? '时间段，点击切换为时间点' : '时间点，点击切换为时间段',
      child: Semantics(
        button: true,
        label: isRange ? '时间类型：时间段' : '时间类型：时间点',
        child: Material(
          color: colors.imagePlaceholder,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onChanged(!isRange),
            child: Container(
              width: 32,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isRange
                      ? primary.withValues(alpha: 0.55)
                      : colors.divider,
                ),
              ),
              child: Text(
                isRange ? '段' : '点',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isRange ? FontWeight.w600 : FontWeight.w400,
                  color: isRange ? primary : colors.meta,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// 附加信息用浅色输入框；空字段的提示文字要淡
class _InputBox extends StatelessWidget {
  const _InputBox({
    required this.controller,
    this.hint,
    this.maxLength,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String? hint;
  final int? maxLength;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return TextField(
      controller: controller,
      maxLength: maxLength,
      maxLines: 1,
      keyboardType: keyboardType,
      style: TextStyle(fontSize: 15, color: colors.title),
      decoration: InputDecoration(counterText: '', hintText: hint),
    );
  }
}

class _TimePickerBox extends StatelessWidget {
  const _TimePickerBox({required this.value, required this.onTap});

  final DateTime value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: colors.imagePlaceholder,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            Icon(Icons.schedule, size: 14, color: colors.meta),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                formatEditorTime(value),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.title),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.of(context).title,
      ),
    );
  }
}
