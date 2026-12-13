import 'dart:io';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/task_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/calendar_screen.dart';
import 'package:cljd_icare/calendar_day_preview.dart';
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
void main() {
  late Directory dir;
  late IcareStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-calendar-');
    store = IcareStore(dir.path, 'calendar-test', libraryPath: library);
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'date migration preserves real tasks, likes and existing dates across reopen',
    () {
      store.database.edit(
        add: [
          Triple(0, 'app/initialized', true),
          Triple(0, 'document/ack', 3),
          for (final t in IcareStore.taskFacts(
            1,
            'old',
            'Existing task',
            true,
            2,
            false,
          ))
            if (t.attribute != 'scheduledDate') t,
          ...IcareStore.taskFacts(2, 'add-task', '', false, 3, true),
          ...IcareStore.taskFacts(
            3,
            'future',
            'Future task',
            false,
            4,
            false,
            '2028-02-29',
          ),
          ...store.preferenceFacts(4, 'friend-task', 'friend', true, 1),
        ],
      );
      store.upgradeCalendar('2026-11-29');
      expect(store.version, IcareStore.currentVersion);
      expect(store.read(1, 'scheduledDate'), '2026-11-29');
      expect(store.read(1, 'done'), true);
      expect(store.read(3, 'scheduledDate'), '2028-02-29');
      expect(store.read(4, 'done'), true);
      expect(store.read(2, 'group'), 'add');
      expect(store.read(2, 'order'), 3);
      expect(store.read(0, 'document/ack'), isNull);
      store.close();
      store = IcareStore(dir.path, 'calendar-test', libraryPath: library);
      store.upgradeCalendar('2026-11-30');
      expect(store.read(1, 'scheduledDate'), '2026-11-29');
      expect(store.ids(store.tasksQuery('2028-02-29')), [3]);
    },
  );

  test(
    'existing list ink is dated once and calendar ink follows the shared rows',
    () {
      store.database.edit(add: [Triple(0, Attribute.schemaVersion, 4)]);
      final regular = store.addStroke('my-list', 'red', [.2, 250.0, .3, 275.0]);
      final dated = store.addStroke('calendar/2026-11-29', 'blue', [
        .2,
        322.0,
        .3,
        347.0,
      ]);
      final grid = store.addStroke('calendar', 'green', [.4, 500.0]);
      store.upgradeCalendar('2026-11-29');
      expect(store.read(regular, 'page'), 'calendar/2026-11-29');
      expect(store.strokePoints(regular), [.2, 250.0, .3, 275.0]);
      expect(store.strokePoints(dated), store.strokePoints(regular));
      expect(store.strokePoints(grid), [.4, 500.0]);
      store.close();
      store = IcareStore(dir.path, 'calendar-test', libraryPath: library);
      store.upgradeCalendar('2026-11-30');
      expect(store.read(regular, 'page'), 'calendar/2026-11-29');
      expect(store.strokePoints(dated), [.2, 250.0, .3, 275.0]);
    },
  );

  testWidgets(
    'grid origin offsets count real month heights in both directions',
    (tester) async {
      tester.view.physicalSize = const Size(400, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      expect(store.ensureCalendarGridOrigin('2026-11-17'), '2026-11-01');
      double? offset;
      Future<void> mount(DateTime month) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CalendarScreen(
                store: store,
                initialDate: month,
                onGridOffsetChanged: (value) => offset = value,
                taskListBuilder: (_, header) => header,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
      }

      await mount(DateTime(2027, 2));
      expect(offset, 436 + 436 + 500); // November, December, six-week January.
      expect(store.ensureCalendarGridOrigin('2027-02-01'), '2026-11-01');
      store.set(0, 'calendarGridOrigin', '2027-02-01');
      await mount(DateTime(2026, 11));
      expect(offset, -(436 + 436 + 500));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('weekday letters and dates are centered in their columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CalendarScreen(
            store: store,
            now: () => DateTime(2031, 4, 17),
            taskListBuilder: (_, header) => header,
          ),
        ),
      ),
    );
    await tester.pump();
    final month = find.byKey(const ValueKey('calendar-month-2031-4'));
    final firstCell = tester.getRect(
      find.byKey(const ValueKey('calendar-day-2031-04-01')),
    );
    for (var day = 1; day <= 7; day++) {
      final key = '2031-04-${day.toString().padLeft(2, '0')}';
      final cell = tester.getRect(find.byKey(ValueKey('calendar-day-$key')));
      final weekday = DateTime(2031, 4, day).weekday % 7;
      final labelFinder = find.descendant(
        of: month,
        matching: find.byKey(ValueKey('calendar-weekday-$weekday')),
      );
      expect(
        tester.widget<Text>(labelFinder).data,
        const ['S', 'M', 'T', 'W', 'T', 'F', 'S'][weekday],
      );
      final label = tester.getRect(labelFinder);
      expect(label.center.dx, closeTo(cell.center.dx, .01));
      expect(label.top, firstCell.top - 27);
      expect(label.bottom, lessThan(firstCell.top));
      final number = tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey('calendar-day-$key')),
          matching: find.text('$day'),
        ),
      );
      expect(number.center.dx, closeTo(cell.center.dx, .01));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'calendar miniatures react to tasks and ink without creating rows',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final task = store.addTask('Preview task', '2028-02-29');
      final ink = store.addStroke('calendar/2028-02-29', 'red', [
        .4,
        200.0,
        .6,
        220.0,
      ]);
      final originalRows = store.ids(store.taskRowsQuery());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarScreen(
              store: store,
              now: () => DateTime(2028, 2, 28),
              taskListBuilder: (day, header) =>
                  tasks.day_view_with_header(store, day, true, header)
                      as Widget,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('calendar-preview-2028-02-29'));
      final emptyPreview = find.byKey(
        const ValueKey('calendar-preview-2028-02-28'),
      );
      expect(preview, findsOneWidget);
      expect(emptyPreview, findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(store.ids(store.taskRowsQuery()), originalRows);
      CalendarPreviewDay data() =>
          tester.widget<CalendarDayPreview>(preview).day;
      expect(data().tasks.single.title, 'Preview task');
      expect(data().strokes.single.points, [.4, 200.0, .6, 220.0]);
      expect(
        tester.getTopLeft(preview).dy,
        greaterThan(
          tester
              .getBottomLeft(
                find.descendant(
                  of: find.byKey(const ValueKey('calendar-day-2028-02-29')),
                  matching: find.text('29'),
                ),
              )
              .dy,
        ),
      );
      expect(
        tester.widget<Text>(find.text('February 2028')).style!.fontFamily,
        'CupertinoSystemText',
      );
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const ValueKey('calendar-day-2028-02-29')),
                matching: find.text('29'),
              ),
            )
            .style!
            .fontFamily,
        'CupertinoSystemText',
      );
      store.editTask(task, 'Updated preview');
      store.toggleTask(task);
      store.addStroke('calendar/2028-02-29', 'highlighter-yellow', [
        .2,
        300.0,
        .4,
        300.0,
      ]);
      await tester.pumpAndSettle();
      expect(data().tasks.single.title, 'Updated preview');
      expect(data().tasks.single.checked, true);
      expect(data().strokes, hasLength(2));
      store.database.deleteEntity(ink);
      await tester.pumpAndSettle();
      expect(data().strokes.single.instrument, 'highlighter-yellow');
      // The whole miniature opens the day, with no editing controls underneath.
      await tester.tapAt(tester.getCenter(preview));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-day-page')), findsOneWidget);
      expect(find.text('Updated preview'), findsOneWidget);
      final enlargedPreview = find.byType(CalendarDayPreview).last;
      final previewText = find.descendant(
        of: enlargedPreview,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText() == 'Updated preview',
        ),
      );
      final editableText = find.byWidgetPredicate(
        (widget) =>
            widget is EditableText &&
            widget.controller.text == 'Updated preview',
      );
      expect(tester.getTopLeft(previewText), tester.getTopLeft(editableText));
      expect(
        tester.getCenter(find.byKey(const ValueKey('calendar-day-heading'))).dx,
        closeTo(200, .01),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('each day reopens at the scroll offset shown in its miniature', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const firstDay = '2031-04-17';
    const otherDay = '2031-04-18';
    for (final day in [firstDay, otherDay]) {
      for (var i = 0; i < 14; i++) {
        store.addTask('Task $i for $day', day);
      }
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CalendarScreen(
            store: store,
            now: () => DateTime(2031, 4, 17),
            dayScrollOffset: drawing.calendar_day_scroll_offset,
            taskListBuilder: (day, header) =>
                tasks.day_view_with_header(store, day, true, header) as Widget,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> open(String day, double expected) async {
      await tester.tap(find.byKey(ValueKey('calendar-day-$day')));
      await tester.pump();
      final controller = tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!;
      // Correct from the very first laid-out frame, without a later jump.
      expect(controller.offset, expected);
      await tester.pumpAndSettle();
      expect(controller.offset, expected);
    }

    Future<void> scrollAndClose(String day, double offset) async {
      final controller = tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!;
      controller.jumpTo(offset);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(380, 750));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-day-page')), findsNothing);
      expect(controller.hasClients, false);
      expect(drawing.calendar_day_scroll_offset(day), offset);
      expect(
        tester
            .widget<CalendarDayPreview>(
              find.byKey(ValueKey('calendar-preview-$day')),
            )
            .scrollOffset,
        offset,
      );
    }

    await open(firstDay, 0);
    await scrollAndClose(firstDay, 280);
    await open(otherDay, 0);
    await scrollAndClose(otherDay, 160);
    await open(firstDay, 280);
    await scrollAndClose(firstDay, 280);
    await open(otherDay, 160);
    // Changing days also uses each day's retained controller, without falling
    // through to the app's horizontal page navigation.
    await tester.dragFrom(const Offset(360, 750), const Offset(260, 0));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!
          .offset,
      280,
    );
    expect(find.textContaining('for $firstDay'), findsWidgets);
    await tester.dragFrom(const Offset(360, 750), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!
          .offset,
      160,
    );
    expect(find.textContaining('for $otherDay'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'both lists reveal edits as the keyboard opens and changes height',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 60, bottom: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetViewInsets);
      final today = IcareStore.today();
      for (var i = 0; i < 9; i++) {
        store.addTask('Task $i', today);
      }
      Rect? regularRow;
      for (final calendar in [false, true]) {
        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: calendar
                  ? CalendarScreen(
                      store: store,
                      taskListBuilder: (day, header) =>
                          tasks.day_view_with_header(store, day, true, header)
                              as Widget,
                    )
                  : tasks.view(store) as Widget,
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (calendar) {
          await tester.tap(find.byKey(ValueKey('calendar-day-$today')));
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.chevron_left), findsNothing);
        }
        final list = find.byType(ReorderableListView);
        final controller = tester
            .widget<ReorderableListView>(list)
            .scrollController!;
        controller.jumpTo(0);
        await tester.pumpAndSettle();
        final first = tester.getRect(find.widgetWithText(TextField, 'Task 0'));
        if (calendar) {
          expect(first, regularRow);
        } else {
          regularRow = first;
        }
        final field = find.widgetWithText(TextField, 'Task 6');
        await tester.tap(field);
        // The keyboard can arrive well after focus, including after 300ms.
        await tester.pump(const Duration(milliseconds: 600));
        tester.view.viewInsets = const FakeViewPadding(bottom: 350);
        await tester.pumpAndSettle();
        expect(tester.getRect(field).bottom, lessThanOrEqualTo(550));
        tester.view.viewInsets = const FakeViewPadding(bottom: 450);
        await tester.pumpAndSettle();
        expect(tester.getRect(field).bottom, lessThanOrEqualTo(450));
        // The first list saves its edit on focus loss, so the calendar sees it.
        final next = find.byWidgetPredicate(
          (w) =>
              w is TextField &&
              (w.controller?.text.startsWith('Task 7') ?? false),
        );
        await tester.scrollUntilVisible(
          next,
          100,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        await tester.showKeyboard(next);
        await tester.pumpAndSettle();
        expect(tester.getRect(next).bottom, lessThanOrEqualTo(450));
        await tester.enterText(next, 'Task 7\nsecond line\nthird line');
        await tester.pumpAndSettle();
        final focused = find.byWidgetPredicate(
          (w) => w is EditableText && w.focusNode.hasFocus,
        );
        expect(tester.getRect(focused).bottom, lessThanOrEqualTo(450));
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        // The movable blank add-task row gets the same keyboard behavior.
        final add = find.descendant(
          of: find.byType(AddTaskTextField),
          matching: find.byType(TextField),
        );
        await tester.showKeyboard(add);
        await tester.enterText(add, 'A task from the keyboard');
        await tester.pumpAndSettle();
        expect(tester.getRect(focused).bottom, lessThanOrEqualTo(450));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final calendar in [false, true]) {
    testWidgets(
      'Return keeps the new task in place while keyboard closes (calendar: $calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        tester.view.viewPadding = const FakeViewPadding(top: 60, bottom: 34);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetViewInsets);
        final day = IcareStore.today();
        for (var i = 0; i < 8; i++) {
          store.addTask('Task $i', day);
        }
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: tasks.day_view(store, day, calendar) as Widget,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final controller = tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .scrollController!;
        controller.jumpTo(0);
        await tester.pumpAndSettle();
        final add = find.descendant(
          of: find.byType(AddTaskTextField),
          matching: find.byType(TextField),
        );
        await tester.tap(add);
        await tester.pump(const Duration(milliseconds: 300));
        tester.view.viewInsets = const FakeViewPadding(bottom: 350);
        await tester.pumpAndSettle();
        await tester.enterText(add, 'Keep here');
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(0));
        final offset = controller.offset;
        final top = tester.getTopLeft(add).dy;
        final editor = tester.state<EditableTextState>(
          find.descendant(of: add, matching: find.byType(EditableText)),
        );
        editor.performAction(TextInputAction.newline);
        editor.updateEditingValue(
          const TextEditingValue(
            text: 'Keep here\n',
            selection: TextSelection.collapsed(offset: 10),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(controller.offset, closeTo(offset, .01));
        for (final inset in [300.0, 150.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 80));
          expect(controller.offset, closeTo(offset, .01));
        }
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.widgetWithText(TextField, 'Keep here')).dy,
          closeTo(top, .01),
        );
        expect(tester.testTextInput.isVisible, isFalse);
        // A later edit must still scroll normally above the keyboard.
        await tester.tap(add);
        await tester.pump();
        tester.view.viewInsets = const FakeViewPadding(bottom: 350);
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(offset));
        expect(tester.getRect(add).bottom, lessThanOrEqualTo(550));
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'add row preserves insertion position at the bottom, middle and top across reopen',
    () {
      const day = '2026-11-29';
      final a = store.addTask('A', day);
      final b = store.addTask('B', day);
      final input = store.ensureAddRow(day);
      final c = store.addTask('C', day);
      expect(store.ids(store.taskRowsQuery(day), 'order'), [a, b, c, input]);
      store.reorderTaskRows(3, 1, day);
      final middle = store.addTask('Middle', day);
      expect(store.ids(store.taskRowsQuery(day), 'order'), [
        a,
        middle,
        input,
        b,
        c,
      ]);
      store.reorderTaskRows(2, 0, day);
      final top = store.addTask('Top', day);
      final newest = store.addTask('Newest', day);
      expect(store.ids(store.taskRowsQuery(day), 'order'), [
        input,
        newest,
        top,
        a,
        middle,
        b,
        c,
      ]);
      expect(store.ids(store.tasksQuery(day)), isNot(contains(input)));
      final otherInput = store.ensureAddRow('2026-11-30');
      final other = store.addTask('First on other day', '2026-11-30');
      expect(store.ids(store.taskRowsQuery('2026-11-30'), 'order'), [
        other,
        otherInput,
      ]);
      store.flush();
      store.close();
      store = IcareStore(dir.path, 'calendar-test', libraryPath: library);
      expect(store.ensureAddRow(day), input);
      expect(store.ids(store.taskRowsQuery(day), 'order').first, input);
    },
  );

  testWidgets(
    'dragging the input row changes insertion position and clears submitted text',
    (tester) async {
      final a = store.addTask('A');
      final b = store.addTask('B');
      try {
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: tasks.view(store) as Widget)),
        );
        await tester.pumpAndSettle();
        final input = store.ensureAddRow(IcareStore.today());
        final handle = find.byWidgetPredicate(
          (w) => w is ReorderableDragStartListener && w.index == 2,
        );
        final first = find.byWidgetPredicate(
          (w) => w is ReorderableDragStartListener && w.index == 0,
        );
        final gesture = await tester.startGesture(tester.getCenter(handle));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(first) + const Offset(80, 0));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester
              .widget<Transform>(
                find.byKey(const ValueKey('task-drag-preview')),
              )
              .transform
              .getTranslation()
              .x,
          closeTo(80, 0.01),
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.taskRowsQuery(IcareStore.today()), 'order'), [
          input,
          a,
          b,
        ]);
        final field = find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == '',
        );
        await tester.enterText(field, 'Inserted below input');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final ordered = store.ids(
          store.taskRowsQuery(IcareStore.today()),
          'order',
        );
        expect(ordered.first, input);
        expect(store.read(ordered[1], 'title'), 'Inserted below input');
        expect(ordered.skip(2), [a, b]);
        expect(tester.widget<TextField>(field).controller!.text, '');
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 350));
      }
    },
  );

  testWidgets(
    'sideways drag follows the finger without paging and resets after cancel',
    (tester) async {
      final id = store.addTask('Drag me');
      final pages = PageController();
      final preview = find.byKey(const ValueKey('task-drag-preview'));
      final handle = find.byWidgetPredicate(
        (w) => w is ReorderableDragStartListener && w.index == 0,
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PageView(
                controller: pages,
                children: [tasks.view(store) as Widget, const SizedBox()],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final start = tester.getCenter(handle);
        final gesture = await tester.startGesture(start);
        await gesture.moveBy(const Offset(100, 0));
        await tester.pumpAndSettle();
        expect(preview, findsOneWidget);
        expect(
          tester.widget<Transform>(preview).transform.getTranslation().x,
          closeTo(100, .01),
        );
        expect(pages.page, 0);
        final before = tester.getTopLeft(
          find.widgetWithText(TextField, 'Drag me'),
        );
        await gesture.moveBy(const Offset(20, 60));
        await tester.pumpAndSettle();
        final after = tester.getTopLeft(
          find.widgetWithText(TextField, 'Drag me'),
        );
        expect(after.dx - before.dx, closeTo(20, .01));
        expect(after.dy - before.dy, closeTo(60, .01));
        await gesture.moveTo(start - const Offset(60, 0));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Transform>(preview).transform.getTranslation().x,
          closeTo(-60, .01),
        );
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(preview, findsNothing);
        expect(store.ids(store.tasksQuery()), [id]);
        final again = await tester.startGesture(tester.getCenter(handle));
        await again.moveBy(const Offset(0, 30));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Transform>(preview).transform.getTranslation().x,
          0,
        );
        await again.up();
        await tester.pumpAndSettle();
        expect(preview, findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        pages.dispose();
      }
    },
  );

  test(
    'adding and reordering are isolated by date and dates are validated',
    () {
      final a = store.addTask('One', '2026-11-29');
      final b = store.addTask('Two', '2026-11-29');
      final c = store.addTask('Other day', '2026-11-30');
      store.reorderTasks(0, 2, '2026-11-29');
      expect(store.ids(store.tasksQuery('2026-11-29'), 'order'), [b, a]);
      expect(store.ids(store.tasksQuery('2026-11-30'), 'order'), [c]);
      expect(store.read(c, 'order'), 0);
      expect(
        () => store.addTask('Bad date', '2026-02-30'),
        throwsArgumentError,
      );
      expect(
        () => store.addTask('Bad format', '20261129'),
        throwsArgumentError,
      );
      expect(store.ids(store.tasksQuery()).length, 3);
      final leap = store.addTask('Leap day', '2028-02-29');
      expect(store.read(leap, 'scheduledDate'), '2028-02-29');
    },
  );

  testWidgets(
    'bottom today arrow points toward the day in both calendar modes',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      String? day;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarScreen(
              store: store,
              now: () => DateTime(2028, 2, 15),
              scrollController: scroll,
              onDayChanged: (value) => day = value,
              taskListBuilder: (day, header) =>
                  tasks.day_view_with_header(store, day, true, header)
                      as Widget,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('calendar-today-button'));
      IconButton arrow() => tester.widget<IconButton>(button);
      Future<void> finishReturn(IconData direction) async {
        for (var frame = 0; frame < 45 && arrow().onPressed != null; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(arrow().onPressed, isNull);
        // Check as fading starts, midway through, and after it ends.
        expect((arrow().icon as Icon).icon, direction);
        await tester.pump(const Duration(milliseconds: 80));
        expect((arrow().icon as Icon).icon, direction);
        await tester.pumpAndSettle();
        expect((arrow().icon as Icon).icon, direction);
      }

      expect(arrow().onPressed, isNull);
      expect(tester.getCenter(button), const Offset(200, 864));
      scroll.jumpTo(1600);
      await tester.pumpAndSettle();
      expect((arrow().icon as Icon).icon, Icons.arrow_upward_rounded);
      expect(arrow().onPressed, isNotNull);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(scroll.offset, inExclusiveRange(0, 1600));
      await finishReturn(Icons.arrow_upward_rounded);
      expect(scroll.offset, closeTo(0, .01));
      expect(arrow().onPressed, isNull);
      scroll.jumpTo(-1600);
      await tester.pumpAndSettle();
      expect((arrow().icon as Icon).icon, Icons.arrow_downward_rounded);
      await tester.tap(button);
      await finishReturn(Icons.arrow_downward_rounded);
      expect(scroll.offset, closeTo(0, .01));
      expect(arrow().onPressed, isNull);
      for (final date in ['2028-02-14', '2028-02-16']) {
        await tester.tap(find.byKey(ValueKey('calendar-day-$date')));
        await tester.pumpAndSettle();
        expect(
          (arrow().icon as Icon).icon,
          date.endsWith('14')
              ? Icons.arrow_forward_rounded
              : Icons.arrow_back_rounded,
        );
        expect(tester.getCenter(button), const Offset(200, 864));
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byKey(const ValueKey('calendar-day-page')),
          findsNWidgets(2),
        );
        await finishReturn(
          date.endsWith('14')
              ? Icons.arrow_forward_rounded
              : Icons.arrow_back_rounded,
        );
        expect(day, '2028-02-15');
        expect(arrow().onPressed, isNull);
        await tester.tapAt(const Offset(350, 700));
        await tester.pumpAndSettle();
        expect(day, isNull);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );

  testWidgets(
    'today arrow returns from a restored distant month on a short screen',
    (tester) async {
      tester.view.physicalSize = const Size(400, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarScreen(
              store: store,
              initialDate: DateTime(2027, 11),
              now: () => DateTime(2028, 2, 29),
              taskListBuilder: (_, header) => header,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('calendar-today-button'));
      expect(
        (tester.widget<IconButton>(button).icon as Icon).icon,
        Icons.arrow_downward_rounded,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      final today = tester.getRect(
        find.byKey(const ValueKey('calendar-day-2028-02-29')),
      );
      expect(today.top + 16, inExclusiveRange(12, 444));
      expect(tester.widget<IconButton>(button).onPressed, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'day paging tracks the finger, reveals its neighbor, and can reverse',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      CalendarDayTransition? frame;
      store.addTask('Leap day task', '2028-02-29');
      store.addTask('March task', '2028-03-01');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarScreen(
              store: store,
              now: () => DateTime(2028, 2, 29),
              onDayTransitionChanged: (value) => frame = value,
              taskListBuilder: (day, header) =>
                  tasks.day_view_with_header(store, day, true, header)
                      as Widget,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('calendar-day-2028-02-29')));
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(const Offset(360, 750));
      await drag.moveBy(
        const Offset(-25, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await tester.pump();
      await drag.moveBy(
        const Offset(-120, 0),
        timeStamp: const Duration(milliseconds: 600),
      );
      await tester.pump();
      expect(frame!.pages.length, 2);
      expect(frame!.pages.first.contextName, 'calendar/2028-02-29');
      expect(frame!.pages.last.contextName, 'calendar/2028-03-01');
      expect(
        frame!.pages.last.offset - frame!.pages.first.offset,
        closeTo(1, .00001),
      );
      final pages = find.byKey(const ValueKey('calendar-day-page'));
      expect(pages, findsNWidgets(2));
      expect(
        tester.getTopLeft(pages.first).dx,
        closeTo(frame!.pages.first.offset * 400, .01),
      );
      expect(
        tester.getTopLeft(pages.last).dx,
        closeTo(frame!.pages.last.offset * 400, .01),
      );
      expect(find.text('March task'), findsOneWidget);
      final held = frame!.pages.first.offset;
      await tester.pump(const Duration(seconds: 1));
      expect(frame!.pages.first.offset, held);
      await drag.moveBy(
        const Offset(100, 0),
        timeStamp: const Duration(seconds: 2),
      );
      await tester.pump();
      await drag.up(timeStamp: const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(frame!.pages.single.contextName, 'calendar/2028-02-29');
      expect(frame!.isFullScreen, isTrue);
      await tester.dragFrom(const Offset(360, 750), const Offset(-270, 0));
      await tester.pumpAndSettle();
      expect(frame!.pages.single.contextName, 'calendar/2028-03-01');
      await tester.tapAt(const Offset(350, 700));
      await tester.pumpAndSettle();
      expect(frame, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('day card follows a held pull and only dismisses on release', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    CalendarDayTransition? frame;
    final days = <String?>[];
    store.addTask('A task', '2028-02-29');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CalendarScreen(
            store: store,
            now: () => DateTime(2028, 2, 29),
            onDayChanged: days.add,
            onDayTransitionChanged: (value) => frame = value,
            taskListBuilder: (day, header) =>
                tasks.day_view_with_header(store, day, true, header) as Widget,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('calendar-day-2028-02-29')));
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        .scrollController!;
    final drag = await tester.startGesture(const Offset(190, 220));
    await drag.moveBy(
      const Offset(0, 30),
      timeStamp: const Duration(milliseconds: 100),
    );
    await tester.pump();
    await drag.moveBy(
      const Offset(30, 260),
      timeStamp: const Duration(milliseconds: 700),
    );
    await tester.pump();
    await drag.moveBy(
      const Offset(30, 0),
      timeStamp: const Duration(milliseconds: 900),
    );
    await tester.pump();
    final held = frame!;
    expect(held.bounds.width, lessThan(350));
    expect(held.bounds.center.dx, greaterThan(200));
    expect(held.cornerRadius, greaterThan(20));
    expect(held.contentBounds, held.bounds);
    expect(held.opacity, 1);
    expect(held.isFullScreen, isFalse);
    expect(scroll.offset, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(frame!.bounds, held.bounds);
    expect(days, ['2028-02-29']);
    await drag.up(timeStamp: const Duration(seconds: 3));
    await tester.pump();
    expect(frame!.bounds, held.bounds); // No jump at the handoff to closing.
    await tester.pump(const Duration(milliseconds: 32));
    // Release should continue immediately, rather than easing in from rest.
    expect(frame!.bounds.width, lessThan(held.bounds.width - 20));
    await tester.pumpAndSettle();
    expect(frame, isNull);
    expect(days, ['2028-02-29', null]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'reversing or cancelling a pull restores the day without scrolling its list',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      CalendarDayTransition? frame;
      for (var i = 0; i < 20; i++) {
        store.addTask('Task $i', '2028-02-29');
      }
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarScreen(
              store: store,
              now: () => DateTime(2028, 2, 29),
              onDayTransitionChanged: (value) => frame = value,
              taskListBuilder: (day, header) =>
                  tasks.day_view_with_header(store, day, true, header)
                      as Widget,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('calendar-day-2028-02-29')));
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<ReorderableListView>(find.byType(ReorderableListView))
          .scrollController!;
      var drag = await tester.startGesture(const Offset(360, 180));
      await drag.moveBy(
        const Offset(0, 30),
        timeStamp: const Duration(milliseconds: 100),
      );
      await tester.pump();
      await drag.moveBy(
        const Offset(-50, 250),
        timeStamp: const Duration(milliseconds: 600),
      );
      await tester.pump();
      expect(frame!.bounds.width, lessThan(350));
      await drag.moveBy(
        const Offset(40, -240),
        timeStamp: const Duration(milliseconds: 1100),
      );
      await tester.pump();
      expect(scroll.offset, 0);
      await drag.up(timeStamp: const Duration(milliseconds: 1400));
      await tester.pumpAndSettle();
      expect(frame!.isFullScreen, isTrue);
      expect(scroll.offset, 0);
      // A cancelled pointer must restore even past the dismissal threshold.
      drag = await tester.startGesture(const Offset(360, 180));
      await drag.moveBy(const Offset(0, 30));
      await tester.pump();
      await drag.moveBy(const Offset(0, 280));
      await tester.pump();
      expect(frame!.isFullScreen, isFalse);
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(frame!.isFullScreen, isTrue);
      // Scrolling a list that is away from its top keeps the card full size.
      scroll.jumpTo(400);
      await tester.pump();
      await tester.dragFrom(const Offset(360, 280), const Offset(0, 90));
      await tester.pumpAndSettle();
      expect(scroll.offset, lessThan(400));
      expect(frame!.isFullScreen, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'date cell expands to full screen and uses the draggable blank add-task row',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime(2028, 2, 28, 12);
      final inkFrames = <CalendarDayTransition?>[];
      store.addTask('Monday task', '2028-02-28');
      store.addTask('Leap task', '2028-02-29');
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PageView(
                children: [
                  CalendarScreen(
                    store: store,
                    now: () => now,
                    onDayTransitionChanged: inkFrames.add,
                    taskListBuilder: (day, header) =>
                        tasks.day_view_with_header(store, day, true, header)
                            as Widget,
                  ),
                  const SizedBox(),
                ],
              ),
            ),
          ),
        );
        expect(find.text('Monday task'), findsNothing);
        expect(find.text('Leap task'), findsNothing);
        expect(find.text('Calendar'), findsNothing);
        expect(find.text('Today'), findsNothing);
        expect(
          find.byKey(const ValueKey('calendar-dot-2028-02-29')),
          findsNothing,
        );
        final dateCell = find.byKey(const ValueKey('calendar-day-2028-02-29'));
        final cellRect = tester.getRect(dateCell);
        final expanding = find.byKey(const ValueKey('calendar-expanding-cell'));
        await tester.tap(dateCell);
        await tester.pump();
        final miniatureRect = tester.getRect(
          find.byKey(const ValueKey('calendar-preview-2028-02-29')),
        );
        expect(tester.getRect(expanding), miniatureRect);
        expect(inkFrames.last!.bounds, miniatureRect);
        expect(miniatureRect.top, greaterThan(cellRect.top + 22));
        expect(
          find.descendant(of: expanding, matching: find.text('29')),
          findsNothing,
        );
        expect(
          inkFrames.last!.contentBounds,
          tester.getRect(
            find.byKey(const ValueKey('calendar-preview-2028-02-29')),
          ),
        );
        expect((inkFrames.last?.opacity ?? 0), 0);
        await tester.pump(const Duration(milliseconds: 40));
        expect((inkFrames.last?.opacity ?? 0), inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 80));
        expect(inkFrames.last!.opacity, 1);
        expect(inkFrames.last!.bounds.width, inExclusiveRange(200, 400));
        await tester.pump(const Duration(milliseconds: 80));
        final halfway = tester.getRect(expanding);
        expect(inkFrames.last!.bounds, halfway);
        final transform = tester
            .widget<Transform>(
              find.byKey(const ValueKey('calendar-day-content-transform')),
            )
            .transform;
        expect(
          transform.entry(0, 0),
          closeTo(inkFrames.last!.contentBounds.width / 400, .0001),
        );
        expect(
          transform.entry(1, 1),
          closeTo(inkFrames.last!.contentBounds.height / 900, .0001),
        );
        expect(halfway.width, greaterThan(cellRect.width));
        expect(halfway.width, lessThan(400));
        expect(halfway.height, greaterThan(cellRect.height));
        expect(
          find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity > 0 && w.opacity < 1,
          ),
          findsWidgets,
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(expanding), const Rect.fromLTWH(0, 0, 400, 900));
        expect((inkFrames.last?.opacity ?? 0), 1);
        expect(find.text('Monday task'), findsNothing);
        expect(find.text('Leap task'), findsOneWidget);
        expect(find.text('Add a task'), findsNothing);
        final input = store.ensureAddRow('2028-02-29');
        final addHandle = find.byWidgetPredicate(
          (w) => w is ReorderableDragStartListener && w.index == 1,
        );
        final firstHandle = find.byWidgetPredicate(
          (w) => w is ReorderableDragStartListener && w.index == 0,
        );
        expect(
          tester
              .widget<TaskCheckbox>(
                find.descendant(
                  of: addHandle,
                  matching: find.byType(TaskCheckbox),
                ),
              )
              .placeholder,
          isTrue,
        );
        final drag = await tester.startGesture(tester.getCenter(addHandle));
        await drag.moveBy(const Offset(0, -10));
        await tester.pump();
        await drag.moveTo(tester.getCenter(firstHandle));
        await tester.pump(const Duration(milliseconds: 300));
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          store.ids(store.taskRowsQuery('2028-02-29'), 'order').first,
          input,
        );
        await tester.enterText(
          find.byWidgetPredicate(
            (w) => w is TextField && w.controller?.text == '',
          ),
          'A leap-day plan',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final ids = store.ids(store.tasksQuery('2028-02-29'));
        expect(ids.length, 2);
        expect(
          ids.map((id) => store.read(id, 'title')),
          contains('A leap-day plan'),
        );
        expect(store.ids(store.tasksQuery('2028-02-28')).length, 1);
        final ordered = store.ids(store.taskRowsQuery('2028-02-29'), 'order');
        expect(ordered.first, input);
        expect(store.read(ordered[1], 'title'), 'A leap-day plan');
        // The heading and tasks share a full-height viewport, so they can
        // travel through the same screen-top fade as the main task list.
        final list = find.byType(ReorderableListView);
        expect(tester.getRect(list), const Rect.fromLTWH(0, 0, 400, 900));
        final scroll = tester
            .widget<ReorderableListView>(list)
            .scrollController!;
        final back = find.byTooltip('Back to calendar');
        final headerTop = tester.getTopLeft(back).dy;
        expect(
          tester
              .getCenter(find.byKey(const ValueKey('calendar-day-heading')))
              .dx,
          closeTo(200, .01),
        );
        scroll.jumpTo(20);
        await tester.pump();
        expect(tester.getTopLeft(back).dy, headerTop - 20);
        scroll.jumpTo(0);
        await tester.pump();
        await tester.tap(find.byTooltip('Back to calendar'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getSize(expanding).width, lessThan(400));
        expect(inkFrames.last!.opacity, 1);
        await tester.pump(const Duration(milliseconds: 220));
        expect((inkFrames.last?.opacity ?? 0), inExclusiveRange(0, 1));
        await tester.pumpAndSettle();
        expect(find.text('Leap task'), findsNothing);
        expect((inkFrames.last?.opacity ?? 0), 0);
        expect(find.byKey(const ValueKey('calendar-day-page')), findsNothing);
        for (final velocity in [-600.0, 600.0]) {
          await tester.tap(
            find.byKey(const ValueKey('calendar-day-2028-02-29')),
          );
          await tester.pumpAndSettle();
          final frameStart = inkFrames.length;
          await tester.dragFrom(
            const Offset(200, 750),
            Offset(velocity.sign * 260, 0),
          );
          await tester.pumpAndSettle();
          expect(
            inkFrames
                .skip(frameStart)
                .any(
                  (frame) =>
                      frame != null &&
                      frame.pages.length == 2 &&
                      frame.pages.first.offset != 0 &&
                      frame.bounds == const Rect.fromLTWH(0, 0, 400, 900),
                ),
            isTrue,
          );
          expect(
            find.byKey(const ValueKey('calendar-day-page')),
            findsOneWidget,
          );
          final expected = velocity < 0
              ? DateTime(2028, 3, 1)
              : DateTime(2028, 2, 28);
          final pageContext = tester.element(
            find.byKey(const ValueKey('calendar-day-page')),
          );
          expect(
            tester
                .widget<Text>(
                  find.byKey(const ValueKey('calendar-day-heading')),
                )
                .data,
            MaterialLocalizations.of(pageContext).formatFullDate(expected),
          );
          expect(
            inkFrames.last!.contentBounds,
            const Rect.fromLTWH(0, 0, 400, 900),
          );
          await tester.tapAt(const Offset(350, 700));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('calendar-day-page')), findsNothing);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'months scroll vertically through leap days and past years; closing preserves position',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scroll = ScrollController();
      final selected = <String?>[];
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: CalendarScreen(
              store: store,
              scrollController: scroll,
              onDayChanged: selected.add,
              initialDate: DateTime(2028, 1, 31),
              now: () => DateTime(2028, 3, 4),
              taskListBuilder: (day, header) =>
                  Column(children: [header, Text('Tasks on $day')]),
            ),
          ),
        );
        final initialMonth = find.byKey(
          const ValueKey('calendar-month-2028-1'),
        );
        expect(tester.getTopLeft(find.text('January 2028')).dy, 42);
        expect(tester.getSize(initialMonth).height, 720);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -330));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(0));
        final leapDay = find.byKey(const ValueKey('calendar-day-2028-02-29'));
        await tester.ensureVisible(leapDay);
        await tester.pumpAndSettle();
        final cell = tester.getSize(leapDay);
        expect(cell.height, greaterThan(cell.width * 2));
        expect(
          tester
              .getSize(find.byKey(const ValueKey('calendar-month-2028-2')))
              .height,
          720,
        );
        await tester.tap(leapDay);
        await tester.pumpAndSettle();
        expect(find.text('Tasks on 2028-02-29'), findsOneWidget);
        final position = scroll.offset;
        await tester.tap(find.byTooltip('Back to calendar'));
        await tester.pumpAndSettle();
        expect(scroll.offset, position);
        scroll.jumpTo(-280);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('calendar-day-2027-12-29')));
        await tester.pumpAndSettle();
        expect(find.text('Tasks on 2027-12-29'), findsOneWidget);
        await tester.tap(find.byTooltip('Back to calendar'));
        await tester.pumpAndSettle();
        expect(selected, ['2028-02-29', null, '2027-12-29', null]);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
      }
    },
  );

  testWidgets(
    'main list only shows today and day tracking refreshes after midnight/resume',
    (tester) async {
      final now = DateTime.now();
      store.addTask('Visible today');
      store.addTask(
        'For tomorrow',
        IcareStore.dateKey(DateTime(now.year, now.month, now.day + 1)),
      );
      try {
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: tasks.view(store) as Widget)),
        );
        expect(find.text('Visible today'), findsOneWidget);
        expect(find.text('For tomorrow'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        var clock = DateTime(2026, 12, 31, 23, 59, 59);
        await tester.pumpWidget(
          MaterialApp(
            home: TodayTasks(now: () => clock, builder: (day) => Text(day)),
          ),
        );
        expect(find.text('2026-12-31'), findsOneWidget);
        clock = DateTime(2027, 1, 1);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('2027-01-01'), findsOneWidget);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        clock = DateTime(2027, 1, 3);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('2027-01-03'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
}
