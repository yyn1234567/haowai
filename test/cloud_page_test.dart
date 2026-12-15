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
  Map<String, String> groupNames = const {},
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
          hiddenIds: hiddenIds,
          groupNameOf: (id) => groupNames[id] ?? '',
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

  testWidgets('隐藏的公告不出现在云端页', (tester) async {
    await _pump(
      tester,
      [CloudItem(tag: CloudTag.added, entry: _live(_b('a1', '藏起来的公告', 1000)))],
      hiddenIds: const {'a1'},
    );

    expect(find.text('藏起来的公告'), findsNothing);
    expect(find.text('云端没有新内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('云端页为空时给出提示', (tester) async {
    await _pump(tester, const []);
    expect(find.text('云端没有新内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('云端公告显示群组、最新变动人、时间与创建/修改', (tester) async {
    final created = DateTime(2026, 12, 11, 9, 30);
    final modified = DateTime(2026, 12, 10, 10, 5);
    await _pump(tester, [
      CloudItem(
        tag: CloudTag.added,
        entry: _live(_b('a1', '新公告', 1000)),
        groupIds: const {'g609'},
        groupNames: const ['609'],
        changePerson: '张三',
        changeTime: created.millisecondsSinceEpoch,
        changeAction: '创建',
      ),
      CloudItem(
        tag: CloudTag.modified,
        entry: _live(_b('b1', '改过的公告', 2000)),
        local: _b('b1', '旧内容', 2000),
        groupIds: const {'public'},
        groupNames: const ['公共群组'],
        changePerson: '李四',
        changeTime: modified.millisecondsSinceEpoch,
        changeAction: '修改',
      ),
      CloudItem(
        tag: CloudTag.removed,
        entry: _tombstone('d1'),
        local: _b('d1', '被删的公告', 4000),
        groupIds: const {'public'},
        groupNames: const ['公共群组'],
        changePerson: '王五',
        changeTime: modified.millisecondsSinceEpoch,
        changeAction: '',
      ),
      CloudItem(
        tag: CloudTag.added,
        entry: _live(_b('e1', '没有变动动作', 5000)),
        groupIds: const {'g609'},
        groupNames: const ['不分组'],
        changePerson: '赵六',
        changeTime: modified.millisecondsSinceEpoch,
        changeAction: '',
      ),
    ]);

    expect(find.text('609 · 张三 · 12-11 09:30 创建'), findsOneWidget);
    expect(find.text('公共群组 · 李四 · 12-10 10:05 修改'), findsOneWidget);
    expect(find.text('公共群组 · 王五 · 云端已删除'), findsOneWidget);
    expect(find.text('不分组 · 赵六'), findsOneWidget);
    expect(find.textContaining('更新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('群筛选按公告实际所在的存活群工作', (tester) async {
    final t = DateTime(2026, 12, 10, 10).millisecondsSinceEpoch;
    await _pump(
      tester,
      [
        CloudItem(
          tag: CloudTag.added,
          entry: _live(_b('a1', '私人群公告', 1000)),
          groupIds: const {'g609'},
          groupNames: const ['609'],
          changePerson: '甲',
          changeTime: t,
          changeAction: '创建',
        ),
        CloudItem(
          tag: CloudTag.added,
          entry: _live(_b('b1', '两个群公告', 2000)),
          groupIds: const {'public', 'g609'},
          groupNames: const ['公共群组', '609'],
          changePerson: '乙',
          changeTime: t,
          changeAction: '创建',
        ),
      ],
      groupNames: const {'public': '公共群组', 'g609': '609'},
    );

    expect(find.text('私人群公告'), findsOneWidget);
    expect(find.text('两个群公告'), findsOneWidget);

    await tester.tap(find.text('公共群组'));
    await tester.pumpAndSettle();
    expect(find.text('私人群公告'), findsNothing);
    expect(find.text('两个群公告'), findsOneWidget);

    await tester.tap(find.text('609'));
    await tester.pumpAndSettle();
    expect(find.text('私人群公告'), findsOneWidget);
    expect(find.text('两个群公告'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
