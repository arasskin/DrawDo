import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/drawing_actions.dart';
import 'package:cljd_icare/drawing_text.dart';
import 'package:cljd_icare/instrument_picker.dart';
import 'package:cljd_icare/calendar_screen.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

void main() {
  for (final calendar in [false, true]) {
    testWidgets(
      'canvas content extends the list and stays put after editing ($calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final dir = Directory.systemTemp.createTempSync('icare-ink-extent-');
        final store = IcareStore(
          dir.path,
          'ink-extent',
          libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
        );
        store.database.edit(add: IcareStore.settingsFacts());
        final date = IcareStore.today();
        store.ensureMainListDay(date);
        store.setColor('text-dekko');
        core.reset$BANG_(drawing.page_index, calendar ? 2 : 1);
        core.reset$BANG_(
          drawing.calendar_day,
          calendar ? 'calendar/$date' : null,
        );
        core.reset$BANG_(
          drawing.calendar_day_transition,
          calendar
              ? const CalendarDayTransition(
                  bounds: Rect.fromLTWH(0, 0, 400, 800),
                  viewport: Size(400, 800),
                  opacity: 1,
                )
              : null,
        );
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: DrawingActionSurface(
                  child: CursorTapSurface(
                    child: Stack(
                      children: [
                        tasks.day_view(store, date, calendar) as Widget,
                        drawing.view_for_date(store, date) as Widget,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final controller = tester
              .widget<ReorderableListView>(find.byType(ReorderableListView))
              .scrollController!;
          controller.jumpTo(0);
          final id = store.addTextDrawing(
            'calendar/$date',
            'text-dekko',
            .25,
            700,
            400,
            240,
          );
          store.set(id, 'title', 'Bottom note');
          await tester.pumpAndSettle();
          expect(
            controller.position.maxScrollExtent,
            greaterThanOrEqualTo(325),
          );
          await tester.tapAt(const Offset(120, 711));
          await tester.pumpAndSettle();
          final editor = find.byKey(const ValueKey('drawing-text-editor'));
          expect(editor, findsOneWidget);
          expect(tester.getTopLeft(editor).dy, closeTo(700, .01));
          for (final inset in [100.0, 200.0, 300.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.enterText(editor, 'Bottom note');
            final expectedOffset = inset - 55;
            var lastY = tester.getTopLeft(editor).dy;
            for (var frame = 0; frame < 6; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              final y = tester.getTopLeft(editor).dy;
              expect(
                y,
                lessThanOrEqualTo(lastY + .01),
                reason: 'Keyboard reveal must not bounce downward',
              );
              expect(
                controller.offset,
                lessThanOrEqualTo(expectedOffset + .01),
                reason: 'Repeated reveal requests must not overscroll',
              );
              lastY = y;
            }
            await tester.pumpAndSettle();
            expect(controller.offset, closeTo(expectedOffset, .01));
            expect(
              tester.getBottomLeft(editor).dy,
              lessThanOrEqualTo(800 - inset - 20),
            );
          }
          final before = controller.offset;
          final beforeY = tester.getTopLeft(editor).dy;
          await tester.testTextInput.receiveAction(TextInputAction.newline);
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(controller.offset, closeTo(before, .01));
          expect(
            store.strokePoints(id)[1] - controller.offset,
            closeTo(beforeY, .01),
          );
          // Content, not the keyboard or task count, determines how far we can scroll.
          store.set(id, 'title', List.filled(55, 'A line').join('\n'));
          await tester.pumpAndSettle();
          final frame = TextDrawingFrame(
            store.strokePoints(id),
            400,
            store.read(id, 'title') as String,
            'text-dekko',
            240,
          );
          expect(
            controller.position.maxScrollExtent + 800,
            greaterThanOrEqualTo(frame.bounds.bottom + 399),
          );
          frame.dispose();
          final ink = store.addStroke('calendar/$date', 'black', [
            .7,
            2700,
            .8,
            2750,
          ]);
          await tester.pumpAndSettle();
          expect(controller.position.maxScrollExtent + 800, greaterThan(3150));
          store.eraseStrokes([ink, id]);
          controller.jumpTo(0);
          await tester.pumpAndSettle();
          expect(controller.position.maxScrollExtent, lessThan(400));
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          store.close();
          dir.deleteSync(recursive: true);
        }
      },
    );
  }
}
