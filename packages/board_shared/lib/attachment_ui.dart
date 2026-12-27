import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'attachment.dart';

void _error(BuildContext context, Object e, AttachmentActions actions) {
  final message = switch (e) {
    PlatformException() => e.message,
    _ => actions.errorMessage(e),
  };
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message ?? '附件操作失败')));
}

class AttachmentEditor extends StatefulWidget {
  const AttachmentEditor({
    super.key,
    required this.files,
    required this.actions,
    required this.onChanged,
  });
  final AttachmentActions actions;
  final List<Attachment> files;
  final ValueChanged<List<Attachment>> onChanged;
  @override
  State<AttachmentEditor> createState() => _AttachmentEditorState();
}

class _AttachmentEditorState extends State<AttachmentEditor> {
  bool picking = false;
  @override
  void initState() {
    super.initState();
    widget.actions.draft(this, widget.files);
  }

  @override
  void dispose() {
    widget.actions.draft(this, null);
    super.dispose();
  }

  void change(List<Attachment> files) {
    widget.actions.draft(this, files);
    widget.onChanged(files);
  }

  Future<void> pick() async {
    setState(() => picking = true);
    try {
      final picked = await widget.actions.pick(
        maxAttachments - widget.files.length,
      );
      if (!mounted || picked.isEmpty) return;
      final files = [...widget.files];
      for (final file in picked) {
        if (!files.any((f) => f.id == file.id) &&
            files.length < maxAttachments) {
          files.add(file);
        }
      }
      change(files);
    } catch (e) {
      if (mounted) _error(context, e, widget.actions);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          const Icon(Icons.attach_file, size: 18),
          const SizedBox(width: 6),
          const Text('附件'),
          const Spacer(),
          if (widget.files.length < maxAttachments)
            IconButton(
              onPressed: picking ? null : pick,
              icon: const Icon(Icons.add),
              tooltip: '添加附件',
            ),
        ],
      ),
      AttachmentList(
        files: widget.files,
        actions: widget.actions,
        onRemove: (file) => change([...widget.files]..remove(file)),
      ),
    ],
  );
}

class AttachmentList extends StatelessWidget {
  const AttachmentList({
    super.key,
    required this.files,
    required this.actions,
    this.onRemove,
  });
  final AttachmentActions actions;
  final List<Attachment> files;
  final ValueChanged<Attachment>? onRemove;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final file in files)
        _FileRow(
          actions: actions,
          key: ValueKey(file),
          file: file,
          onRemove: onRemove,
        ),
    ],
  );
}

class _FileRow extends StatefulWidget {
  const _FileRow({
    super.key,
    required this.file,
    required this.actions,
    this.onRemove,
  });
  final AttachmentActions actions;
  final Attachment file;
  final ValueChanged<Attachment>? onRemove;
  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool ready = false;
  bool busy = false;
  double? progress;
  @override
  void initState() {
    super.initState();
    widget.actions
        .cached(widget.file)
        .then((value) {
          if (mounted && value) setState(() => ready = true);
        })
        .catchError((_) {});
  }

  Future<void> handle(bool save) async {
    if (busy) return;
    setState(() {
      busy = true;
      progress = null;
    });
    try {
      final file = await widget.actions.download(widget.file, (p) {
        if (mounted && (progress == null || p - progress! >= 0.01)) {
          setState(() => progress = p);
        }
      });
      if (!mounted) return;
      final open = ready || save;
      setState(() => ready = true);
      if (open) await widget.actions.open(widget.file, file, save: save);
    } catch (e) {
      if (mounted) _error(context, e, widget.actions);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final size = file.size;
    final icon = switch (file.name.split('.').last.toLowerCase()) {
      'pdf' => Icons.picture_as_pdf_outlined,
      'zip' || 'rar' || '7z' => Icons.folder_zip_outlined,
      'xlsx' || 'xls' || 'csv' => Icons.table_chart_outlined,
      'jpg' || 'jpeg' || 'png' || 'webp' => Icons.image_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      onTap: () => handle(false),
      onLongPress: () => handle(true),
      leading: Icon(icon),
      title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        size >= 1048576
            ? '${(size / 1048576).toStringAsFixed(2)} MB'
            : size >= 1024
            ? '${(size / 1024).toStringAsFixed(1)} KB'
            : '$size B',
      ),
      trailing: busy
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(value: progress, strokeWidth: 2),
            )
          : widget.onRemove != null
          ? IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => widget.onRemove!(file),
            )
          : Icon(ready ? Icons.check_rounded : Icons.download_outlined),
    );
  }
}
