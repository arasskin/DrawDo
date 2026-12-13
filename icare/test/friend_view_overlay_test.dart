import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cljd_icare/friend_view_overlay.dart';
import 'package:cljd_icare/instrument_picker.dart';

void main() {
  testWidgets('heart fills diagonally and drains smoothly when unliked', (
    tester,
  ) async {
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await tester.runAsync(icons.load);
    final capture = GlobalKey();
    var liked = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: capture,
              child: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return FriendHeartButton(
                    liked: liked,
                    onPressed: () => setState(() => liked = !liked),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    Future<List<int>> samples() async {
      final image =
          (capture.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImageSync();
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      // Interior points on opposite sides of the diagonal, away from the outline.
      final values = [
        for (final p in [const Offset(19, 23), const Offset(27, 18)])
          bytes.getUint8((p.dy.toInt() * image.width + p.dx.toInt()) * 4 + 3),
      ];
      image.dispose();
      return values;
    }

    expect(await samples(), [0, 0]);
    await tester.tap(find.byType(FriendHeartButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(await samples(), [255, 0]);
    await tester.pump(const Duration(milliseconds: 160));
    expect(await samples(), [255, 255]);
    update(() => liked = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(await samples(), [255, 0]);
    await tester.pumpAndSettle();
    expect(await samples(), [0, 0]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'friend content truly paints and receives taps above the global tool',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final capture = GlobalKey();
      var open = false;
      var toolTaps = 0;
      var friendTaps = 0;
      late StateSetter update;
      await tester.pumpWidget(
        RepaintBoundary(
          key: capture,
          child: MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return Stack(
                    children: [
                      if (open)
                        FriendViewOverlay(
                          ink: const SizedBox.expand(),
                          child: GestureDetector(
                            onTap: () => friendTaps++,
                            child: ColoredBox(
                              color: Colors.blue,
                              child: Stack(
                                children: [
                                  CustomScrollView(
                                    anchor: .25,
                                    slivers: const [
                                      SliverToBoxAdapter(
                                        child: SizedBox(
                                          key: ValueKey('friend-task-row'),
                                          height: 40,
                                          child: Text('A friend task'),
                                        ),
                                      ),
                                      SliverToBoxAdapter(
                                        child: SizedBox(height: 1200),
                                      ),
                                    ],
                                  ),
                                  const Positioned(
                                    top: 100,
                                    left: 30,
                                    width: 200,
                                    child: TextField(
                                      key: ValueKey('friend-name'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        left: 178,
                        top: 278,
                        child: GestureDetector(
                          onTap: () => toolTaps++,
                          child: const InstrumentGlyph(instrument: 'black'),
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
      await tester.tapAt(const Offset(200, 300));
      expect(toolTaps, 1);
      update(() => open = true);
      await tester.pumpAndSettle();
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final pixel = bytes.getUint32((300 * 400 + 200) * 4);
      expect(
        pixel,
        0x2196F3FF,
      ); // Opaque friend content, not a pencil painted over it.
      image.dispose();
      await tester.tapAt(const Offset(200, 300));
      expect(friendTaps, 1);
      expect(toolTaps, 1);
      final row = find.byKey(const ValueKey('friend-task-row'));
      final rowBeforeKeyboard = tester.getRect(row);
      await tester.showKeyboard(find.byKey(const ValueKey('friend-name')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 350);
      await tester.pumpAndSettle();
      expect(tester.getRect(row), rowBeforeKeyboard);
      tester.view.viewInsets = const FakeViewPadding();
      update(() => open = false);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 300));
      expect(toolTaps, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
