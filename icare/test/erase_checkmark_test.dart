import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

void main() {
  late Directory dir;
  late IcareStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-erase-check-');
    store = IcareStore(
      dir.path,
      'eraser',
      libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
    );
    store.database.edit(add: IcareStore.settingsFacts(color: 'blue'));
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  testWidgets(
    'active eraser clears regular and repeating checks on both scrolled lists',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final date = IcareStore.today();
      final ids = [for (var i = 0; i < 12; i++) store.addTask('Task $i', date)];
      store.setRepeatWeekdays(ids[7], 127);
      Finder check(int id) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is StoredTaskCheckbox && w.taskId == id,
        ),
        matching: find.byType(TaskCheckbox),
      );
      final pen = find.byKey(const ValueKey('coloring-pen'));
      for (final calendar in [false, true]) {
        store.setColor('blue');
        store.toggleTask(ids[6]);
        store.toggleTask(ids[7]);
        store.setColor('eraser');
        core.reset$BANG_(drawing.page_index, calendar ? 2 : 1);
        core.reset$BANG_(
          drawing.calendar_day,
          calendar ? 'calendar/$date' : null,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  tasks.day_view(store, date, calendar) as Widget,
                  drawing.view_for_date(store, date) as Widget,
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final scroll = tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .scrollController!;
        scroll.jumpTo(400);
        await tester.pumpAndSettle();
        final point = tester.getCenter(check(ids[6]));
        // Carrying an idle eraser over the checkbox does not erase anything.
        final carry = await tester.startGesture(tester.getCenter(pen));
        await carry.moveBy(const Offset(0, -30));
        await tester.pump();
        await carry.moveTo(point);
        await tester.pump();
        await carry.cancel();
        await tester.pumpAndSettle();
        expect(store.read(ids[6], 'done'), true);
        expect(tester.getCenter(pen), point);
        // Activation alone erases, even without a move event.
        final erase = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        expect(store.read(ids[6], 'done'), false);
        final next = tester.getCenter(check(ids[7]));
        await erase.moveTo(Offset(300, next.dy));
        await tester.pump();
        // A single fast event crosses the repeat check without landing on it.
        await erase.moveTo(Offset(30, next.dy));
        await tester.pump();
        expect(store.read(ids[7], 'done'), false);
        await erase.moveTo(Offset(300, next.dy));
        await tester.pump();
        expect(store.read(ids[7], 'done'), false);
        await erase.up();
        await tester.pumpAndSettle();
        expect(store.read(ids[6], 'color'), 'blue');
        expect(store.read(ids[7], 'color'), 'blue');
        expect(store.repeatWeekdays(ids[7]), 127);
        expect(store.ids(store.tasksQuery(date)), unorderedEquals(ids));
        expect(store.ids(store.strokesQuery()), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
      core.reset$BANG_(drawing.calendar_day, null);
      core.reset$BANG_(drawing.page_index, 0);
      store.flush();
      store.close();
      store = IcareStore(
        dir.path,
        'eraser',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      expect(store.read(ids[6], 'done'), false);
      expect(store.read(ids[7], 'done'), false);
    },
  );

  testWidgets(
    'erase targets respect page, clipping, offstage and read-only rows',
    (tester) async {
      final ids = [for (var i = 0; i < 5; i++) store.addTask('Task $i')];
      for (final id in ids) {
        store.toggleTask(id);
      }
      final scroll = ScrollController();
      var hidden = false;
      late StateSetter update;
      Widget target(int id, String? context) => StoredTaskCheckbox(
        store: store,
        taskId: id,
        checked: true,
        eraseContext: context,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return Stack(
                  children: [
                    Positioned(
                      left: 80,
                      top: 80,
                      child: Offstage(
                        offstage: hidden,
                        child: target(ids[0], 'my-list'),
                      ),
                    ),
                    Positioned(
                      left: 80,
                      top: 80,
                      child: target(ids[1], 'calendar/2031-01-01'),
                    ),
                    Positioned(left: 80, top: 80, child: target(ids[2], null)),
                    Positioned(
                      left: 0,
                      top: 300,
                      child: SizedBox(
                        width: 200,
                        height: 80,
                        child: SingleChildScrollView(
                          controller: scroll,
                          child: Column(
                            children: [
                              target(ids[3], 'my-list'),
                              const SizedBox(height: 150),
                              target(ids[4], 'my-list'),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const point = Offset(93, 93);
      expect(eraseTaskCheckmarks(store, 'home', point), 0);
      expect(eraseTaskCheckmarks(store, 'my-list', point), 1);
      expect(store.read(ids[0], 'done'), false);
      expect(store.read(ids[1], 'done'), true);
      expect(store.read(ids[2], 'done'), true);
      store.toggleTask(ids[0]);
      update(() => hidden = true);
      await tester.pumpAndSettle();
      expect(eraseTaskCheckmarks(store, 'my-list', point), 0);
      Finder last = find.byWidgetPredicate(
        (w) => w is StoredTaskCheckbox && w.taskId == ids[4],
      );
      final clipped = tester.getCenter(last);
      expect(eraseTaskCheckmarks(store, 'my-list', clipped), 0);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(eraseTaskCheckmarks(store, 'my-list', tester.getCenter(last)), 1);
      expect(store.read(ids[4], 'done'), false);
      expect(store.read(ids[3], 'done'), true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
      expect(eraseTaskCheckmarks(store, 'my-list', point), 0);
    },
  );
}
