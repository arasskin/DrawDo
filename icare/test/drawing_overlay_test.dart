import 'package:cljd_icare/instrument_picker.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/calendar_screen.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;

void main() {
  testWidgets(
    'cursor places on unused double taps without opening picker or stealing controls',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final dir = Directory.systemTemp.createTempSync('icare-cursor-');
      final store = IcareStore(
        dir.path,
        'cursor',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts());
      core.reset$BANG_(drawing.page_index, 1);
      core.reset$BANG_(drawing.calendar_day, null);
      var buttonTaps = 0;
      final text = TextEditingController();
      final scroll = ScrollController();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: CursorTapSurface(
                child: Stack(
                  children: [
                    SingleChildScrollView(
                      controller: scroll,
                      child: SizedBox(
                        height: 1800,
                        width: 400,
                        child: Stack(
                          children: [
                            Positioned(
                              left: 245,
                              top: 380,
                              width: 100,
                              height: 40,
                              child: TextButton(
                                onPressed: () => buttonTaps++,
                                child: const Text('Action'),
                              ),
                            ),
                            Positioned(
                              left: 150,
                              top: 445,
                              width: 150,
                              child: TextField(
                                key: const ValueKey('cursor-nearby-field'),
                                controller: text,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    drawing.view_for_date(store, IcareStore.today()) as Widget,
                  ],
                ),
              ),
            ),
          ),
        );
        final pen = find.byKey(const ValueKey('coloring-pen'));
        Future<void> doubleTapAt(Offset point) async {
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(point);
          await tester.pumpAndSettle();
        }

        const center = Offset(200, 400);
        final initialPosition = tester.getCenter(pen);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), initialPosition);
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        await doubleTapAt(center);
        expect(tester.getCenter(pen), center);
        expect(store.ids(store.strokesQuery()), isEmpty);
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        // Both controls are within the cursor's grab radius, yet win normal taps.
        await tester.tap(find.text('Action'));
        await tester.pumpAndSettle();
        expect(buttonTaps, 1);
        await doubleTapAt(tester.getCenter(find.text('Action')));
        expect(buttonTaps, 3);
        expect(tester.getCenter(pen), center);
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        final field = find.byKey(const ValueKey('cursor-nearby-field'));
        await tester.tap(field);
        await tester.pump();
        expect(tester.testTextInput.isVisible, true);
        expect(tester.getCenter(pen), center);
        await tester.enterText(field, 'Still editable');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        // A real scroll outside the radius keeps the tool in viewport space.
        await tester.dragFrom(const Offset(30, 700), const Offset(0, -120));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(0));
        expect(tester.getCenter(pen), center);
        scroll.jumpTo(
          500,
        ); // Keep the controls away from subsequent test grabs.
        await tester.pumpAndSettle();
        for (final offset in [
          const Offset(-35, 0),
          const Offset(-75, -75),
          const Offset(0, -105),
          const Offset(55, -55),
          const Offset(100, 0),
          const Offset(55, 55),
          const Offset(0, 75),
          const Offset(-55, 55),
        ]) {
          final before = tester.getCenter(pen);
          final grab = before + offset;
          final padOffset = offset / offset.distance * instrumentGripRadius;
          final hold = await tester.startGesture(grab);
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.getCenter(pen), before);
          expect(
            (tester.getCenter(find.byKey(const ValueKey('instrument-holder'))) -
                    (before + padOffset))
                .distance,
            lessThan(.001),
          );
          await hold.moveBy(const Offset(4, 3));
          await tester.pump();
          expect(tester.getCenter(pen), before + const Offset(4, 3));
          expect(
            (tester.getCenter(find.byKey(const ValueKey('instrument-holder'))) -
                    (before + padOffset + const Offset(4, 3)))
                .distance,
            lessThan(.001),
          );
          await hold.up();
          await tester.pumpAndSettle();
        }
        expect(store.ids(store.strokesQuery()).length, 8);
        double padOpacity() => tester
            .widget<FadeTransition>(
              find.descendant(
                of: find.byKey(const ValueKey('instrument-holder-visibility')),
                matching: find.byType(FadeTransition),
              ),
            )
            .opacity
            .value;
        // Short taps do not reveal the pad before opening the picker.
        final tap = tester.getCenter(pen);
        final nearTap = await tester.startGesture(tap + const Offset(-65, 0));
        await tester.pump(const Duration(milliseconds: 150));
        expect(padOpacity(), 0);
        await nearTap.up();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), tap);
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        expect(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
          tap + instrumentGripOffset,
        );
        await tester.tapAt(const Offset(30, 150));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        expect(store.ids(store.strokesQuery()).length, 8);
        final scrollBefore = scroll.offset;
        final carry = await tester.startGesture(tap + const Offset(-70, -30));
        await carry.moveBy(const Offset(25, 40));
        await tester.pump();
        expect(tester.getCenter(pen), tap + const Offset(25, 40));
        expect(scroll.offset, scrollBefore);
        await tester.pump(const Duration(milliseconds: 100));
        expect(padOpacity(), 1);
        await carry.cancel();
        await tester.pump();
        expect(store.ids(store.strokesQuery()).length, 8);
        // The invisible square around the circle must not become a grab target.
        final outsideCircle = tester.getCenter(pen) + const Offset(100, 100);
        await doubleTapAt(outsideCircle);
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        // Placement must not carry the previous hold's fade to the new spot.
        expect(padOpacity(), 0);
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), outsideCircle);
        await tester.tap(pen);
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(30, 150));
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), outsideCircle);
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        // A fast carry has a short, capped glide that slows down and settles.
        await doubleTapAt(const Offset(180, 340));
        final fastCarry = await tester.startGesture(
          tester.getCenter(pen) + const Offset(-60, 0),
          pointer: 21,
        );
        await fastCarry.moveBy(
          const Offset(35, 20),
          timeStamp: const Duration(milliseconds: 10),
        );
        await tester.pump(const Duration(milliseconds: 10));
        await fastCarry.moveBy(
          const Offset(20, 15),
          timeStamp: const Duration(milliseconds: 20),
        );
        await tester.pump(const Duration(milliseconds: 10));
        final releasedAt = tester.getCenter(pen);
        await fastCarry.up(timeStamp: const Duration(milliseconds: 21));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 32));
        final earlyGlide = tester.getCenter(pen);
        expect((earlyGlide - releasedAt).distance, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 32));
        final laterGlide = tester.getCenter(pen);
        expect(
          (laterGlide - earlyGlide).distance,
          lessThan((earlyGlide - releasedAt).distance),
        );
        await tester.pump(const Duration(seconds: 2));
        final settledAt = tester.getCenter(pen);
        expect((settledAt - releasedAt).distance, lessThanOrEqualTo(89));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.getCenter(pen), settledAt);
        final pausedCarry = await tester.startGesture(
          settledAt + const Offset(-60, 0),
          pointer: 24,
        );
        await pausedCarry.moveBy(
          const Offset(-25, -15),
          timeStamp: const Duration(milliseconds: 20),
        );
        await tester.pump(const Duration(milliseconds: 20));
        await pausedCarry.moveBy(
          const Offset(-10, -5),
          timeStamp: const Duration(milliseconds: 40),
        );
        await tester.pump(const Duration(milliseconds: 20));
        final pausedAt = tester.getCenter(pen);
        await tester.pump(const Duration(milliseconds: 200));
        await pausedCarry.up(timeStamp: const Duration(milliseconds: 240));
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), pausedAt);
        // A second finger inside the radius cannot take over an active grab.
        final primary = await tester.startGesture(
          pausedAt + const Offset(-60, 0),
          pointer: 22,
        );
        await primary.moveBy(const Offset(-25, 25));
        await tester.pump();
        final heldAt = tester.getCenter(pen);
        final secondary = await tester.startGesture(
          heldAt + const Offset(60, 0),
          pointer: 23,
        );
        await secondary.moveBy(const Offset(-90, 70));
        await tester.pump();
        expect(tester.getCenter(pen), heldAt);
        await secondary.up();
        await primary.moveBy(const Offset(5, 4));
        await tester.pump();
        expect(tester.getCenter(pen), heldAt + const Offset(5, 4));
        await primary.up();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), heldAt + const Offset(5, 4));
        final restingAt = tester.getCenter(pen);
        final friend = store.addFriend('ab' * 32);
        store.expand(friend);
        core.reset$BANG_(drawing.page_index, 0);
        await tester.pump();
        await doubleTapAt(const Offset(30, 150));
        expect(tester.getCenter(pen), restingAt);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        text.dispose();
        scroll.dispose();
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'calendar ink survives month rollover, restart and erasing in the new origin',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final dir = Directory.systemTemp.createTempSync('icare-grid-origin-');
      IcareStore open() => IcareStore(
        dir.path,
        'grid-origin',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      var store = open();
      store.database.edit(add: IcareStore.settingsFacts(color: 'red'));
      var clock = DateTime(2026, 11, 30, 23, 59, 59);
      final grid = drawing.scroll_controller_for(
        core.keyword.$_invoke$1('calendar'),
      );
      core.reset$BANG_(drawing.page_index, 2);
      core.reset$BANG_(drawing.calendar_day, null);
      core.reset$BANG_(drawing.calendar_grid_offset, 0.0);
      Widget app() => MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              CalendarScreen(
                store: store,
                now: () => clock,
                scrollController: grid,
                onGridOffsetChanged: (offset) =>
                    core.reset$BANG_(drawing.calendar_grid_offset, offset),
                taskListBuilder: (_, header) => header,
              ),
              drawing.view_for_date(store, IcareStore.dateKey(clock)) as Widget,
            ],
          ),
        ),
      );
      Future<int> alphaAt(Offset point) async {
        final painter = tester
            .widget<CustomPaint>(
              find.byKey(const ValueKey('calendar-grid-ink')),
            )
            .painter!;
        final recorder = ui.PictureRecorder();
        painter.paint(ui.Canvas(recorder), const Size(400, 900));
        final picture = recorder.endRecording();
        final image = picture.toImageSync(400, 900);
        final bytes = (await tester.runAsync(() => image.toByteData()))!;
        final result = bytes.getUint8(
          (point.dy.round() * 400 + point.dx.round()) * 4 + 3,
        );
        image.dispose();
        picture.dispose();
        return result;
      }

      try {
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        final november = find.byKey(const ValueKey('calendar-day-2026-11-15'));
        final point = tester.getCenter(november);
        final oldInk = store.addStroke('calendar', 'red', [
          point.dx / 400,
          point.dy,
        ]);
        final original = store.strokePoints(oldInk);
        await tester.pump();
        expect(await alphaAt(point), greaterThan(200));
        // Calendar ink must be inside the same filter as the month grid.
        final inkLayer = find.byKey(const ValueKey('calendar-grid-ink'));
        final blur = find.ancestor(
          of: inkLayer,
          matching: find.byType(ImageFiltered),
        );
        expect(blur, findsOneWidget);
        await tester.tap(november);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.widget<ImageFiltered>(blur).enabled, isTrue);
        expect(
          await alphaAt(point),
          greaterThan(200),
        ); // The backing ink remains intact.
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(350, 600));
        await tester.pumpAndSettle();
        expect(tester.widget<ImageFiltered>(blur).enabled, isFalse);
        clock = DateTime(2026, 12, 1);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.getCenter(november), point);
        expect(await alphaAt(point), greaterThan(200));
        // Simulate a legacy November drawing with no stored origin, then restart
        // in December. Saved geometry must not be rewritten to repair it.
        await tester.pumpWidget(const SizedBox());
        store.database.edit(
          remove: [Triple(0, Attribute.calendarGridOrigin, '2026-11-01')],
        );
        store.close();
        store = open();
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(store.read(0, 'calendarGridOrigin'), '2026-11-01');
        expect(core.deref(drawing.calendar_grid_offset), 720.0);
        expect(
          find.byKey(const ValueKey('calendar-day-2026-12-15')),
          findsOneWidget,
        );
        grid.jumpTo(-720);
        await tester.pumpAndSettle();
        expect(tester.getCenter(november), point);
        expect(await alphaAt(point), greaterThan(200));
        expect(store.strokePoints(oldInk), original);
        grid.jumpTo(0);
        store.setColor('blue');
        await tester.pumpAndSettle();
        final pen = find.byKey(const ValueKey('coloring-pen'));
        final stroke = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await stroke.moveTo(const Offset(200, 300));
        await tester.pump();
        expect(
          await alphaAt(const Offset(200, 300) + instrumentTipOffset('blue')),
          255,
        );
        await stroke.up();
        await tester.pumpAndSettle();
        final newInk = store
            .ids(store.strokesQuery())
            .singleWhere((id) => id != oldInk);
        final inkPoint = const Offset(200, 300) + instrumentTipOffset('blue');
        expect(
          store.strokePoints(newInk).last,
          closeTo(inkPoint.dy + 720, .001),
        );
        expect(await alphaAt(inkPoint), greaterThan(200));
        await tester.pumpWidget(const SizedBox());
        store.close();
        store = open();
        clock = DateTime(2027, 1, 1);
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        expect(core.deref(drawing.calendar_grid_offset), 1440.0);
        grid.jumpTo(-720); // Back to December in the January-centered view.
        store.setColor('eraser');
        await tester.pumpAndSettle();
        expect(await alphaAt(inkPoint), greaterThan(200));
        final erase = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await erase.moveTo(inkPoint);
        await tester.pump();
        await erase.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()), [oldInk]);
        expect(store.strokePoints(oldInk), original);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        core.reset$BANG_(drawing.calendar_grid_offset, 0.0);
        core.reset$BANG_(drawing.page_index, 0);
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'day ink remains continuous while grid ink belongs to the calendar background',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-ink-fade-');
      final store = IcareStore(
        dir.path,
        'fade-test',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts());
      store.addStroke('calendar/2026-11-15', 'red', [.5, 300.0]);
      store.addStroke('calendar/2026-11-15', 'green', [.5, -40.0]);
      store.addStroke('calendar', 'blue', [.125, 300.0]);
      store.addStroke('calendar', 'blue', [.6, 360.0]);
      store.addStroke('calendar/2026-11-15', 'highlighter-yellow', [
        .5,
        500.0,
        .7,
        500.0,
      ]);
      core.reset$BANG_(drawing.page_index, 2);
      core.reset$BANG_(drawing.calendar_day, 'calendar/2026-11-15');
      core.reset$BANG_(drawing.calendar_day_transition, null);
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: drawing.view_for_date(store, '2026-11-15') as Widget,
            ),
          ),
        );
        // A restored open day must not briefly show grid ink before its
        // transition geometry is published after the first layout.
        final initialRecorder = ui.PictureRecorder();
        tester
            .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
            .painter!
            .paint(ui.Canvas(initialRecorder), const Size(400, 900));
        final initialPicture = initialRecorder.endRecording();
        final initialImage = initialPicture.toImageSync(400, 900);
        final initialPixels = (await tester.runAsync(
          () => initialImage.toByteData(),
        ))!;
        expect(initialPixels.getUint8((300 * 400 + 50) * 4 + 3), 0);
        initialImage.dispose();
        initialPicture.dispose();
        final pencilAlphaBySize = <bool, int>{};
        for (final (opacity, full) in [
          (0.0, false),
          (.4, false),
          (1.0, true),
          (1.0, false),
          (.6, false),
          (0.0, false),
        ]) {
          final bounds = full
              ? const Rect.fromLTWH(0, 0, 400, 900)
              : const Rect.fromLTWH(100, 225, 200, 450);
          core.reset$BANG_(
            drawing.calendar_day_transition,
            CalendarDayTransition(
              bounds: bounds,
              viewport: const Size(400, 900),
              opacity: opacity,
            ),
          );
          await tester.pump();
          final painter = tester
              .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
              .painter!;
          final recorder = ui.PictureRecorder();
          painter.paint(ui.Canvas(recorder), const Size(400, 900));
          final picture = recorder.endRecording();
          final rendered = picture.toImageSync(400, 900);
          final pixels = (await tester.runAsync(() => rendered.toByteData()))!;
          int inkAlpha(double x, double y) {
            final px = (bounds.left + x * bounds.width / 400).floor();
            final py = (bounds.top + y * bounds.height / 900).floor();
            return pixels.getUint8((py * 400 + px) * 4 + 3);
          }

          // A miniature pencil dot has partial pixel coverage, but that
          // coverage must stay constant throughout the transition's fade.
          final pencilAlpha = inkAlpha(200, 300);
          expect(pencilAlpha, greaterThan(50));
          expect(
            pencilAlpha,
            pencilAlphaBySize.putIfAbsent(full, () => pencilAlpha),
          );
          expect(pixels.getUint8((300 * 400 + 50) * 4 + 3), 0);
          expect(inkAlpha(240, 506), closeTo(255 * .26, 1));
          expect(inkAlpha(240, 510), 0);
          // Grid ink is absent from the global overlay; the calendar paints it.
          expect(pixels.getUint8((360 * 400 + 240) * 4 + 3), 0);
          if (!full) {
            expect(pixels.getUint8((300 * 400 + 200) * 4 + 3), 0);
          }
          rendered.dispose();
          picture.dispose();
        }
        store.addStroke('calendar/2026-11-16', 'blue', [.1, 300.0]);
        core.reset$BANG_(
          drawing.calendar_day_transition,
          const CalendarDayTransition(
            bounds: Rect.fromLTWH(0, 0, 400, 900),
            viewport: Size(400, 900),
            opacity: 1,
            pages: [
              CalendarDayPage('calendar/2026-11-15', -.3),
              CalendarDayPage('calendar/2026-11-16', .7),
            ],
          ),
        );
        await tester.pump();
        final painter = tester
            .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
            .painter!;
        final recorder = ui.PictureRecorder();
        painter.paint(ui.Canvas(recorder), const Size(400, 900));
        final picture = recorder.endRecording();
        final rendered = picture.toImageSync(400, 900);
        final pixels = (await tester.runAsync(() => rendered.toByteData()))!;
        // Both days' drawings share the exact offsets of their sliding lists.
        expect(pixels.getUint8((300 * 400 + 80) * 4 + 3), 255);
        expect(pixels.getUint8((300 * 400 + 320) * 4 + 3), 255);
        expect(pixels.getUint8((300 * 400 + 200) * 4 + 3), 0);
        rendered.dispose();
        picture.dispose();
      } finally {
        await tester.pumpWidget(const SizedBox());
        core.reset$BANG_(drawing.calendar_day, null);
        core.reset$BANG_(drawing.calendar_day_transition, null);
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'slow drift during a hold does not jump on the first drawing move',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final dir = Directory.systemTemp.createTempSync('icare-hold-drift-');
      final store = IcareStore(
        dir.path,
        'hold-drift',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts());
      core.reset$BANG_(drawing.page_index, 0);
      core.reset$BANG_(drawing.calendar_day, null);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: drawing.view_for_date(store, IcareStore.today()) as Widget,
            ),
          ),
        );
        final pen = find.byKey(const ValueKey('coloring-pen'));
        for (final grip in [
          Offset.zero,
          instrumentGripOffset + const Offset(8, 10),
        ]) {
          for (final drift in [const Offset(7, 5), const Offset(-6, -4)]) {
            final before = tester.getCenter(pen);
            final down = before + grip;
            final oldInk = store.ids(store.strokesQuery());
            final gesture = await tester.startGesture(down);
            await tester.pump(const Duration(milliseconds: 200));
            await gesture.moveTo(down + drift);
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.getCenter(pen), before);
            final liveInk = store
                .ids(store.strokesQuery())
                .singleWhere((id) => !oldInk.contains(id));
            expect(store.strokePoints(liveInk), hasLength(2));
            const firstMove = Offset(1, .5);
            await gesture.moveTo(down + drift + firstMove);
            await tester.pump();
            expect(tester.getCenter(pen), before + firstMove);
            // Even sub-four-pixel movement is published before lifting.
            expect(store.strokePoints(liveInk), hasLength(4));
            const nextMove = Offset(6, 4);
            await gesture.moveTo(down + drift + nextMove);
            await tester.pump();
            expect(tester.getCenter(pen), before + nextMove);
            expect(store.strokePoints(liveInk), hasLength(6));
            await gesture.up();
            await tester.pumpAndSettle();
            expect(store.ids(store.strokesQuery()).length, oldInk.length + 1);
          }
        }
        expect(store.ids(store.strokesQuery()).length, 4);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'global pen stays put across scrolling and page changes, with contextual ink',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 60, bottom: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final dir = Directory.systemTemp.createTempSync('icare-pen-');
      final store = IcareStore(
        dir.path,
        'pen-test',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts(color: 'red'));
      final friendTransition = AnimationController(
        vsync: tester,
        duration: const Duration(milliseconds: 300),
      );
      core.reset$BANG_(drawing.expand_transition, friendTransition);
      final pages = drawing.page_controller();
      final scroll = drawing.scroll_controller_for(
        core.keyword.$_invoke$1('calendar'),
      );
      core.reset$BANG_(drawing.calendar_day, null);
      core.reset$BANG_(drawing.page_index, 0);
      final pen = find.byKey(const ValueKey('coloring-pen'));
      final fade = find.byKey(const ValueKey('screen-top-fade'));
      double holderOpacity() => tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byKey(const ValueKey('instrument-holder-visibility')),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  PageView(
                    controller: pages,
                    physics: const BouncingScrollPhysics(),
                    onPageChanged: (page) =>
                        core.reset$BANG_(drawing.page_index, page),
                    children: [
                      for (final context in ['home', 'my-list'])
                        SingleChildScrollView(
                          controller: drawing.scroll_controller_for(
                            core.keyword.$_invoke$1(context),
                          ),
                          child: const SizedBox(height: 1800, width: 400),
                        ),
                      CalendarScreen(
                        store: store,
                        now: () => DateTime(2026, 11, 1),
                        scrollController: scroll,
                        onDayTransitionChanged: (frame) => core.reset$BANG_(
                          drawing.calendar_day_transition,
                          frame,
                        ),
                        onDayChanged: (day) => core.reset$BANG_(
                          drawing.calendar_day,
                          day == null ? null : 'calendar/$day',
                        ),
                        taskListBuilder: (day, header) => SingleChildScrollView(
                          controller: drawing.scroll_controller_for(
                            'calendar/$day',
                          ),
                          child: Column(
                            children: [header, const SizedBox(height: 1800)],
                          ),
                        ),
                      ),
                    ],
                  ),
                  drawing.view_for_date(store, '2026-11-15') as Widget,
                ],
              ),
            ),
          ),
        );
        final blur = find.descendant(
          of: fade,
          matching: find.byType(BackdropFilter),
        );
        for (final page in [0, 1, 2]) {
          pages.jumpToPage(page);
          await tester.pumpAndSettle();
          expect(tester.getRect(fade), const Rect.fromLTWH(0, 0, 400, 60));
          expect(blur, findsNothing);
        }
        pages.jumpToPage(2);
        await tester.pumpAndSettle();
        expect(holderOpacity(), 0);
        final corner = tester.getCenter(pen);
        expect(corner, const Offset(346, 812) - instrumentGripOffset);
        expect(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
          const Offset(346, 812),
        );
        await tester.drag(pen, const Offset(-130, -210));
        await tester.pumpAndSettle();
        expect((tester.getCenter(pen) - corner).distance, greaterThan(30));
        final beforePress = tester.getCenter(pen);
        const grab = Offset(9, 12);
        final stroke = await tester.startGesture(
          beforePress + instrumentGripOffset + grab,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 100));
        expect(holderOpacity(), 1);
        expect((tester.getCenter(pen) - beforePress).distance, lessThan(.001));
        await stroke.moveTo(
          const Offset(200, 300) + instrumentGripOffset + grab,
        );
        await tester.pump();
        expect(tester.getCenter(pen), const Offset(200, 300));
        await stroke.up();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), const Offset(200, 300));
        final strokes = store.ids(store.strokesQuery());
        expect(strokes, hasLength(1));
        expect(store.read(strokes.single, 'page'), 'calendar');
        expect(store.strokePoints(strokes.single), isNotEmpty);
        scroll.jumpTo(60);
        await tester.pump();
        expect(tester.getCenter(pen), const Offset(200, 300));
        await tester.tap(pen);
        await tester.pump();
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        await tester.pumpAndSettle();
        await tester.dragFrom(
          tester.getCenter(pen) + const Offset(0, 44),
          const Offset(0, -44),
        );
        await tester.pumpAndSettle();
        expect(store.penColor, 'orange');
        expect(tester.getCenter(pen), const Offset(200, 300));
        expect(scroll.offset, 60);
        await tester.tapAt(tester.getCenter(pen));
        await tester.pumpAndSettle();
        final edge = await tester.startGesture(const Offset(260, 650));
        await edge.moveBy(const Offset(-130, 0));
        await tester.pump();
        await edge.moveBy(const Offset(-50, 0));
        await tester.pump();
        expect(
          pages.position.pixels,
          greaterThan(pages.position.maxScrollExtent),
        );
        expect(tester.getTopLeft(fade), Offset.zero);
        expect(tester.getSize(fade).width, 400);
        expect(blur, findsNothing);
        expect(tester.getCenter(pen), const Offset(200, 300));
        await edge.up();
        await tester.pumpAndSettle();

        // A stationary pen must not ride with the page, even halfway through a swipe.
        final swipe = await tester.startGesture(const Offset(120, 650));
        await swipe.moveBy(const Offset(30, 0));
        await tester.pump();
        await swipe.moveBy(const Offset(140, 0));
        await tester.pump();
        expect(pages.position.pixels, lessThan(800));
        expect(tester.getCenter(pen), const Offset(200, 300));
        await swipe.cancel();
        await tester.pumpAndSettle();
        for (final page in [0, 1, 2, 0, 2]) {
          pages.jumpToPage(page);
          await tester.pumpAndSettle();
          expect(tester.getCenter(pen), const Offset(200, 300));
          if (page < 2) {
            drawing
                .scroll_controller_for(
                  core.keyword.$_invoke$1(page == 0 ? 'home' : 'my-list'),
                )
                .jumpTo(100);
            await tester.pump();
            expect(tester.getCenter(pen), const Offset(200, 300));
          }
        }

        // Opening a date keeps the pen in place and switches only the ink context.
        await tester.tap(find.byKey(const ValueKey('calendar-day-2026-11-15')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getCenter(pen), const Offset(200, 300));
        await tester.pumpAndSettle();
        final dayScroll = drawing.scroll_controller_for('calendar/2026-11-15');
        dayScroll.jumpTo(100);
        await tester.pump();
        expect(tester.getCenter(pen), const Offset(200, 300));
        final dayStroke = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await dayStroke.moveTo(const Offset(230, 350));
        await tester.pump();
        await dayStroke.up();
        await tester.pumpAndSettle();
        final dayInk = store
            .ids(store.strokesQuery())
            .singleWhere(
              (id) => store.read(id, 'page') == 'calendar/2026-11-15',
            );
        final points = store.strokePoints(dayInk);
        // The primitive's center is the brush point, including scroll offset.
        expect(points[0] * 400, closeTo(200, .001));
        expect(points[1], closeTo(400, .001));
        expect(points[points.length - 2] * 400, closeTo(230, .001));
        expect(points.last, closeTo(450, .001));
        expect(tester.getCenter(pen), const Offset(230, 350));
        // Today's main list uses this same dated ink, with its own viewport.
        pages.jumpToPage(1);
        await tester.pumpAndSettle();
        drawing
            .scroll_controller_for(core.keyword.$_invoke$1('my-list'))
            .jumpTo(100);
        store.setColor('eraser');
        await tester.pump();
        final erase = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await erase.moveTo(const Offset(225, 345));
        await tester.pump();
        await erase.moveTo(const Offset(230, 350));
        await tester.pump();
        await erase.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()), isNot(contains(dayInk)));
        expect(store.ids(store.strokesQuery()), contains(strokes.single));
        store.setColor('red');
        pages.jumpToPage(2);
        await tester.pumpAndSettle();
        dayScroll.jumpTo(0);
        await tester.pump();
        await tester.tap(find.byTooltip('Back to calendar'));
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), const Offset(230, 350));

        // Friend expansion leaves the tool on home, veiled and inaccessible.
        pages.jumpToPage(0);
        await tester.pumpAndSettle();
        final friend = store.addFriend('ab' * 32);
        store.expand(friend);
        await tester.pump();
        expect(
          tester
              .widget<IgnorePointer>(
                find.byKey(const ValueKey('instrument-access')),
              )
              .ignoring,
          isTrue,
        );
        friendTransition.forward();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), const Offset(230, 350));
        final access = find.byKey(const ValueKey('instrument-access'));
        expect(tester.widget<IgnorePointer>(access).ignoring, isTrue);
        // Blur belongs to the friend foreground now, not to a fake filter
        // around the tool that would still paint over the friend's content.
        expect(find.byKey(const ValueKey('instrument-backdrop')), findsNothing);
        await tester.tapAt(tester.getCenter(pen));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        final beforeBlockedDraw = store.ids(store.strokesQuery());
        final friendStroke = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await friendStroke.moveTo(const Offset(260, 370));
        await tester.pump();
        await friendStroke.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()), beforeBlockedDraw);
        expect(tester.getCenter(pen), const Offset(230, 350));
        friendTransition.reverse();
        await tester.pump(const Duration(milliseconds: 150));
        expect(tester.widget<IgnorePointer>(access).ignoring, isTrue);
        await tester.pumpAndSettle();
        expect(tester.widget<IgnorePointer>(access).ignoring, isTrue);
        store.expand(0);
        await tester.pumpAndSettle();
        expect(tester.widget<IgnorePointer>(access).ignoring, isFalse);
        expect(tester.getCenter(pen), const Offset(230, 350));
        await tester.tapAt(tester.getCenter(pen));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        await tester.tapAt(tester.getCenter(pen));
        await tester.pumpAndSettle();
        pages.jumpToPage(2);
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), const Offset(230, 350));

        // A cancelled carry settles at its last position instead of leaving
        // stale gesture state that prevents the palette or future drags.
        final carry = await tester.startGesture(tester.getCenter(pen));
        await carry.moveBy(const Offset(0, 30));
        await tester.pump();
        await carry.moveBy(const Offset(25, 30));
        await tester.pump();
        final cancelledAt = tester.getCenter(pen);
        await carry.cancel();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), cancelledAt);
        expect(holderOpacity(), 0);
        await tester.tap(pen);
        await tester.pump();
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        await tester.pumpAndSettle();
        expect(holderOpacity(), 1);
        final selectedPosition = tester.getCenter(pen);
        final savedInk = store.ids(store.strokesQuery());
        final selectedColor = store.penColor;
        // The selected instrument belongs to the ribbon while it is open;
        // only the separate grip can reposition the whole control.
        await tester.dragFrom(selectedPosition, const Offset(0, -44));
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), selectedPosition);
        expect(store.penColor, isNot(selectedColor));
        expect(store.ids(store.strokesQuery()), savedInk);
        store.setColor(selectedColor);
        await tester.pumpAndSettle();
        final selectedDrag = await tester.startGesture(
          selectedPosition + instrumentGripOffset + const Offset(-39, 0),
        );
        await tester.pump();
        expect(store.ids(store.strokesQuery()), savedInk);
        expect(holderOpacity(), 1);
        expect(tester.getCenter(pen), selectedPosition);
        expect(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
          selectedPosition + instrumentGripOffset,
        );
        await selectedDrag.moveBy(const Offset(50, -70));
        await tester.pump();
        expect(tester.getCenter(pen), selectedPosition + const Offset(50, -70));
        expect(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
          tester.getCenter(pen) + instrumentGripOffset,
        );
        expect(
          tester.getCenter(
            find.byKey(const ValueKey('instrument-selection-slot')),
          ),
          tester.getCenter(pen),
        );
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        await selectedDrag.up();
        await tester.pumpAndSettle();
        expect(holderOpacity(), 1);
        expect(store.ids(store.strokesQuery()), savedInk);
        expect(store.penColor, selectedColor);
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        // Holding the same handle activates the selected tool. The ribbons
        // get out of the way during the stroke and return on release.
        final beforePickerDraw = tester.getCenter(pen);
        final pickerDraw = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pen-palette')), findsNothing);
        expect(tester.getCenter(pen), beforePickerDraw);
        await pickerDraw.moveBy(const Offset(20, -20));
        await tester.pump();
        expect(tester.getCenter(pen), beforePickerDraw + const Offset(20, -20));
        await pickerDraw.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()).length, savedInk.length + 1);
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        final drawnFromPicker = store
            .ids(store.strokesQuery())
            .firstWhere((id) => !savedInk.contains(id));
        expect(store.read(drawnFromPicker, 'color'), selectedColor);
        // Erasing is also available directly from the open picker's handle.
        store.setColor('eraser');
        await tester.pumpAndSettle();
        final pickerErase = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('instrument-holder'))),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          store.ids(store.strokesQuery()),
          isNot(contains(drawnFromPicker)),
        );
        await pickerErase.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pen-palette')), findsOneWidget);
        store.setColor(selectedColor);
        await tester.pumpAndSettle();
        final inkAfterPicker = store.ids(store.strokesQuery()).length;
        // Drawing is still available with the picker closed as well.
        await tester.tapAt(tester.getCenter(pen));
        await tester.pumpAndSettle();
        expect(holderOpacity(), 0);
        final drawAgain = await tester.startGesture(tester.getCenter(pen));
        await tester.pump(const Duration(milliseconds: 600));
        await drawAgain.moveBy(const Offset(20, 20));
        await tester.pump();
        await drawAgain.up();
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()).length, inkAfterPicker + 1);
        // The tool reaches the viewport edge even when its thumb pad extends
        // beyond the right/bottom edges. The pad must not inset the drag limits.
        final edgeDrag = await tester.startGesture(tester.getCenter(pen));
        await edgeDrag.moveTo(const Offset(390, 880));
        await tester.pump();
        await edgeDrag.cancel();
        await tester.pumpAndSettle();
        expect(tester.getCenter(pen), const Offset(372, 838));
        final gripRect = tester.getRect(
          find.byKey(const ValueKey('instrument-holder')),
        );
        expect(gripRect.right, greaterThan(400));
        expect(gripRect.bottom, greaterThan(900));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        core.reset$BANG_(drawing.expand_transition, null);
        friendTransition.dispose();
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
