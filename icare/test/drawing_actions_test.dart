import 'dart:io';
import 'dart:math' as math;
import 'package:cljd_icare/datafriend_widgets.dart' as df;
import 'package:cljd_icare/drawing_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  testWidgets(
    'ink gestures preserve taps and scrolling; transforms publish before release',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-ink-actions-');
      final store = IcareStore(
        dir.path,
        'ink',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final id = store.addStroke('home', 'red', [.25, 300, .5, 340]);
      final scroll = ScrollController(initialScrollOffset: 100);
      var taps = 0;
      var enabled = true;
      var contextName = 'home';
      late StateSetter update;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DrawingActionSurface(
                child: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return Stack(
                      children: [
                        ListView(
                          controller: scroll,
                          children: [
                            GestureDetector(
                              onTap: () => taps++,
                              behavior: HitTestBehavior.opaque,
                              child: const SizedBox(height: 1600),
                            ),
                          ],
                        ),
                        AnimatedBuilder(
                          animation: scroll,
                          builder: (_, _) => df.DatafriendBuilder(
                            database: store.database,
                            query: const DatafriendQuery.all(),
                            builder: (_, _) => DrawingActionTarget(
                              store: store,
                              contextName: contextName,
                              enabled: enabled,
                              canvasWidth: 400,
                              scrollOffset: scroll.offset,
                              strokes: [
                                for (final stroke in store.ids(
                                  store.strokesQuery(),
                                ))
                                  EditableDrawing(
                                    id: stroke,
                                    instrument:
                                        store.read(stroke, 'color') as String,
                                    points: store.strokePoints(stroke),
                                    text:
                                        store.read(stroke, 'title')
                                            as String? ??
                                        '',
                                    textWidth:
                                        (store.read(stroke, 'drawingTextWidth')
                                                as num?)
                                            ?.toDouble() ??
                                        240,
                                    scale:
                                        (store.read(stroke, 'drawingScale')
                                                as num?)
                                            ?.toDouble() ??
                                        1,
                                  ),
                              ],
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.tapAt(const Offset(150, 220));
        await tester.pump();
        expect(taps, 1);
        expect(find.text('Move'), findsNothing);
        await tester.dragFrom(const Offset(150, 220), const Offset(0, -80));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(100));
        scroll.jumpTo(100);
        await tester.pump();
        await tester.longPressAt(const Offset(150, 220));
        await tester.pump();
        expect(find.text('Move'), findsOneWidget);
        final move = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('drawing-move'))),
        );
        await move.moveBy(const Offset(40, 30));
        await tester.pump();
        expect(store.strokePoints(id), [.35, 330, .6, 370]);
        await move.moveBy(const Offset(20, 10));
        await tester.pump();
        expect(store.strokePoints(id), [.4, 340, .65, 380]);
        await move.up();
        await tester.pump();
        final beforeRotation = store.strokePoints(id);
        final pivot = const Offset(210, 260); // viewport center after the move
        final scaleStart = tester.getCenter(
          find.byKey(const ValueKey('drawing-scale')),
        );
        final scale = await tester.startGesture(scaleStart);
        await scale.moveTo(pivot + (scaleStart - pivot) * 1.4);
        await tester.pump();
        expect(store.read(id, 'drawingScale') as double, closeTo(1.4, .001));
        expect(
          store.strokePoints(id)[2] - store.strokePoints(id)[0],
          closeTo(.35, .001),
        );
        await scale.cancel();
        await tester.pump();
        expect(store.strokePoints(id), beforeRotation);
        expect(store.read(id, 'drawingScale'), 1.0);
        final controlFinders = [
          for (final name in ['delete', 'move', 'rotate', 'scale'])
            find.byKey(ValueKey('drawing-$name')),
        ];
        final initialControls = controlFinders.map(tester.getCenter).toList();
        final start = tester.getCenter(
          find.byKey(const ValueKey('drawing-rotate')),
        );
        final relative = start - pivot;
        final rotated = pivot + Offset(-relative.dy, relative.dx);
        final rotate = await tester.startGesture(start);
        await rotate.moveTo(rotated);
        await tester.pump();
        final turnedControls = [
          for (final center in initialControls)
            pivot + Offset(-(center - pivot).dy, (center - pivot).dx),
        ];
        for (var i = 0; i < controlFinders.length; i++) {
          expect(
            (tester.getCenter(controlFinders[i]) - turnedControls[i]).distance,
            lessThan(.001),
          );
        }
        final points = store.strokePoints(id);
        expect(points[0], closeTo(.575, .00001));
        expect(points[1], closeTo(310, .00001));
        expect(points[2], closeTo(.475, .00001));
        expect(points[3], closeTo(410, .00001));
        expect(
          math.pow((points[2] - points[0]) * 400, 2) +
              math.pow(points[3] - points[1], 2),
          closeTo(11600, .001),
        );
        await rotate.cancel();
        await tester.pump();
        expect(store.strokePoints(id), beforeRotation);
        for (var i = 0; i < controlFinders.length; i++) {
          expect(tester.getCenter(controlFinders[i]), initialControls[i]);
        }
        final committedRotate = await tester.startGesture(start);
        await committedRotate.moveTo(rotated);
        await tester.pump();
        await committedRotate.up();
        await tester.pump();
        // Releasing and scrolling must not snap the controls back to a freshly
        // calculated axis-aligned layout around the rotated stroke.
        scroll.jumpTo(120);
        await tester.pump();
        for (var i = 0; i < controlFinders.length; i++) {
          expect(
            (tester.getCenter(controlFinders[i]) -
                    (turnedControls[i] - const Offset(0, 20)))
                .distance,
            lessThan(.001),
          );
        }
        scroll.jumpTo(100);
        await tester.pump();
        update(() => contextName = 'calendar');
        await tester.pump();
        expect(find.text('Move'), findsNothing);
        update(() => enabled = false);
        await tester.pump();
        await tester.longPressAt(const Offset(210, 260));
        await tester.pump();
        expect(find.text('Move'), findsNothing);
        update(() => enabled = true);
        await tester.pump();
        await tester.longPressAt(const Offset(210, 260));
        await tester.pump();
        await tester.tap(find.text('Delete'));
        await tester.pump();
        expect(store.ids(store.strokesQuery()), isEmpty);
        expect(find.text('Move'), findsNothing);
        final textId = store.addTextDrawing(
          'home',
          'text-regular',
          .25,
          300,
          400,
          160,
        );
        store.set(textId, 'title', 'Scroll across text');
        await tester.pump();
        final oldTaps = taps;
        await tester.dragFrom(const Offset(150, 210), const Offset(0, -60));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(100));
        expect(find.byKey(const ValueKey('drawing-text-editor')), findsNothing);
        expect(taps, oldTaps);
        scroll.jumpTo(100);
        await tester.pump();
        await tester.tapAt(const Offset(150, 210));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('drawing-text-editor')),
          findsOneWidget,
        );
        expect(
          taps,
          oldTaps,
        ); // Text taps must not dismiss the surrounding page.
        final otherText = store.addTextDrawing(
          'home',
          'text-dekko',
          .5,
          450,
          400,
          160,
        );
        store.set(otherText, 'title', 'Another note');
        await tester.pump();
        await tester.tapAt(const Offset(205, 360));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('drawing-text-editor')),
              )
              .controller!
              .text,
          'Another note',
        );
        expect(taps, oldTaps);
      } finally {
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
