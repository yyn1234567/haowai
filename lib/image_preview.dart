import 'package:board_shared/image_preview.dart' as shared;
import 'package:flutter/material.dart';

import 'native.dart';

export 'package:board_shared/image_preview.dart' show PreviewItem;

Future<void> showImagePreview(
  BuildContext context,
  List<shared.PreviewItem> items,
  int initial,
) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black,
    builder: (_) => ImagePreviewDialog(items: items, initial: initial),
  );
}

class ImagePreviewDialog extends shared.ImagePreviewDialog {
  const ImagePreviewDialog({
    super.key,
    required super.items,
    required super.initial,
  }) : super(saveImage: Native.saveImage);
}
