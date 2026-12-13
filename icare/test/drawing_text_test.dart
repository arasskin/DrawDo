import 'dart:io';
import 'dart:ui' as ui;
import 'package:cljd_icare/drawing_actions.dart';
import 'package:cljd_icare/instrument_picker.dart';
import 'package:cljd_icare/drawing_text.dart';
import 'package:cljd_icare/calendar_day_preview.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  testWidgets(
    'canvas text streams, edits at the tap, scales, rotates, and deletes',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('haptic_feedback'),
        (_) async => null,
      );
      final dir = Directory.systemTemp.createTempSync('icare-text-');
      final store = IcareStore(
        dir.path,
        'text',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      store.database.edit(add: IcareStore.settingsFacts());
      store.setColor('text-dekko');
      core.reset$BANG_(drawing.page_index, 0);
      core.reset$BANG_(drawing.calendar_day, null);
      Widget app() => MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: DrawingActionSurface(
            child: CursorTapSurface(
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: const SizedBox.expand(),
                  ),
                  drawing.view_for_date(store, IcareStore.today()) as Widget,
                ],
              ),
            ),
          ),
        ),
      );
      final editor = find.byKey(const ValueKey('drawing-text-editor'));
      TextDrawingFrame frame(int id) => TextDrawingFrame(
        store.strokePoints(id),
        400,
        store.read(id, 'title') as String,
        store.read(id, 'color') as String,
        (store.read(id, 'drawingTextWidth') as num).toDouble(),
      );
      try {
        await tester.pumpWidget(app());
        await tester.longPressAt(const Offset(100, 250));
        await tester.pumpAndSettle();
        expect(editor, findsOneWidget);
        final id = store.ids(store.strokesQuery()).single;
        expect(store.read(id, 'drawingTextWidth'), 260.0);
        await tester.enterText(editor, 'Hello canvas');
        await tester.pump();
        expect(store.read(id, 'title'), 'Hello canvas');
        expect(store.strokePoints(id), [.25, 250, .3, 250, .25, 270]);
        await tester.tapAt(const Offset(350, 140));
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(activeDrawingText.value, isNull);
        // The text is painted after its live editor leaves.
        final recorder = ui.PictureRecorder();
        tester
            .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
            .painter!
            .paint(ui.Canvas(recorder), const Size(400, 800));
        final picture = recorder.endRecording();
        final image = picture.toImageSync(400, 800);
        final bytes = (await tester.runAsync(() => image.toByteData()))!;
        expect(
          [
            for (var y = 250; y < 280; y++)
              for (var x = 100; x < 250; x++)
                bytes.getUint8((y * 400 + x) * 4 + 3),
          ].where((a) => a > 0).length,
          greaterThan(20),
        );
        image.dispose();
        picture.dispose();
        final highlight = store.addStroke('home', 'highlighter-yellow', [
          .2,
          262,
          .8,
          262,
        ]);
        await tester.pump();
        await tester.tapAt(const Offset(101, 261));
        await tester.pumpAndSettle();
        expect(editor, findsOneWidget);
        final field = tester.widget<TextField>(editor);
        expect(field.controller!.selection.baseOffset, 0);
        expect(field.style!.fontFamily, 'Dekko');
        store.eraseStrokes([highlight]);
        await tester.pump();
        final editable = tester
            .state<EditableTextState>(
              find.descendant(of: editor, matching: find.byType(EditableText)),
            )
            .renderEditable;
        final painted = frame(id);
        final selection = TextSelection(
          baseOffset: 0,
          extentOffset: field.controller!.text.length,
        );
        final paintBoxes = painted.painter.getBoxesForSelection(
          selection,
          boxHeightStyle: editable.selectionHeightStyle,
          boxWidthStyle: editable.selectionWidthStyle,
        );
        final editBoxes = editable.getBoxesForSelection(selection);
        expect(editBoxes.length, paintBoxes.length);
        for (var i = 0; i < editBoxes.length; i++) {
          expect(
            MatrixUtils.transformRect(
              editable.getTransformTo(null),
              editBoxes[i].toRect(),
            ),
            rectMoreOrLessEquals(
              MatrixUtils.transformRect(painted.matrix, paintBoxes[i].toRect()),
            ),
            reason: 'Editing must preserve the painted letters exactly',
          );
        }
        painted.dispose();
        await tester.enterText(editor, 'Edited text');
        await tester.tapAt(const Offset(350, 140));
        await tester.pumpAndSettle();
        expect(store.read(id, 'title'), 'Edited text');
        await tester.longPressAt(const Offset(110, 261));
        await tester.pumpAndSettle();
        expect(find.text('Scale'), findsOneWidget);
        final before = store.strokePoints(id);
        final initialFrame = frame(id);
        final pivot = initialFrame.bounds.center;
        initialFrame.dispose();
        final start = tester.getCenter(
          find.byKey(const ValueKey('drawing-scale')),
        );
        final scale = await tester.startGesture(start);
        await scale.moveTo(pivot + (start - pivot) * 1.4);
        await tester.pump();
        expect(store.read(id, 'drawingScale') as double, closeTo(1.4, .01));
        expect(store.strokePoints(id), isNot(before));
        expect(store.read(id, 'title'), 'Edited text');
        await scale.cancel();
        await tester.pump();
        expect(store.strokePoints(id), before);
        expect(store.read(id, 'drawingScale'), 1.0);
        final commitScale = await tester.startGesture(start);
        await commitScale.moveTo(pivot + (start - pivot) * 1.3);
        await tester.pump();
        await commitScale.up();
        await tester.pump();
        final rotationStart = tester.getCenter(
          find.byKey(const ValueKey('drawing-rotate')),
        );
        final rotation = await tester.startGesture(rotationStart);
        final v = rotationStart - pivot;
        await rotation.moveTo(
          pivot + Offset(v.dx * .866 - v.dy * .5, v.dx * .5 + v.dy * .866),
        );
        await tester.pump();
        await rotation.up();
        await tester.pump();
        await tester.tapAt(const Offset(350, 140));
        await tester.pump();
        final transformed = frame(id);
        final tap = transformed.toCanvas(const Offset(1, 10));
        transformed.dispose();
        await tester.tapAt(tap);
        await tester.pumpAndSettle();
        expect(editor, findsOneWidget);
        expect(
          tester.widget<TextField>(editor).controller!.selection.baseOffset,
          0,
        );
        await tester.enterText(editor, 'Still editable');
        await tester.tapAt(const Offset(350, 140));
        await tester.pumpAndSettle();
        await tester.longPressAt(tap);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('drawing-delete')));
        await tester.pump();
        expect(store.ids(store.strokesQuery()), isEmpty);
        // Empty placements clean up, and the regular font is selectable.
        store.setColor('text-regular');
        await tester.pump();
        await tester.longPressAt(const Offset(100, 650));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(editor).style!.fontFamily,
          'CupertinoSystemText',
        );
        final toolBeforeKeyboard = tester.getCenter(
          find.byKey(const ValueKey('coloring-pen')),
        );
        final textBeforeKeyboard = tester.getTopLeft(editor);
        final toolToText = toolBeforeKeyboard - textBeforeKeyboard;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(editor).dy, lessThanOrEqualTo(480));
        expect(
          tester.getCenter(find.byKey(const ValueKey('coloring-pen'))) -
              tester.getTopLeft(editor),
          offsetMoreOrLessEquals(toolToText),
        );
        await tester.enterText(
          editor,
          List.filled(35, 'A longer note').join('\n'),
        );
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(editor).dy, greaterThanOrEqualTo(20));
        expect(tester.getBottomLeft(editor).dy, lessThanOrEqualTo(480));
        expect(
          tester.getCenter(find.byKey(const ValueKey('coloring-pen'))) -
              tester.getTopLeft(editor),
          offsetMoreOrLessEquals(toolToText),
        );
        await tester.enterText(editor, '');
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(350, 140));
        await tester.pumpAndSettle();
        expect(store.ids(store.strokesQuery()), isEmpty);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        // Holding the tool's grip places text at its cursor too.
        final pen = tester.getCenter(
          find.byKey(const ValueKey('coloring-pen')),
        );
        final expectedOrigin = pen + textToolOrigin('text-regular');
        final hold = await tester.startGesture(pen + instrumentGripOffset);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final visibility = find.byKey(const ValueKey('text-tool-visibility'));
        final fade = tester.widget<FadeTransition>(
          find.descendant(
            of: visibility,
            matching: find.byType(FadeTransition),
          ),
        );
        expect(fade.opacity.value, inExclusiveRange(0.0, 1.0));
        await hold.up();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FadeTransition>(
                find.descendant(
                  of: visibility,
                  matching: find.byType(FadeTransition),
                ),
              )
              .opacity
              .value,
          0,
        );
        expect(tester.getTopLeft(editor), expectedOrigin);
        expect(editor, findsOneWidget);
        final gripText = store.ids(store.strokesQuery()).single;
        expect(store.strokePoints(gripText), hasLength(6));
        await tester.enterText(editor, 'From the cursor');
        expect(store.read(gripText, 'title'), 'From the cursor');
        await tester.testTextInput.receiveAction(TextInputAction.newline);
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'From the cursor\n',
            selection: TextSelection.collapsed(offset: 16),
          ),
        );
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(store.read(gripText, 'title'), 'From the cursor');
        expect(
          tester
              .widget<FadeTransition>(
                find.descendant(
                  of: visibility,
                  matching: find.byType(FadeTransition),
                ),
              )
              .opacity
              .value,
          1,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
  testWidgets('text appears and updates in calendar previews and friends', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('icare-text-preview-');
    final store = IcareStore(
      dir.path,
      'text-preview',
      libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
    );
    store.database.edit(add: IcareStore.settingsFacts());
    store.ensureMainListDay('2031-04-17');
    final id = store.addTextDrawing(
      'calendar/2031-04-17',
      'text-regular',
      .25,
      300,
      400,
      180,
    );
    store.set(id, 'title', 'First');
    final transition = AnimationController(vsync: tester, value: 1);
    core.reset$BANG_(drawing.expand_transition, transition);
    Map<String, CalendarPreviewDay> days = {};
    Future<List<int>> ink() async {
      final recorder = ui.PictureRecorder();
      tester
          .widget<CustomPaint>(find.byKey(const ValueKey('friend-ink')))
          .painter!
          .paint(ui.Canvas(recorder), const Size(400, 800));
      final picture = recorder.endRecording();
      final image = picture.toImageSync(400, 800);
      final bytes = (await tester.runAsync(() => image.toByteData()))!;
      final result = bytes.buffer.asUint8List().toList();
      image.dispose();
      picture.dispose();
      return result;
    }

    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalendarPreviewDataBuilder(
              store: store,
              builder: (_, value) {
                days = value;
                return drawing.friend_ink_view(store, 'text-preview-friend')
                    as Widget;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(days['2031-04-17']!.strokes.single.geometry.text, 'First');
      final before = await ink();
      expect(before.any((pixel) => pixel > 0), isTrue);
      store.set(id, 'title', 'Every character is live');
      await tester.pump();
      expect(
        days['2031-04-17']!.strokes.single.geometry.text,
        'Every character is live',
      );
      expect(await ink(), isNot(before));
      final points = store.strokePoints(id);
      store.updateStrokePoints(id, [
        for (var i = 0; i < points.length; i++)
          points[i] + (i.isEven ? .1 : 30),
      ], scale: 1.2);
      await tester.pump();
      expect(days['2031-04-17']!.strokes.single.geometry.strokeScale, 1.2);
      expect(
        days['2031-04-17']!.strokes.single.points.first,
        closeTo(.35, .00001),
      );
      store.set(id, 'inMainList', false);
      await tester.pump();
      expect((await ink()).every((pixel) => pixel == 0), isTrue);
      expect(
        days['2031-04-17']!.strokes.single.geometry.text,
        'Every character is live',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.flush();
    } finally {
      await tester.pumpWidget(const SizedBox());
      core.reset$BANG_(drawing.expand_transition, null);
      transition.dispose();
      store.close();
    }
    final reopened = IcareStore(
      dir.path,
      'text-preview',
      libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
    );
    try {
      expect(reopened.read(id, 'title'), 'Every character is live');
      expect(reopened.read(id, 'color'), 'text-regular');
      expect(reopened.read(id, 'drawingTextWidth'), 180.0);
      expect(reopened.read(id, 'drawingScale'), 1.2);
      expect(reopened.strokePoints(id).first, closeTo(.35, .00001));
    } finally {
      reopened.close();
      dir.deleteSync(recursive: true);
    }
  });
}
