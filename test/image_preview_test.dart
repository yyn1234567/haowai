import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/image_preview.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

PreviewItem _item() => PreviewItem(
  image: MemoryImage(_png),
  load: () async => Uint8List.fromList(_png),
  filename: 'test.png',
);

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: ImagePreviewDialog(items: [_item()], initial: 0)),
    ),
  );
  await tester.pumpAndSettle();
}

double _scale(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(
    find.byType(InteractiveViewer),
  );
  return viewer.transformationController!.value.getMaxScaleOnAxis();
}

void main() {
  testWidgets('双击图片放大，再双击还原', (tester) async {
    await _pump(tester);
    final target = find.byType(Image).first;

    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(_scale(tester), closeTo(2.5, 0.01));

    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(_scale(tester), closeTo(1, 0.01));
  });

  testWidgets('双指可以放大图片', (tester) async {
    await _pump(tester);
    final center = tester.getCenter(find.byType(InteractiveViewer));
    final a = await tester.startGesture(center + const Offset(-30, 0));
    final b = await tester.startGesture(center + const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await a.moveBy(const Offset(-80, 0));
    await b.moveBy(const Offset(80, 0));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(_scale(tester), greaterThan(1.2));
  });
}
