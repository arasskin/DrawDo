import 'dart:io';
import 'dart:ui' as ui;
import 'package:cljd_icare/datafriend_widgets.dart' as df;
import 'package:cljd_icare/drawing_cache.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  test('pencil smooths corners, reaches the cursor, and caches its ribbon', () {
    final geometry = StrokeGeometry([.1, 40, .4, 40, .4, 70]);
    final path = geometry.pencilPathForWidth(100);
    expect(path.contains(const Offset(40, 40)), isFalse);
    expect(path.contains(const Offset(32.5, 43.75)), isTrue);
    expect(path.contains(const Offset(40, 70)), isTrue);
    expect(geometry.pencilPathForWidth(100), same(path));
    expect(geometry.pencilPathForWidth(200), isNot(same(path)));
    final dot = StrokeGeometry([
      .5,
      40,
      .5,
      40,
      .5,
      40,
    ]).pencilPathForWidth(100);
    expect(dot.getBounds(), const Rect.fromLTRB(48.5, 38.5, 51.5, 41.5));
  });

  test('widely spaced samples gently thin the pencil', () {
    final slow = StrokeGeometry([
      for (var x = 10; x <= 90; x++) ...[x / 390, 40.0],
    ]).pencilPathForWidth(390);
    final fast = StrokeGeometry([
      for (var x = 10; x <= 90; x += 20) ...[x / 390, 40.0],
    ]).pencilPathForWidth(390);
    expect(slow.contains(const Offset(90, 41.35)), isTrue);
    expect(fast.contains(const Offset(90, 41.35)), isFalse);
    expect(fast.contains(const Offset(90, 41)), isTrue);
  });

  testWidgets('live and cached ink match without dark overlap seams', (
    tester,
  ) async {
    final points = [.1, 10.0, .8, 80.0, .8, 10.0, .1, 80.0];
    final geometry = StrokeGeometry(points);
    Future<List<int>> render(bool live) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      if (live) {
        drawStroke(canvas, points, 100, 0, 'red', .5);
      } else {
        geometry.draw(canvas, 100, 0, 'red', .5);
      }
      final picture = recorder.endRecording();
      final image = picture.toImageSync(100, 100);
      final bytes = (await tester.runAsync(() => image.toByteData()))!;
      final pixels = bytes.buffer.asUint8List().toList();
      image.dispose();
      picture.dispose();
      return pixels;
    }

    final pixels = await render(true);
    expect(await render(false), pixels);
    final alphas = [for (var i = 3; i < pixels.length; i += 4) pixels[i]];
    expect(alphas, contains(128));
    expect(alphas.every((alpha) => alpha <= 128), isTrue);
  });

  testWidgets(
    'streaming decodes only the changed chunk and reuses other paths',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-ink-cache-');
      final store = IcareStore(
        dir.path,
        'cache',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final cache = StrokeCache();
      final ids = <int>[];
      final writers = <StrokeWriter>[];
      for (var i = 0; i < 40; i++) {
        final writer = store.beginStroke('home', 'red', .1, 100);
        for (var p = 1; p < 300; p++) {
          writer.append(.1 + p / 10000, 100 + p.toDouble());
        }
        writers.add(writer);
        ids.add(writer.id);
      }
      final query = df.query([
        [const QueryVariable(0), Attribute.kind, 'stroke-part', false],
        [const QueryVariable(0), Attribute.parent, const QueryVariable(1)],
        [const QueryVariable(0), Attribute.part, const QueryVariable(2)],
        [const QueryVariable(0), Attribute.points, const QueryVariable(3)],
      ]);
      late df.DatafriendRows current;
      void render(double width) {
        cache.sync(current);
        for (final id in ids) {
          cache.geometry(id).pathForWidth(width);
        }
      }

      try {
        await tester.pumpWidget(
          df.DatafriendBuilder(
            database: store.database,
            query: query,
            builder: (_, rows) {
              current = rows;
              render(400);
              return const SizedBox();
            },
          ),
        );
        expect(cache.decodedChunks, 120);
        expect(cache.decodedPoints, 12000);
        expect(cache.builtPaths, 40);
        final unchanged = cache.geometry(ids.first);
        final unchangedPath = unchanged.pathForWidth(400);
        render(400);
        expect(cache.decodedChunks, 120);
        expect(cache.builtPaths, 40);
        writers.last.append(.7, 450);
        await tester.pump();
        expect(cache.decodedChunks, 121);
        expect(cache.builtPaths, 41);
        expect(cache.geometry(ids.first), same(unchanged));
        expect(
          cache.geometry(ids.first).pathForWidth(400),
          same(unchangedPath),
        );
        expect(cache.geometry(ids.last).points, store.strokePoints(ids.last));
        // Changes to one chunk must not clear other strokes' decoded geometry.
        final firstPart = store
            .facts()
            .firstWhere(
              (fact) => fact.attribute == 'parent' && fact.value == ids.last,
            )
            .entity;
        store.set(firstPart, 'parent', ids.first);
        await tester.pump();
        expect(cache.geometry(ids.first).points, store.strokePoints(ids.first));
        expect(cache.geometry(ids.last).points, store.strokePoints(ids.last));
        expect(cache.decodedChunks, 122);
        // Width changes rebuild paths, while scrolling does neither.
        final decoded = cache.decodedChunks;
        render(320);
        expect(cache.decodedChunks, decoded);
        expect(
          cache.geometry(ids.first).pathForWidth(320).getBounds().width,
          closeTo(
            cache.geometry(ids.first).pathForWidth(400).getBounds().width * .8,
            .001,
          ),
        );
        writers.last.finish();
        store.eraseStrokes([ids.last]);
        await tester.pump();
        expect(cache.geometry(ids.last).points, isEmpty);
        store.set(firstPart, 'part', 10);
        await tester.pump();
        expect(cache.geometry(ids.first).points, store.strokePoints(ids.first));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
