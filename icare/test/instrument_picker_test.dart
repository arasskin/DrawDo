import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cljd_icare/instrument_picker.dart';

void main() {
  testWidgets(
    'plain grip appears while held or picking and hides after release',
    (tester) async {
      var engaged = false;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, update) => Center(
              child: HeldInstrument(
                instrument: 'black',
                engaged: engaged,
                gestureBuilder: (child) => GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPressStart: (_) => update(() => engaged = true),
                  onLongPressEnd: (_) => update(() => engaged = false),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
      final grip = find.byKey(const ValueKey('instrument-holder'));
      final visibility = find.byKey(
        const ValueKey('instrument-holder-visibility'),
      );
      expect(tester.getSize(grip), const Size(70, 70));
      final target = find.byKey(const ValueKey('instrument-holder-target'));
      expect(tester.getSize(target), const Size(84, 84));
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 0);
      final grabPoint = tester.getCenter(target) + const Offset(39, 0);
      expect(tester.getRect(grip).contains(grabPoint), isFalse);
      final tap = await tester.startGesture(grabPoint);
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 0);
      await tap.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 0);
      final hold = await tester.startGesture(grabPoint);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 1);
      await hold.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 0);
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: HeldInstrument(instrument: 'black', showHolder: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(visibility).opacity, 1);
      expect(
        find.descendant(of: grip, matching: find.byType(Image)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping and scrolling tools selects through the fixed slot with haptics',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final selections = <String>[];
      final haptics = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      var instrument = 'black';
      var open = true;
      const center = Offset(350, 100);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => InstrumentPicker(
                center: center,
                instrument: instrument,
                open: open,
                onChanged: (value) {
                  selections.add(value);
                  setState(() => instrument = value);
                },
                onClose: () => setState(() => open = false),
              ),
            ),
          ),
        ),
      );
      final palette = find.byKey(const ValueKey('pen-palette'));
      final slot = find.byKey(const ValueKey('instrument-selection-slot'));
      expect(tester.getCenter(slot), center);
      expect(haptics, isEmpty);
      final red = find.byWidgetPredicate(
        (widget) => widget is InstrumentGlyph && widget.instrument == 'red',
      );
      await tester.tapAt(tester.getCenter(red));
      await tester.pumpAndSettle();
      expect(open, isTrue);
      expect(instrument, 'red');
      expect(selections, ['red']);
      expect(haptics, ['HapticFeedbackType.selectionClick']);
      expect(tester.getCenter(slot), center);
      expect(tester.getCenter(red), center);

      await tester.drag(palette, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(instrument, 'black');
      await tester.drag(palette, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(instrument, 'purple');
      expect(selections, ['red', 'black', 'purple']);
      expect(haptics.length, selections.length);

      await tester.drag(palette, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(selections.length, greaterThan(4));
      expect(haptics.length, selections.length);
      expect(tester.getCenter(slot), center);
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(open, isFalse);
      expect(palette, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('centers the vertical color ribbon with one selection slot', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var selected = 'black';
    const center = Offset(350, 450);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InstrumentPicker(
            center: center,
            instrument: selected,
            open: true,
            onChanged: (value) => selected = value,
            onClose: () {},
          ),
        ),
      ),
    );
    final positions = find
        .byWidgetPredicate(
          (w) =>
              w is InstrumentGlyph &&
              instrumentKind(w.instrument) == InstrumentKind.pencil,
        )
        .evaluate()
        .map((element) => tester.getCenter(find.byWidget(element.widget)))
        .toList();
    expect(positions.length, 6);
    expect(positions.where((p) => p.dy < center.dy).length, 3);
    expect(positions.where((p) => p.dy > center.dy).length, 2);
    expect(positions.every((p) => p.dx == center.dx), isTrue);
    expect(find.byType(ShaderMask), findsNWidgets(2));
    final blue = find.byWidgetPredicate(
      (w) => w is InstrumentGlyph && w.instrument == 'blue',
    );
    await tester.tapAt(tester.getCenter(blue));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getCenter(blue).dy, isNot(center.dy));
    await tester.pumpAndSettle();
    expect(selected, 'blue');
    expect(tester.getCenter(blue), center);
  });

  testWidgets(
    'horizontal tools and vertical colors share one active slot; eraser has no variants',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const center = Offset(350, 450);
      var selected = 'red';
      var open = true;
      final changes = <String>[];
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return InstrumentPicker(
                  center: center,
                  instrument: selected,
                  open: open,
                  onChanged: (value) {
                    changes.add(value);
                    setState(() => selected = value);
                  },
                  onClose: () => setState(() => open = false),
                );
              },
            ),
          ),
        ),
      );
      final labelBounds = tester.getRect(
        find.byKey(const ValueKey('instrument-label')),
      );
      void checkSlot() {
        expect(
          tester.getCenter(
            find.byKey(const ValueKey('instrument-selection-slot')),
          ),
          center,
        );
        final central = find
            .byType(InstrumentGlyph)
            .evaluate()
            .where(
              (e) =>
                  (tester.getCenter(find.byWidget(e.widget)) - center)
                      .distance <
                  .01,
            )
            .map((e) => (e.widget as InstrumentGlyph).instrument)
            .toList();
        expect(central, [selected]);
        expect(
          tester.getRect(find.byKey(const ValueKey('instrument-label'))),
          labelBounds,
        );
      }

      checkSlot();
      await tester.dragFrom(center, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'eraser');
      expect(
        find.byWidgetPredicate(
          (w) => w is InstrumentGlyph && instrumentIsEraser(w.instrument),
        ),
        findsOneWidget,
      );
      checkSlot();
      final before = changes.length;
      await tester.dragFrom(center, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(changes.length, before);
      expect(selected, 'eraser');
      checkSlot();
      await tester.dragFrom(center, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'highlighter-yellow');
      await tester.dragFrom(center, const Offset(0, -44));
      await tester.pumpAndSettle();
      expect(selected, 'highlighter-pink');
      checkSlot();
      await tester.dragFrom(center, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'text-dekko');
      expect(find.text('Dekko'), findsOneWidget);
      await tester.dragFrom(center, const Offset(0, -44));
      await tester.pumpAndSettle();
      expect(selected, 'text-regular');
      expect(find.text('Roboto'), findsOneWidget);
      checkSlot();
      await tester.dragFrom(center, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'red'); // The pencil remembers its own color.
      checkSlot();
      await tester.dragFrom(center, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'text-regular'); // The text tool remembers its font.
      await tester.dragFrom(center, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(selected, 'highlighter-pink');
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(open, isFalse);
      update(() => open = true);
      await tester.pumpAndSettle();
      expect(selected, 'highlighter-pink');
      checkSlot();
      update(() => selected = 'blue');
      await tester.pumpAndSettle();
      checkSlot();
      expect(selected, 'blue');
    },
  );

  testWidgets('vertical picker fits all corners and scrolls consistently', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final center in [
      const Offset(28, 88),
      const Offset(372, 88),
      const Offset(28, 850),
      const Offset(372, 850),
    ]) {
      var selected = 'blue';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InstrumentPicker(
              key: ValueKey(center),
              center: center,
              instrument: 'blue',
              open: true,
              onChanged: (value) => selected = value,
              onClose: () {},
            ),
          ),
        ),
      );
      final bounds = tester.getRect(find.byKey(const ValueKey('pen-palette')));
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.top, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(400));
      expect(bounds.bottom, lessThanOrEqualTo(900));
      for (final glyph in find.byType(InstrumentGlyph).evaluate()) {
        final rect = tester.getRect(find.byWidget(glyph.widget));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(400));
        expect(rect.bottom, lessThanOrEqualTo(900));
      }
      await tester.drag(
        find.byKey(const ValueKey('pen-palette')),
        const Offset(0, -60),
      );
      await tester.pumpAndSettle();
      expect(selected, 'purple');
      expect(tester.takeException(), isNull);
    }
  });
}
