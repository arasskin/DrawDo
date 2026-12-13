import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/calendar_screen.dart';
import 'package:cljd_icare/drawing_layout.dart';
import 'package:cljd_icare/task_actions.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

void main() {
  for (final calendar in [false, true]) {
    testWidgets(
      'ink follows action and weekday spacing without changing stored points ($calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync('icare-ink-space-');
        final store = IcareStore(
          dir.path,
          'ink-space',
          libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
        );
        store.database.edit(add: IcareStore.settingsFacts());
        final date = IcareStore.today();
        store.ensureMainListDay(date);
        store.addTask('First', date);
        store.addTask('Second', date);
        core.reset$BANG_(drawing.page_index, calendar ? 2 : 1);
        core.reset$BANG_(
          drawing.calendar_day,
          calendar ? 'calendar/$date' : null,
        );
        core.reset$BANG_(
          drawing.calendar_day_transition,
          calendar
              ? const CalendarDayTransition(
                  bounds: Rect.fromLTWH(0, 0, 400, 900),
                  viewport: Size(400, 900),
                  opacity: 1,
                )
              : null,
        );
        Future<int> alphaAt(double y) async {
          final painter = tester
              .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
              .painter!;
          final recorder = ui.PictureRecorder();
          painter.paint(ui.Canvas(recorder), const Size(400, 900));
          final picture = recorder.endRecording();
          final image = picture.toImageSync(400, 900);
          final pixels = (await tester.runAsync(() => image.toByteData()))!;
          final alpha = pixels.getUint8((y.round() * 400 + 320) * 4 + 3);
          image.dispose();
          picture.dispose();
          return alpha;
        }

        try {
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
          final list = tester.widget<ReorderableListView>(
            find.byType(ReorderableListView),
          );
          final controller = list.scrollController!;
          controller.jumpTo(0);
          await tester.pumpAndSettle();
          final layout = DrawingLayout.forController(controller);
          final first = find.widgetWithText(TaskActionTextField, 'First');
          final second = find.widgetWithText(TaskActionTextField, 'Second');
          final aboveY = tester.getTopLeft(first).dy + 10;
          final belowY = tester.getTopLeft(second).dy + 10;
          store.addStroke('calendar/$date', 'blue', [.8, aboveY]);
          final below = store.addStroke('calendar/$date', 'red', [.8, belowY]);
          final saved = store.strokePoints(below);
          await tester.pump();
          expect(await alphaAt(belowY), greaterThan(200));
          await tester.longPress(first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 70));
          Future<double> checkShift() async {
            final shift =
                tester.getTopLeft(second).dy + 10 - belowY + controller.offset;
            expect(shift, greaterThan(5));
            expect(layout.offsetForPoints(saved), closeTo(shift, .01));
            expect(layout.contentY(belowY + shift), closeTo(belowY, .01));
            expect(
              await alphaAt(belowY + shift - controller.offset),
              greaterThan(200),
            );
            expect(await alphaAt(belowY - controller.offset), 0);
            expect(await alphaAt(aboveY - controller.offset), greaterThan(200));
            expect(store.strokePoints(below), saved);
            return shift;
          }

          final partial = await checkShift();
          await tester.pumpAndSettle();
          final full = await checkShift();
          expect(full, greaterThan(partial));
          await tester.tap(find.byTooltip('Choose repeat weekdays'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 90));
          expect(await checkShift(), greaterThan(full));
          await tester.pumpAndSettle();
          await tester.tapAt(const Offset(350, 20));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          await checkShift();
          await tester.pumpAndSettle();
          expect(layout.offsetForPoints(saved), 0);
          expect(await alphaAt(belowY - controller.offset), greaterThan(200));
          expect(store.strokePoints(below), saved);
          await tester.pumpWidget(const SizedBox());
          expect(layout.offsetForPoints(saved), 0);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          core.reset$BANG_(drawing.calendar_day, null);
          core.reset$BANG_(drawing.calendar_day_transition, null);
          core.reset$BANG_(drawing.page_index, 0);
          store.close();
          dir.deleteSync(recursive: true);
        }
      },
    );
  }
}
