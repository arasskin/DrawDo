import 'dart:io';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;
import 'package:cljd_icare/task_actions.dart';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/calendar_day_preview.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/todo-list.dart'
    as friends;
import 'package:cljd_icare/calendar_screen.dart';
import 'package:cljd_icare/keyboard_swipe_dismiss.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  late Directory dir;
  late IcareStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-task-actions-');
    store = IcareStore(
      dir.path,
      'actions',
      libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
    );
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  for (final calendar in [false, true]) {
    testWidgets(
      'tap away saves edits and dismisses keyboard (calendar: $calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final day = IcareStore.today();
        final first = store.addTask('Read', day);
        final second = store.addTask('Walk', day);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: tasks.day_view(store, day, calendar) as Widget,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final adder = find.byType(AddTaskTextField);
        expect(tester.getSize(adder).width, 56);
        await tester.tapAt(tester.getTopLeft(adder) + const Offset(110, 24));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(adder);
        await tester.pumpAndSettle();
        expect(tester.getSize(adder).width, 200);
        Finder field(int id) => find.descendant(
          of: find.byWidgetPredicate((w) => w is TaskActions && w.taskId == id),
          matching: find.byType(TextField),
        );
        await tester.tap(field(first));
        await tester.enterText(field(first), 'Read more');
        await tester.tap(field(first));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.tapAt(const Offset(350, 600));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(store.read(first, 'title'), 'Read more');

        await tester.tap(field(first));
        await tester.enterText(field(first), 'Read a book');
        await tester.tap(
          find.descendant(
            of: find.byWidgetPredicate(
              (w) => w is TaskActions && w.taskId == first,
            ),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(store.read(first, 'title'), 'Read a book');
        expect(store.read(first, 'done'), isTrue);

        await tester.tap(field(first));
        await tester.enterText(field(first), 'Read another book');
        await tester.tap(field(second));
        await tester.pumpAndSettle();
        expect(store.read(first, 'title'), 'Read another book');
        expect(tester.testTextInput.isVisible, isTrue);
        final secondEditor = find.descendant(
          of: field(second),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(secondEditor).focusNode.hasFocus,
          isTrue,
        );

        final add = find.descendant(
          of: find.byType(AddTaskTextField),
          matching: find.byType(TextField),
        );
        await tester.enterText(add, 'Unfinished draft');
        await tester.pump();
        await tester.tapAt(const Offset(350, 600));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.widget<TextField>(add).controller!.text, '');
        final saved = store.ids(store.tasksQuery(day));
        expect(saved, hasLength(3));
        expect(
          saved.where((id) => store.read(id, 'title') == 'Unfinished draft'),
          hasLength(1),
        );
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tap, edit, swipe and create task actions (calendar: $calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final day = IcareStore.today();
        final id = store.addTask('Read', day);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: KeyboardSwipeDismiss(
                child: tasks.day_view(store, day, calendar) as Widget,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, 'Read');
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.text('Tomorrow').hitTestable(), findsNothing);
        await tester.longPress(find.byType(TaskActionTextField));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        for (final label in [
          'Erase',
          'Tomorrow',
          'Today & tomorrow',
          'Repeat',
        ]) {
          expect(find.text(label).hitTestable(), findsOneWidget);
        }
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.text('Tomorrow').hitTestable(), findsOneWidget);
        await tester.enterText(field, 'Read a chapter');
        final edited = find.widgetWithText(TextField, 'Read a chapter');
        expect(
          tester.widget<TextField>(edited).textInputAction,
          TextInputAction.newline,
        );
        // iOS Return first sends an action, then inserts a newline into a
        // multiline editor. Save the task without retaining that newline.
        await tester.testTextInput.receiveAction(TextInputAction.newline);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'Read a chapter\n',
            selection: TextSelection.collapsed(offset: 15),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        expect(store.read(id, 'title'), 'Read a chapter');
        // Observe either swipe direction without stealing the list's gestures.
        for (final delta in [const Offset(70, 0), const Offset(0, -70)]) {
          await tester.tap(edited);
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isTrue);
          await tester.drag(edited, delta);
          await tester.pumpAndSettle();
          expect(tester.testTextInput.isVisible, isFalse);
          expect(store.read(id, 'title'), 'Read a chapter');
        }
        // Actions must use the latest text even before Done is pressed.
        await tester.tap(edited);
        await tester.pumpAndSettle();
        await tester.enterText(edited, 'Read two chapters');
        await tester.tap(find.text('Today & tomorrow'));
        await tester.pumpAndSettle();
        final tomorrow = IcareStore.dateKey(
          DateTime.parse(day).add(const Duration(days: 1)),
        );
        final copy = store.ids(store.tasksQuery(tomorrow)).single;
        expect(store.read(copy, 'title'), 'Read two chapters');
        final add = find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == '',
        );
        expect(
          tester.widget<TextField>(add).textInputAction,
          TextInputAction.newline,
        );
        await tester.enterText(add, 'New task');
        final entry = tester.state<EditableTextState>(
          find.descendant(
            of: find.byType(AddTaskTextField),
            matching: find.byType(EditableText),
          ),
        );
        final entrySize = tester.getSize(find.byType(AddTaskTextField));
        final entryText = <String>[entry.widget.controller.text];
        void trackEntryText() {
          final text = entry.widget.controller.text;
          if (entryText.last != text) entryText.add(text);
        }

        entry.widget.controller.addListener(trackEntryText);
        // iOS delivers both events for Return. The later edit must not put
        // the submitted title back into the cleared entry row.
        entry.performAction(TextInputAction.newline);
        entry.updateEditingValue(
          const TextEditingValue(
            text: 'New task\n',
            selection: TextSelection.collapsed(offset: 9),
          ),
        );
        await tester.pumpAndSettle();
        entry.widget.controller.removeListener(trackEntryText);
        expect(entryText, ['New task', '']);
        expect(
          tester.state<EditableTextState>(
            find.descendant(
              of: find.byType(AddTaskTextField),
              matching: find.byType(EditableText),
            ),
          ),
          same(entry),
        );
        expect(
          tester.getSize(find.byType(AddTaskTextField)).height,
          entrySize.height,
        );
        expect(tester.getSize(find.byType(AddTaskTextField)).width, 56);
        expect(entry.widget.controller.text, isEmpty);
        expect(store.ids(store.tasksQuery(day)), hasLength(2));
        final newId = store
            .ids(store.tasksQuery(day))
            .firstWhere((task) => task != id);
        final newActions = find.byWidgetPredicate(
          (w) => w is TaskActions && w.taskId == newId,
        );
        expect(
          find
              .descendant(of: newActions, matching: find.text('Tomorrow'))
              .hitTestable(),
          findsNothing,
        );
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(find.widgetWithText(TextField, 'New task'));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);
        expect(
          find
              .descendant(of: newActions, matching: find.text('Tomorrow'))
              .hitTestable(),
          findsNothing,
        );
        await tester.longPress(
          find.descendant(
            of: newActions,
            matching: find.byType(TaskActionTextField),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find
              .descendant(of: newActions, matching: find.text('Tomorrow'))
              .hitTestable(),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'move preserves identity; copy has an independent unchecked checkbox',
    () {
      const today = '2030-12-31', tomorrow = '2031-01-01';
      store.ensureMainListDay(today);
      final id = store.addTask('Read', today);
      final input = store.ensureAddRow(tomorrow);
      store.toggleTask(id);
      final copy = store.taskTomorrow(id, keepToday: true, fromDate: today);
      expect(copy, isNot(id));
      expect(store.read(id, 'scheduledDate'), today);
      expect(store.read(copy, 'scheduledDate'), tomorrow);
      expect(store.read(copy, 'done'), false);
      expect(store.read(copy, 'inMainList'), false);
      expect(store.read(copy, 'id'), isNot(store.read(id, 'id')));
      expect(store.taskTomorrow(id, fromDate: today), id);
      expect(store.ids(store.tasksQuery(today)), isEmpty);
      expect(store.read(id, 'done'), true);
      expect(store.read(id, 'inMainList'), false);
      expect(store.ids(store.taskRowsQuery(tomorrow), 'order'), [
        copy,
        id,
        input,
      ]);
      store.ensureMainListDay(tomorrow);
      expect(store.read(id, 'inMainList'), true);
      store.eraseTask(copy);
      expect(store.read(copy, 'kind'), isNull);
      expect(store.ids(store.tasksQuery(tomorrow)), [id]);
    },
  );

  test(
    'weekly repeats persist, stay independent and respect moved/erased dates',
    () {
      // January 1, 2031 is Wednesday; repeat Monday and Friday.
      const start = '2031-01-01';
      store.ensureMainListDay(start);
      final id = store.addTask('Water plants', start);
      store.ensureRepeatingTasks(start, '2031-01-31');
      store.setRepeatWeekdays(id, 1 | 16, todayDate: start);
      List<int> on(String date) => store.ids(store.tasksQuery(date));
      expect(on('2031-01-02'), isEmpty);
      final friday = on('2031-01-03').single;
      final monday = on('2031-01-06').single;
      expect(store.read(friday, 'title'), 'Water plants');
      expect(store.repeatWeekdays(friday), 17);
      store.toggleTask(friday);
      expect(store.read(monday, 'done'), false);
      store.eraseTask(monday);
      store.taskTomorrow(friday, fromDate: '2031-01-03');
      expect(on('2031-01-04'), [friday]);
      store.flush();
      store.close();
      store = IcareStore(
        dir.path,
        'actions',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.ensureRepeatingTasks(start, '2031-01-31');
      store.ensureRepeatingTasks(start, '2031-01-31');
      expect(on('2031-01-03'), isEmpty);
      expect(on('2031-01-06'), isEmpty);
      expect(on('2031-01-04'), [friday]);
      expect(on('2031-01-10'), hasLength(1));
      store.ensureMainListDay('2031-02-03');
      expect(on('2031-02-03'), hasLength(1));
      expect(store.read(on('2031-02-03').single, 'inMainList'), true);
      store.setRepeatWeekdays(id, 0, todayDate: '2031-01-01');
      expect(on('2031-01-10'), isEmpty);
      expect(on('2031-02-03'), isEmpty);
      expect(on(start), [id]);
      expect(on('2031-01-04'), [friday]);
      store.ensureRepeatingTasks(start, '2031-12-31');
      expect(on('2031-01-10'), isEmpty);
      expect(store.repeatWeekdays(id), 0);
    },
  );

  test('weekday changes preserve history without backfilling past dates', () {
    const start = '2031-01-01';
    final id = store.addTask('Read', start);
    store.ensureRepeatingTasks(start, '2031-01-31');
    store.setRepeatWeekdays(id, 16, todayDate: start);
    final completed = store.ids(store.tasksQuery('2031-01-03')).single;
    store.toggleTask(completed);
    final cutoff = store.ids(store.tasksQuery('2031-01-10')).single;
    store.setRepeatWeekdays(cutoff, 1, todayDate: '2031-01-08');
    expect(store.ids(store.tasksQuery('2031-01-03')), [completed]);
    expect(store.ids(store.tasksQuery('2031-01-06')), isEmpty);
    expect(store.ids(store.tasksQuery('2031-01-10')), [cutoff]);
    expect(store.repeatWeekdays(completed), 16);
    final next = store.ids(store.tasksQuery('2031-01-13')).single;
    store.editTask(cutoff, 'Read a chapter');
    expect(store.read(next, 'title'), 'Read a chapter');
    expect(store.read(completed, 'title'), 'Read');
    store.ensureRepeatingTasks('2031-02-01', '2031-02-28');
    expect(
      store.read(store.ids(store.tasksQuery('2031-02-03')).single, 'title'),
      'Read a chapter',
    );
  });

  test('tomorrow on the main list ignores a task’s older assigned date', () {
    store.ensureMainListDay();
    final id = store.addTask('Carry over', '2020-01-01');
    store.set(id, 'inMainList', true);
    store.taskTomorrow(id);
    expect(
      store.read(id, 'scheduledDate'),
      IcareStore.followingDay(IcareStore.today()),
    );
    expect(store.read(id, 'inMainList'), false);
  });

  test(
    'completion captures pencil ink and retains it across tool changes and reopen',
    () {
      final id = store.addTask('Read');
      store.setColor('blue');
      store.toggleTask(id);
      expect(store.read(id, 'color'), 'blue');
      store.setColor('green');
      expect(store.read(id, 'color'), 'blue');
      store.toggleTask(id);
      expect(store.read(id, 'done'), false);
      store.toggleTask(id);
      expect(store.read(id, 'color'), 'green');
      store.setColor('eraser');
      final second = store.addTask('Water plants');
      store.toggleTask(second);
      expect(store.read(second, 'color'), 'green');
      store.setColor('highlighter-pink');
      store.flush();
      store.close();
      store = IcareStore(
        dir.path,
        'actions',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      expect(store.read(id, 'color'), 'green');
      expect(store.pencilColor, 'green');
      final third = store.addTask('Walk');
      store.toggleTask(third);
      expect(store.read(third, 'color'), 'green');
      store.setColor('purple');
      expect(store.read(third, 'color'), 'green');
    },
  );

  test(
    'stopping repeats preserves earlier rules, unvisited dates and saved history',
    () {
      const start = '2031-01-01';
      final first = store.addTask('Read', start);
      store.setRepeatWeekdays(first, 127, todayDate: start);
      store.ensureRepeatingTasks('2031-01-10', '2031-01-12');
      final cutoff = store.ids(store.tasksQuery('2031-01-10')).single;
      final completed = store.ids(store.tasksQuery('2031-01-12')).single;
      store.toggleTask(completed);
      store.setRepeatWeekdays(cutoff, 0, todayDate: '2031-01-02');
      expect(store.repeatWeekdays(first), 127);
      expect(store.repeatWeekdays(cutoff), 0);
      expect(store.repeatWeekdays(completed), 0);
      expect(store.read(completed, 'done'), true);
      expect(store.ids(store.tasksQuery('2031-01-11')), isEmpty);
      store.flush();
      store.close();
      store = IcareStore(
        dir.path,
        'actions',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.ensureRepeatingTasks(start, '2031-02-01');
      final earlier = store.ids(store.tasksQuery('2031-01-05')).single;
      expect(store.repeatWeekdays(earlier), 127);
      expect(store.ids(store.tasksQuery('2031-01-09')), hasLength(1));
      expect(store.ids(store.tasksQuery('2031-01-10')), [cutoff]);
      expect(store.ids(store.tasksQuery('2031-01-11')), isEmpty);
      expect(store.ids(store.tasksQuery('2031-01-13')), isEmpty);
      // A new cutoff on an earlier day supersedes later schedule changes too.
      store.setRepeatWeekdays(cutoff, 1, todayDate: '2031-01-02');
      expect(store.ids(store.tasksQuery('2031-01-13')), hasLength(1));
      store.setRepeatWeekdays(earlier, 0, todayDate: '2031-01-02');
      store.ensureRepeatingTasks(start, '2031-02-01');
      expect(store.repeatWeekdays(first), 127);
      expect(store.repeatWeekdays(earlier), 0);
      expect(store.ids(store.tasksQuery('2031-01-06')), isEmpty);
      expect(store.ids(store.tasksQuery('2031-01-13')), isEmpty);
      expect(store.read(completed, 'done'), true);
      expect(store.repeatWeekdays(completed), 0);
    },
  );

  test('dated rule changes retain moved and erased occurrence exceptions', () {
    const start = '2031-01-01';
    final first = store.addTask('Read', start);
    store.setRepeatWeekdays(first, 127, todayDate: start);
    store.ensureRepeatingTasks(start, '2031-01-09');
    final moved = store.ids(store.tasksQuery('2031-01-03')).single;
    store.taskTomorrow(moved, fromDate: '2031-01-07');
    final erased = store.ids(store.tasksQuery('2031-01-06')).single;
    store.eraseTask(erased);
    final cutoff = store.ids(store.tasksQuery('2031-01-05')).single;
    store.setRepeatWeekdays(cutoff, 63, todayDate: start);
    store.ensureRepeatingTasks(start, '2031-01-20');
    expect(store.ids(store.tasksQuery('2031-01-03')), isEmpty);
    expect(store.ids(store.tasksQuery('2031-01-06')), isEmpty);
    expect(store.ids(store.tasksQuery('2031-01-08')), hasLength(2));
    expect(store.repeatWeekdays(first), 127);
    expect(store.repeatWeekdays(moved), 63);
    expect(store.ids(store.tasksQuery('2031-01-12')), isEmpty);
  });

  testWidgets(
    'delete erases scattered chunks in place before closing its space',
    (tester) async {
      final date = IcareStore.today();
      final id = store.addTask('Read', date);
      store.addTask('Walk', date);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
        ),
      );
      await tester.pumpAndSettle();
      final original = find.widgetWithText(TaskActionTextField, 'Read');
      final top = tester.getTopLeft(original);
      await tester.longPress(original);
      await tester.pumpAndSettle();
      final following = tester.getTopLeft(
        find.widgetWithText(TaskActionTextField, 'Walk'),
      );
      await tester.tap(find.text('Erase'));
      await tester.pump();
      expect(
        tester.getTopLeft(find.widgetWithText(TaskActionTextField, 'Walk')),
        following,
      );
      await tester.pump(const Duration(milliseconds: 45));
      expect(find.byKey(const ValueKey('task-erase-chunks')), findsOneWidget);
      expect(tester.getTopLeft(original), top);
      expect(store.read(id, 'kind'), 'task');
      final chunks = find.byKey(const ValueKey('task-erase-chunks'));
      final size = tester.getSize(chunks);
      Path visibleInk() =>
          tester.widget<ClipPath>(chunks).clipper!.getClip(size);
      final early = visibleInk();
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getTopLeft(original), top);
      expect(store.read(id, 'kind'), 'task');
      final later = visibleInk();
      for (final half in [0, 1]) {
        var visible = 0, erased = 0, newlyErased = 0;
        for (
          var x = 5.0 + half * size.width / 2;
          x < (half + 1) * size.width / 2;
          x += 10
        ) {
          for (var y = 4.0; y < 28; y += 8) {
            final point = Offset(x, y);
            if (later.contains(point)) {
              visible++;
            } else {
              erased++;
            }
            if (early.contains(point) && !later.contains(point)) newlyErased++;
            expect(later.contains(point) && !early.contains(point), isFalse);
          }
        }
        expect(visible, greaterThan(0));
        expect(erased, greaterThan(0));
        expect(newlyErased, greaterThan(0));
      }
      await tester.pumpAndSettle();
      expect(store.read(id, 'kind'), isNull);
      expect(original, findsNothing);
      expect(
        tester.getTopLeft(find.widgetWithText(TaskActionTextField, 'Walk')).dy,
        closeTo(top.dy, .01),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'today and tomorrow sends an opaque copy and keeps actions open',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final date = IcareStore.today();
      final id = store.addTask('Read', date);
      store.setColor('blue');
      store.toggleTask(id);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
        ),
      );
      await tester.pumpAndSettle();
      final original = find.byType(TaskActionTextField);
      final bounds = tester.getRect(original);
      await tester.longPress(original);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Today & tomorrow'));
      await tester.pump();
      await tester.pump();
      final ghost = find.byKey(const ValueKey('task-copy-ghost'));
      expect(ghost, findsOneWidget);
      final start = tester.getTopLeft(ghost);
      void expectOpaqueCopy() {
        final fades = find.ancestor(
          of: ghost,
          matching: find.byType(FadeTransition),
        );
        for (final fade in tester.widgetList<FadeTransition>(fades)) {
          expect(fade.opacity.value, 1);
        }
      }

      expectOpaqueCopy();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.getTopLeft(ghost).dx - start.dx, inExclusiveRange(0, 20));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getTopLeft(ghost).dx, greaterThan(start.dx + 40));
      expect(find.text('Today & tomorrow'), findsOneWidget);
      expectOpaqueCopy();
      expect(tester.getRect(original), bounds);
      expect(find.byType(TaskActionTextField), findsOneWidget);
      expect(store.read(id, 'scheduledDate'), date);
      expect(store.read(id, 'done'), true);
      expect(store.read(id, 'color'), 'blue');
      final copy = store
          .ids(store.tasksQuery(IcareStore.followingDay(date)))
          .single;
      expect(copy, isNot(id));
      expect(store.read(copy, 'done'), false);
      expect(store.read(copy, 'title'), 'Read');
      await tester.pumpAndSettle();
      expect(ghost, findsNothing);
      for (final label in ['Erase', 'Tomorrow', 'Today & tomorrow', 'Repeat']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(tester.getRect(original), bounds);
      expect(store.ids(store.tasksQuery(date)), [id]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'tomorrow slides right and closes the row before committing its date',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final date = IcareStore.today();
      final id = store.addTask('Read', date);
      final next = store.addTask('Walk', date);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
        ),
      );
      await tester.pumpAndSettle();
      Finder field(String title) =>
          find.widgetWithText(TaskActionTextField, title);
      final top = tester.getTopLeft(field('Read'));
      await tester.longPress(field('Read'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tomorrow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      expect(
        tester.getTopLeft(field('Read')).dx - top.dx,
        inExclusiveRange(0, 20),
      );
      await tester.pump(const Duration(milliseconds: 190));
      expect(tester.getTopLeft(field('Read')).dx, greaterThan(top.dx + 20));
      expect(store.read(id, 'scheduledDate'), date);
      final departure = find.descendant(
        of: find.byWidgetPredicate((w) => w is TaskActions && w.taskId == id),
        matching: find.byKey(const ValueKey('task-departure')),
      );
      final fade = find
          .descendant(of: departure, matching: find.byType(FadeTransition))
          .first;
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      await tester.pumpAndSettle();
      expect(store.read(id, 'scheduledDate'), IcareStore.followingDay(date));
      expect(field('Read'), findsNothing);
      expect(tester.getTopLeft(field('Walk')).dy, closeTo(top.dy, .01));
      // Navigating away during the exit must not cancel the requested move.
      await tester.longPress(field('Walk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tomorrow'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(store.read(next, 'scheduledDate'), IcareStore.followingDay(date));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'controls animate; weekday sweeps reverse repeatedly and repeat marks stay live',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final date = IcareStore.today();
      final id = store.addTask('Read', date);
      CalendarPreviewTask? preview;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                tasks.task_row(store, id, 0) as Widget,
                SizedBox(
                  child:
                      friends.task_view(
                            store,
                            store,
                            'owner',
                            id,
                            store.read(id, 'id'),
                          )
                          as Widget,
                ),
                CalendarPreviewDataBuilder(
                  store: store,
                  builder: (_, days) {
                    preview = days[date]?.tasks.first;
                    return const SizedBox();
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => !box.repeating),
        true,
      );
      await tester.longPress(find.byType(TaskActionTextField));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      final reveal = find.byKey(const ValueKey('task-actions-reveal'));
      final fade = find
          .descendant(of: reveal, matching: find.byType(FadeTransition))
          .first;
      expect(
        tester.widget<FadeTransition>(fade).opacity.value,
        inExclusiveRange(0, 1),
      );
      final intermediateHeight = tester.getSize(reveal).height;
      await tester.pumpAndSettle();
      expect(tester.getSize(reveal).height, greaterThan(intermediateHeight));
      await tester.tap(find.text('Repeat'));
      await tester.pumpAndSettle();
      final sunday = tester.getCenter(find.byTooltip('Sunday'));
      final monday = tester.getCenter(find.byTooltip('Monday'));
      final saturday = tester.getCenter(find.byTooltip('Saturday'));
      int visibleDays() {
        const names = [
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
        ];
        var mask = 0;
        for (var day = 0; day < names.length; day++) {
          final label = find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == names[day],
          );
          if (tester.widget<Semantics>(label).properties.selected == true) {
            mask |= 1 << day;
          }
        }
        return mask;
      }

      TaskCheckboxPainter ownCheckbox() => tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byType(TaskActions).first,
              matching: find.byType(CustomPaint),
            ),
          )
          .map((paint) => paint.painter)
          .whereType<TaskCheckboxPainter>()
          .single;
      final sweep = await tester.startGesture(sunday);
      await tester.pump();
      expect(visibleDays(), 64);
      expect(
        ownCheckbox().repeating,
        true,
        reason: 'The first day activates the arrows on touch-down',
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(ownCheckbox().repeatProgress, inExclusiveRange(0, 1));
      await sweep.moveBy(const Offset(25, 0));
      await sweep.moveTo(saturday);
      await tester.pump();
      expect(visibleDays(), 127);
      await sweep.moveTo(monday);
      await tester.pump();
      expect(visibleDays(), 64); // Reverse clears Monday through Saturday.
      await sweep.moveTo(monday + const Offset(3, 0));
      await tester.pump();
      expect(visibleDays(), 64); // Jitter inside Monday does not reselect it.
      await sweep.moveTo(saturday);
      await tester.pump();
      expect(visibleDays(), 127);
      await sweep.moveTo(monday);
      await tester.pump();
      expect(visibleDays(), 64);
      await sweep.moveTo(saturday);
      await tester.pump();
      expect(visibleDays(), 127);
      await sweep.up();
      await tester.pumpAndSettle();
      expect(
        store.repeatWeekdays(id),
        127,
        reason: 'The final sweep selects the days again without lifting',
      );
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => box.repeating),
        true,
      );
      expect(preview!.repeating, true);
      final clear = await tester.startGesture(saturday);
      await clear.moveBy(const Offset(-25, 0));
      await clear.moveTo(sunday);
      await tester.pump();
      expect(visibleDays(), 0);
      expect(
        ownCheckbox().repeating,
        false,
        reason: 'Clearing the last day reverses the arrows before release',
      );
      await clear.moveTo(saturday);
      await tester.pump();
      expect(visibleDays(), 127);
      await clear.moveTo(sunday);
      await tester.pump();
      expect(visibleDays(), 0);
      await clear.up();
      await tester.pumpAndSettle();
      expect(store.repeatWeekdays(id), 0);
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => !box.repeating),
        true,
      );
      expect(preview!.repeating, false);
      final cancel = await tester.startGesture(sunday);
      await cancel.moveBy(const Offset(60, 0));
      await cancel.cancel();
      await tester.pumpAndSettle();
      expect(store.repeatWeekdays(id), 0);
      expect(
        ownCheckbox().repeatProgress,
        0,
        reason: 'Cancelling a gesture restores the saved checkbox shape',
      );
      await tester.tap(find.byTooltip('Monday'));
      await tester.pumpAndSettle();
      expect(store.repeatWeekdays(id), 1);
      store.setColor('blue');
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      expect(store.read(id, 'done'), true);
      expect(preview!.checkmarkColor, Colors.blue);
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => box.checkmarkColor == Colors.blue),
        true,
      );
      store.setColor('purple');
      await tester.pump();
      expect(preview!.checkmarkColor, Colors.blue);
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => box.checkmarkColor == Colors.blue),
        true,
      );
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(IconButton).first);
      await tester.pumpAndSettle();
      expect(preview!.checkmarkColor, Colors.purple);
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => box.checkmarkColor == Colors.purple),
        true,
      );
      expect(preview!.checked, true);
      expect(preview!.repeating, true);
      expect(
        tester
            .widgetList<TaskCheckbox>(find.byType(TaskCheckbox))
            .every((box) => box.repeating && box.checked),
        true,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets('calendar months materialize repeats into the live previews', (
    tester,
  ) async {
    const start = '2031-01-01';
    final id = store.addTask('Read', start);
    store.setRepeatWeekdays(id, 1, todayDate: start);
    expect(store.ids(store.tasksQuery('2031-01-06')), isEmpty);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CalendarScreen(
            store: store,
            initialDate: DateTime(2031, 1),
            taskListBuilder: (date, header) =>
                tasks.day_view_with_header(store, date, true, header) as Widget,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final monday = store.ids(store.tasksQuery('2031-01-06')).single;
    await tester.tap(find.byKey(const ValueKey('calendar-day-2031-01-06')));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(TaskActionTextField));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(store.read(monday, 'scheduledDate'), '2031-01-07');
    expect(store.ids(store.tasksQuery('2031-01-06')), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'long press reveals four actions and persisted weekday toggles',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final date = IcareStore.today();
      final id = store.addTask('Read', date);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
        ),
      );
      await tester.pump();
      expect(find.text('Erase'), findsNothing);
      await tester.longPress(find.byType(TaskActionTextField));
      await tester.pumpAndSettle();
      for (final label in ['Erase', 'Tomorrow', 'Today & tomorrow', 'Repeat']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.testTextInput.isVisible, false);
      final fieldBounds = tester.getRect(find.byType(TaskActionTextField));
      expect(
        tester.getTopLeft(find.text('Repeat')).dy,
        greaterThan(fieldBounds.bottom),
      );
      await tester.tap(find.text('Repeat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Monday'));
      await tester.tap(find.byTooltip('Friday'));
      await tester.pumpAndSettle();
      expect(store.repeatWeekdays(id), 17);
      await tester.tap(find.text('Today & tomorrow'));
      await tester.pumpAndSettle();
      expect(find.text('Erase').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Monday').hitTestable(), findsOneWidget);
      expect(store.ids(store.tasksQuery(date)), [id]);
      expect(
        store.ids(store.tasksQuery(IcareStore.followingDay(date))),
        hasLength(1),
      );
      await tester.tap(find.text('Erase'));
      await tester.pumpAndSettle();
      expect(find.byType(TaskActionTextField), findsNothing);
      expect(store.ids(store.tasksQuery(date)), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}
