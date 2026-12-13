import 'dart:convert';
import 'dart:io';

import 'package:cljd_icare/datafriend_widgets.dart' as df;
import 'package:cljd_icare/friend_view_overlay.dart';
import 'package:cljd_icare/task_actions.dart';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/task_drag.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/todo-list.dart'
    as friends;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';

void main() {
  late Directory directory;
  late IcareStore owner, replica;
  late ScrollController viewerScroll;
  late List<int> ids;
  final date = IcareStore.today();
  void replicate() =>
      replica.database.importEntities(owner.database.exportEntities());
  setUp(() {
    directory = Directory.systemTemp.createTempSync('icare-live-rows-');
    owner = IcareStore(
      '${directory.path}/owner',
      'live-rows',
      libraryPath: library,
    );
    replica = IcareStore(
      '${directory.path}/replica',
      'live-rows',
      libraryPath: library,
    );
    ids = [for (var i = 0; i < 4; i++) owner.addTask('Task $i', date)];
    owner.ensureAddRow(date);
    owner.ensureMainListDay(date);
    owner.publishMainListLayout(400, 0, 1);
    viewerScroll = ScrollController();
    replicate();
  });
  tearDown(() {
    viewerScroll.dispose();
    owner.close();
    replica.close();
    directory.deleteSync(recursive: true);
  });
  Future<void> mount(WidgetTester tester) async {
    addTearDown(() async => tester.pumpWidget(const SizedBox()));
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(child: tasks.day_view(owner, date, false) as Widget),
              Expanded(
                child: FriendContent(
                  store: replica,
                  child: FriendTaskDrag(
                    store: replica,
                    scrollController: viewerScroll,
                    dragBuilder: (id) => replica.read(id, 'group') == 'add'
                        ? friends.insertion_row(replica, id) as Widget
                        : friends.task_view(
                                owner,
                                replica,
                                'owner',
                                id,
                                replica.read(id, 'id'),
                              )
                              as Widget,
                    child: df.widget(
                      replica,
                      replica.mainListRowsQuery(),
                      (rows) => CustomScrollView(
                        controller: viewerScroll,
                        slivers: [
                          const SliverToBoxAdapter(child: SizedBox(height: 40)),
                          FriendTaskReorderableList(
                            taskIds: rows.map((row) => row.id),
                            scrollController: viewerScroll,
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              return FriendTaskDragRow(
                                key: ValueKey(row.id),
                                taskId: row.id,
                                child: df.field(row, Attribute.group) == 'add'
                                    ? friends.insertion_row(replica, row.id)
                                          as Widget
                                    : friends.task_view(
                                            owner,
                                            replica,
                                            'owner',
                                            row.id,
                                            df.field(row, Attribute.id),
                                          )
                                          as Widget,
                              );
                            },
                          ),
                          const SliverToBoxAdapter(
                            child: SizedBox(height: 1000),
                          ),
                        ],
                      ),
                      orderBy: Attribute.order,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder remoteText(String text) => find
      .descendant(of: find.byType(FriendTaskDrag), matching: find.text(text))
      .last;
  Future<void> frames(
    WidgetTester tester,
    int count, {
    bool sync = true,
  }) async {
    for (var i = 0; i < count; i++) {
      if (sync) replicate();
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets(
    'unfinished adder text reaches a separate friend replica before Return',
    (tester) async {
      await mount(tester);
      final entry = find.descendant(
        of: find.byType(AddTaskTextField),
        matching: find.byType(TextField),
      );
      for (final text in ['H', 'He', 'Hello', 'Hell', '', 'Hello friend']) {
        await tester.enterText(entry, text);
        replicate();
        await tester.pump();
        expect(replica.read(replica.ensureAddRow(date), 'title'), text);
        if (text.isNotEmpty) expect(remoteText(text), findsOneWidget);
        expect(replica.ids(replica.tasksQuery()), hasLength(4));
      }
      await tester.enterText(entry, 'Hello friend\n');
      await tester.pump();
      replicate();
      await tester.pump();
      expect(remoteText('Hello friend'), findsOneWidget);
      expect(replica.ids(replica.tasksQuery()), hasLength(5));
      expect(owner.read(owner.ensureAddRow(date), 'title'), '');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'live reorder streams both axes and gaps, interpolates packets and settles into durable order',
    (tester) async {
      await mount(tester);
      final before = tester.getTopLeft(remoteText('Task 0'));
      final secondBefore = tester.getTopLeft(remoteText('Task 1'));
      final handle = find
          .descendant(
            of: find.byType(TaskDragPublisher),
            matching: find.byType(TaskCheckbox),
          )
          .first;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(24, 24));
      await frames(tester, 5);
      await gesture.moveBy(const Offset(36, 170));
      await frames(tester, 2);
      final wire = jsonDecode(owner.read(0, 'taskDrag') as String) as Map;
      expect(wire['task'], ids.first);
      expect(wire['x'] as num, greaterThan(30));
      expect(wire['y'] as num, greaterThan(100));
      expect(owner.ids(owner.mainListRowsQuery(), 'order').first, ids.first);
      final early = tester.getTopLeft(remoteText('Task 0'));
      await frames(tester, 3, sync: false); // Motion continues between packets.
      final later = tester.getTopLeft(remoteText('Task 0'));
      expect(later.dx, greaterThan(early.dx));
      expect(later.dy, greaterThan(early.dy));
      await frames(tester, 24);
      final floating = tester.getTopLeft(remoteText('Task 0'));
      expect(floating.dx, greaterThan(before.dx + 30));
      expect(floating.dy, greaterThan(before.dy + 100));
      expect(
        tester.getTopLeft(remoteText('Task 1')).dy,
        lessThan(secondBefore.dy - 30),
      );

      viewerScroll.jumpTo(30);
      await frames(tester, 1, sync: false);
      expect(
        tester.getTopLeft(remoteText('Task 0')).dy,
        closeTo(floating.dy - 30, .2),
      );

      await gesture.up();
      var previous = tester.getTopLeft(remoteText('Task 0'));
      for (var i = 0; i < 45; i++) {
        await frames(tester, 1);
        final next = tester.getTopLeft(remoteText('Task 0'));
        expect(
          (next - previous).distance,
          lessThan(35),
          reason:
              'No jump on drop frame $i: $previous -> $next; ${replica.read(0, "taskDrag")}',
        );
        previous = next;
      }
      expect(owner.read(0, 'taskDrag'), '');
      expect(replica.read(0, 'taskDrag'), '');
      expect(
        owner.ids(owner.mainListRowsQuery(), 'order').first,
        isNot(ids.first),
      );
      expect(
        replica.ids(replica.mainListRowsQuery(), 'order'),
        owner.ids(owner.mainListRowsQuery(), 'order'),
      );
      expect(
        tester.getTopLeft(remoteText('Task 0')).dx,
        closeTo(before.dx, .1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'source autoscroll keeps drag coordinates in list space and teardown clears presence',
    (tester) async {
      for (var i = 4; i < 15; i++) {
        owner.addTask('Task $i', date);
      }
      replicate();
      await mount(tester);
      final handle = find
          .descendant(
            of: find.byType(TaskDragPublisher),
            matching: find.byType(TaskCheckbox),
          )
          .first;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(30, 50));
      await frames(tester, 15);
      double draggedY() =>
          (jsonDecode(owner.read(0, 'taskDrag') as String)['y'] as num)
              .toDouble();
      final before = draggedY();
      final publisher = tester.widget<TaskDragPublisher>(
        find.byType(TaskDragPublisher),
      );
      publisher.scrollController.jumpTo(150);
      await frames(tester, 2);
      expect(draggedY() - before, closeTo(150, .1));
      await tester.pumpWidget(const SizedBox());
      await gesture.cancel();
      await tester.pump();
      expect(owner.read(0, 'taskDrag'), '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel and dropped connections restore the durable layout', (
    tester,
  ) async {
    await mount(tester);
    final initial = tester.getTopLeft(remoteText('Task 0'));
    final handle = find
        .descendant(
          of: find.byType(TaskDragPublisher),
          matching: find.byType(TaskCheckbox),
        )
        .first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(20, 30));
    await frames(tester, 4);
    await gesture.moveBy(const Offset(50, 100));
    await frames(tester, 20);
    expect(
      tester.getTopLeft(remoteText('Task 0')).dx,
      greaterThan(initial.dx + 30),
    );
    final presence = owner.read(0, 'taskDrag') as String;
    await gesture.cancel();
    await frames(tester, 30);
    expect(owner.read(0, 'taskDrag'), '');
    expect(
      (tester.getTopLeft(remoteText('Task 0')) - initial).distance,
      lessThan(.1),
    );
    expect(owner.ids(owner.mainListRowsQuery(), 'order').first, ids.first);

    replica.set(0, 'taskDrag', presence);
    await frames(tester, 20, sync: false);
    expect(
      tester.getTopLeft(remoteText('Task 0')).dx,
      greaterThan(initial.dx + 30),
    );
    await tester.pump(const Duration(seconds: 6));
    await frames(tester, 30, sync: false);
    expect(
      (tester.getTopLeft(remoteText('Task 0')) - initial).distance,
      lessThan(.1),
    );
    final stale = jsonDecode(presence) as Map<String, dynamic>;
    stale['time'] = DateTime.now()
        .subtract(const Duration(minutes: 1))
        .millisecondsSinceEpoch;
    replica.set(0, 'taskDrag', jsonEncode(stale));
    await frames(tester, 5, sync: false);
    expect(
      (tester.getTopLeft(remoteText('Task 0')) - initial).distance,
      lessThan(.1),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
