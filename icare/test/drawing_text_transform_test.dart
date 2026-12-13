import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/drawing_actions.dart';
import 'package:cljd_icare/drawing_text.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('Dekko')
      ..addFont(rootBundle.load('assets/fonts/Dekko-Regular.ttf'));
    await font.load();
  });
  testWidgets(
    'scaled and rotated text preserves every glyph when editing',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-text-transform-');
      final store = IcareStore(
        dir.path,
        'transform',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts());
      try {
        for (final angle in [0.0, -.31, .57]) {
          final c = math.cos(angle) * 2.3, s = math.sin(angle) * 2.3;
          final id = store.addTextDrawing(
            'home',
            'text-dekko',
            .3,
            240.2,
            400,
            90,
          );
          store.set(id, 'title', 'Some text\nhello');
          store.updateStrokePoints(id, [
            .3,
            240.2,
            .3 + c * 20 / 400,
            240.2 + s * 20,
            .3 - s * 20 / 400,
            240.2 + c * 20,
          ], scale: 2.3);
          final points = store.strokePoints(id);
          final frame = TextDrawingFrame(
            points,
            400,
            'Some text\nhello',
            'text-dekko',
            90,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: DrawingActionSurface(
                  child: DrawingActionTarget(
                    key: ValueKey(id),
                    store: store,
                    contextName: 'home',
                    canvasWidth: 400,
                    scrollOffset: 0,
                    enabled: true,
                    strokes: [
                      EditableDrawing(
                        id: id,
                        instrument: 'text-dekko',
                        points: points,
                        text: 'Some text\nhello',
                        textWidth: 90,
                        scale: 2.3,
                      ),
                    ],
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          );
          await tester.tapAt(frame.toCanvas(const Offset(5, 10)));
          final editor = find.byKey(const ValueKey('drawing-text-editor'));
          for (var tick = 0; tick < 5; tick++) {
            await tester.pump(const Duration(milliseconds: 16));
            final editable = tester
                .state<EditableTextState>(
                  find.descendant(
                    of: editor,
                    matching: find.byType(EditableText),
                  ),
                )
                .renderEditable;
            for (var i = 0; i < 'Some text\nhello'.length; i++) {
              final selection = TextSelection(
                baseOffset: i,
                extentOffset: i + 1,
              );
              final painted = frame.painter.getBoxesForSelection(
                selection,
                boxHeightStyle: editable.selectionHeightStyle,
                boxWidthStyle: editable.selectionWidthStyle,
              );
              final editing = editable.getBoxesForSelection(selection);
              expect(editing.length, painted.length);
              for (var j = 0; j < editing.length; j++) {
                expect(
                  MatrixUtils.transformRect(
                    editable.getTransformTo(null),
                    editing[j].toRect(),
                  ),
                  rectMoreOrLessEquals(
                    MatrixUtils.transformRect(
                      frame.matrix,
                      painted[j].toRect(),
                    ),
                    epsilon: .001,
                  ),
                  reason: 'angle=$angle, frame=$tick, character=$i',
                );
              }
            }
          }
          await tester.pumpWidget(const SizedBox());
          frame.dispose();
          store.eraseStrokes([id]);
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
