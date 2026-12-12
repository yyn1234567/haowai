import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:haowai/board_store.dart';
import 'package:haowai/cloud_page.dart';
import 'package:haowai/cloud_store.dart';
import 'package:haowai/model.dart';
import 'package:haowai/sync_engine.dart';
import 'package:haowai/theme.dart';

Block _b(String id, String title, int start) => Block(
  id: id,
  title: title,
  body: '',
  times: [BlockTime(start: start)],
);

CloudEntry _live(Block block) => CloudEntry(
  id: block.id,
  block: block,
  version: 2,
  updatedAt: 100,
  updatedBy: 'srv',
  deleted: false,
  groupId: 'public',
  authorId: 'other',
  author: '别人',
);

CloudEntry _tombstone(String id) => CloudEntry(
  id: id,
  block: null,
  version: 3,
  updatedAt: 200,
  updatedBy: 'srv',
  deleted: true,
  groupId: 'public',
  authorId: 'other',
);

Future<void> _pump(
  WidgetTester tester,
  List<CloudItem> items, {
  List<ConflictCopy> conflicts = const [],
  Set<String> hiddenIds = const {},
  VoidCallback? onOpenHidden,
}) async {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: darkTheme,
      home: Scaffold(
        body: CloudPage(
          items: items,
          nowSec: 9000,
          onRefresh: () async {},
          onOpen: (_) {},
          onOpenHidden: onOpenHidden ?? () {},
          hiddenIds: hiddenIds,
          groupNameOf: (_) => '',
          conflicts: conflicts,
          onClearConflicts: () async {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('云端页展示新、改、冲突、删和冲突记录', (tester) async {
    final added = _live(_b('a1', '新增公告', 1000));
    final modified = _live(_b('b1', '改过的公告', 2000));
    final conflict = _live(_b('c1', '冲突公告', 3000));
    final removed = _tombstone('d1');

    await _pump(
      tester,
      [
        CloudItem(tag: CloudTag.added, entry: added),
        CloudItem(
          tag: CloudTag.modified,
          entry: modified,
          local: _b('b1', '旧内容', 2000),
        ),
        CloudItem(
          tag: CloudTag.conflict,
          entry: conflict,
          local: _b('c1', '我的内容', 3000),
        ),
        CloudItem(
          tag: CloudTag.removed,
          entry: removed,
          local: _b('d1', '被删的公告', 4000),
        ),
      ],
      conflicts: [
        ConflictCopy(
          time: DateTime(2026, 12, 10, 10).millisecondsSinceEpoch,
          block: _b('e1', '冲突副本', 1000),
          reason: '云端版本更新',
        ),
      ],
    );

    expect(find.text('新增公告'), findsOneWidget);
    expect(find.text('改过的公告'), findsOneWidget);
    expect(find.text('冲突公告'), findsOneWidget);
    expect(find.text('被删的公告'), findsOneWidget);
    expect(find.text('新'), findsOneWidget);
    expect(find.text('改'), findsOneWidget);
    expect(find.text('删'), findsOneWidget);
    expect(find.text('冲突'), findsOneWidget);
    expect(find.text('冲突记录'), findsOneWidget);
    expect(find.text('冲突副本'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('隐藏的公告不出现在云端页，隐按钮能进隐藏页', (tester) async {
    var opened = false;
    await _pump(
      tester,
      [CloudItem(tag: CloudTag.added, entry: _live(_b('a1', '藏起来的公告', 1000)))],
      hiddenIds: const {'a1'},
      onOpenHidden: () => opened = true,
    );

    expect(find.text('藏起来的公告'), findsNothing);
    expect(find.text('云端没有新内容'), findsOneWidget);
    await tester.tap(find.text('隐'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('云端页为空时给出提示', (tester) async {
    await _pump(tester, const []);
    expect(find.text('云端没有新内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
