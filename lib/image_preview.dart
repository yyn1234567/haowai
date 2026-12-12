import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'native.dart';

// 预览项：图片 provider + 保存时取原图字节的方法 + 保存文件名
class PreviewItem {
  const PreviewItem({
    required this.image,
    required this.load,
    required this.filename,
  });

  final ImageProvider image;
  final Future<Uint8List> Function() load;
  final String filename;
}

Future<void> showImagePreview(
  BuildContext context,
  List<PreviewItem> items,
  int initial,
) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (_) => ImagePreviewDialog(items: items, initial: initial),
  );
}

class ImagePreviewDialog extends StatefulWidget {
  const ImagePreviewDialog({
    super.key,
    required this.items,
    required this.initial,
  });

  final List<PreviewItem> items;
  final int initial;

  @override
  State<ImagePreviewDialog> createState() => _ImagePreviewDialogState();
}

class _ImagePreviewDialogState extends State<ImagePreviewDialog> {
  late final PageController _controller;
  late int _index;
  bool _saving = false;
  bool _zoomed = false;
  String? _hint;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    _index = widget.initial;
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final item = widget.items[_index];
      final bytes = await item.load();
      final r = await Native.saveImage(bytes, item.filename);
      if (!mounted) return;
      if (r == 'ok') {
        _showHint('图片已保存');
      } else if (r != 'cancelled') {
        _showHint('保存失败：$r');
      }
    } on NativeException catch (e) {
      if (mounted) _showHint('保存失败：${e.message}');
    } catch (e) {
      if (mounted) _showHint('保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showHint(String msg) {
    _hintTimer?.cancel();
    setState(() => _hint = msg);
    _hintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            physics: _zoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (context, i) => _ZoomableImage(
              item: widget.items[i],
              onZoomChanged: (z) {
                if (i == _index && z != _zoomed) setState(() => _zoomed = z);
              },
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '保存到本地',
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.download_outlined,
                          color: Colors.white,
                        ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ],
            ),
          ),
          if (widget.items.length > 1)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 24,
              left: 0,
              right: 0,
              child: Center(
                child: Text(
                  '${_index + 1} / ${widget.items.length}',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ),
          if (_hint != null)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 72,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC000000),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _hint!,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// 双指缩放；双击在 1x / 2.5x 之间切换。放大后暂停翻页，先拖动看图
class _ZoomableImage extends StatefulWidget {
  const _ZoomableImage({required this.item, required this.onZoomChanged});

  final PreviewItem item;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  final _transform = TransformationController();
  Offset _doubleTapAt = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_handleTransform);
  }

  @override
  void dispose() {
    _transform.removeListener(_handleTransform);
    _transform.dispose();
    super.dispose();
  }

  void _handleTransform() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    widget.onZoomChanged(zoomed);
    if (mounted) setState(() {});
  }

  void _toggleZoom() {
    if (_zoomed) {
      _transform.value = Matrix4.identity();
      return;
    }
    const scale = 2.5;
    final p = _doubleTapAt;
    _transform.value = Matrix4.identity()
      ..translateByDouble(-p.dx * (scale - 1), -p.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 4,
        panEnabled: _zoomed,
        onInteractionEnd: (_) {
          if (_transform.value.getMaxScaleOnAxis() <= 1.01) {
            _transform.value = Matrix4.identity();
          }
        },
        child: Image(
          image: widget.item.image,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return Container(
              alignment: Alignment.center,
              child: const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white54,
                ),
              ),
            );
          },
          errorBuilder: (_, _, _) => Container(
            alignment: Alignment.center,
            child: const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 40,
            ),
          ),
        ),
      ),
    );
  }
}
