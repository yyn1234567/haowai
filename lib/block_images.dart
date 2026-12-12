import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'image_store.dart';
import 'image_preview.dart';

// 公告图片：单张按完整比例，多张横向缩略图。
class BlockImages extends StatelessWidget {
  const BlockImages({
    super.key,
    required this.api,
    required this.names,
    this.dimmed = false,
    this.onTap,
    this.singleImageMaxHeight,
  });

  final Api api;
  final List<String> names;
  final bool dimmed;
  final void Function(int index)? onTap;

  // 单图最大高度：列表里压低图片，避免竖图把一条公告拉满屏
  final double? singleImageMaxHeight;

  @override
  Widget build(BuildContext context) {
    if (names.isEmpty) return const SizedBox.shrink();
    final content = _build(context);
    return dimmed ? Opacity(opacity: 0.55, child: content) : content;
  }

  Widget _build(BuildContext context) {
    if (names.length == 1) {
      final image = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CachedImage(
          api: api,
          name: names[0],
          width: double.infinity,
          fit: singleImageMaxHeight == null ? BoxFit.fitWidth : BoxFit.cover,
          cacheWidth: 1000,
          placeholderHeight: 180,
        ),
      );
      return _tappable(
        0,
        singleImageMaxHeight == null
            ? image
            : ConstrainedBox(
                constraints: BoxConstraints(maxHeight: singleImageMaxHeight!),
                child: image,
              ),
      );
    }
    return SizedBox(
      height: 110,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: names.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => _tappable(
          i,
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: CachedImage(
              api: api,
              name: names[i],
              width: 110,
              height: 110,
              fit: BoxFit.cover,
              cacheWidth: 320,
            ),
          ),
        ),
      ),
    );
  }

  Widget _tappable(int index, Widget child) {
    final tap = onTap;
    if (tap == null) return child;
    return GestureDetector(onTap: () => tap(index), child: child);
  }
}

void showBlockImagePreview(
  BuildContext context,
  Api api,
  List<String> names,
  int initial,
) {
  final items = [
    for (final name in names)
      PreviewItem(
        image: CachedImageProvider(api, name),
        load: () => loadImageBytes(api, name),
        filename: '号外-$name',
      ),
  ];
  unawaited(showImagePreview(context, items, initial));
}
