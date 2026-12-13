import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/widgets.dart' show Widget;
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'instrument_picker.dart';
import 'drawing_text.dart';

Widget withStrokeStyles(
  IcareStore store,
  StrokeCache cache,
  Widget Function() build,
) => df.widget(store, store.strokeStylesQuery(), (rows) {
  cache.syncStyles(rows);
  return build();
});

/// A view-owned cache of immutable geometry. Query entity identity changes only
/// when that entity is invalidated, so unchanged chunks need no field reads.
class StrokeCache {
  StrokeCache({this.owner});
  final Object? owner;
  final _styles = <int, df.DatafriendEntity>{};
  final _parts = <int, _Chunk>{};
  final _byStroke = <int, Map<int, _Chunk>>{};
  final _geometry = <int, StrokeGeometry>{};
  int decodedChunks = 0, decodedPoints = 0, builtPaths = 0;

  void syncStyles(df.DatafriendRows rows) {
    final missing = _styles.keys.toSet();
    for (final row in rows) {
      missing.remove(row.id);
      if (identical(_styles[row.id], row)) continue;
      _styles[row.id] = row;
      _geometry.remove(row.id);
    }
    for (final id in missing) {
      _styles.remove(id);
      _geometry.remove(id);
    }
  }

  void sync(df.DatafriendRows rows) {
    final missing = _parts.keys.toSet();
    for (final row in rows) {
      missing.remove(row.id);
      final old = _parts[row.id];
      if (identical(old?.row, row)) continue;
      if (old != null) _remove(row.id, old);
      final chunk = _Chunk(
        row,
        row[df.Attribute.parent] as int,
        row[df.Attribute.part] as int,
        row[df.Attribute.points] as Uint8List,
      );
      _parts[row.id] = chunk;
      (_byStroke[chunk.stroke] ??= {})[row.id] = chunk;
      _geometry.remove(chunk.stroke);
    }
    for (final id in missing) {
      _remove(id, _parts.remove(id)!);
    }
  }

  void _remove(int id, _Chunk chunk) {
    final siblings = _byStroke[chunk.stroke]!;
    siblings.remove(id);
    if (siblings.isEmpty) _byStroke.remove(chunk.stroke);
    _geometry.remove(chunk.stroke);
  }

  StrokeGeometry geometry(int stroke) => _geometry.putIfAbsent(stroke, () {
    final chunks = _byStroke[stroke]?.values.toList() ?? <_Chunk>[];
    chunks.sort((a, b) {
      final part = a.index.compareTo(b.index);
      return part != 0 ? part : a.row.id.compareTo(b.row.id);
    });
    return StrokeGeometry(
      List<double>.unmodifiable([
        for (final chunk in chunks) ...chunk.decode(this),
      ]),
      onPath: () => builtPaths++,
      owner: owner,
      id: stroke,
      text: _styles[stroke]?[df.Attribute.title] as String? ?? '',
      textWidth:
          (_styles[stroke]?[df.Attribute.drawingTextWidth] as num?)
              ?.toDouble() ??
          240,
      strokeScale:
          (_styles[stroke]?[df.Attribute.drawingScale] as num?)?.toDouble() ??
          1,
    );
  });
}

class _Chunk {
  _Chunk(this.row, this.stroke, this.index, this.bytes);
  final df.DatafriendEntity row;
  final int stroke, index;
  final Uint8List bytes;
  List<double>? _points;
  List<double> decode(StrokeCache owner) {
    if (_points != null) return _points!;
    if (bytes.lengthInBytes % 16 != 0) {
      throw const FormatException('Invalid drawing chunk');
    }
    final data = ByteData.sublistView(bytes);
    owner.decodedChunks++;
    owner.decodedPoints += bytes.lengthInBytes ~/ 16;
    return _points = [
      for (var i = 0; i < data.lengthInBytes; i += 8)
        data.getFloat64(i, Endian.little),
    ];
  }
}

/// Live ClojureDart vectors and persisted chunks share exactly the same painter.
void drawStroke(
  Canvas canvas,
  Iterable<dynamic> points,
  double width,
  double scrollOffset,
  String instrument,
  double opacity,
) {
  StrokeGeometry([
    for (final point in points) (point as num).toDouble(),
  ]).draw(canvas, width, scrollOffset, instrument, opacity);
}

class StrokeGeometry {
  StrokeGeometry(
    this.points, {
    void Function()? onPath,
    this.owner,
    this.id,
    this.text = '',
    this.textWidth = 240,
    this.strokeScale = 1,
  }) : _onPath = onPath;
  final Object? owner;
  final int? id;
  final String text;
  final double textWidth, strokeScale;
  final List<double> points;
  final void Function()? _onPath;
  double? _width;
  Path? _path;
  double? _pencilWidth;
  Path? _pencilPath;
  TextDrawingFrame? _textFrame;
  double? _textFrameWidth;
  String? _textFrameInstrument;

  /// A smoothed, filled ribbon. Each rounded segment is part of one fill, so
  /// overlaps do not become darker when a whole drawing is fading in or out.
  Path pencilPathForWidth(double width) {
    if (_pencilPath != null && _pencilWidth == width) return _pencilPath!;
    final path = Path();
    final centers = <Offset>[];
    final radii = <double>[];
    var radius = instrumentStrokeWidth('black') / 2 * strokeScale;
    for (var i = 0; i + 1 < points.length; i += 2) {
      final point = Offset(points[i] * width, points[i + 1]);
      if (centers.isNotEmpty) {
        final delta = point - centers.last;
        if (delta.distanceSquared < .0001) continue;
        // Stored points have no timestamps. Sample spacing is a gentle speed
        // proxy, measured at a reference width to keep friend views consistent.
        final distance = Offset(delta.dx * 390 / width, delta.dy).distance;
        final target =
            (1.5 - .4 * (distance / (12 * strokeScale)).clamp(0.0, 1.0)) *
            strokeScale;
        radius += (target - radius) * .22;
      }
      centers.add(point);
      radii.add(radius);
    }
    if (centers.isNotEmpty) {
      var previous = centers.first;
      var previousRadius = radii.first;
      path.addOval(Rect.fromCircle(center: previous, radius: previousRadius));
      void append(Offset point, double r) {
        final delta = point - previous;
        final distance = delta.distance;
        if (distance < .001) return;
        final normal = Offset(-delta.dy, delta.dx) / distance;
        final a = previous - normal * previousRadius;
        final b = point - normal * r;
        final c = point + normal * r;
        final d = previous + normal * previousRadius;
        path.moveTo(a.dx, a.dy);
        path.lineTo(b.dx, b.dy);
        path.lineTo(c.dx, c.dy);
        path.lineTo(d.dx, d.dy);
        path.close();
        path.addOval(Rect.fromCircle(center: point, radius: r));
        previous = point;
        previousRadius = r;
      }

      // Midpoint quadratics soften corners without overshooting the input.
      // The final segment always reaches the actual cursor position.
      var start = centers.first;
      var startRadius = radii.first;
      for (var i = 1; i < centers.length; i++) {
        final control = centers[i];
        final end = i + 1 < centers.length
            ? (control + centers[i + 1]) / 2
            : control;
        final endRadius = i + 1 < centers.length
            ? (radii[i] + radii[i + 1]) / 2
            : radii[i];
        final steps = math.max(
          1,
          (((control - start).distance + (end - control).distance) / 2).ceil(),
        );
        for (var step = 1; step <= steps; step++) {
          final t = step / steps, u = 1 - t;
          append(
            start * (u * u) + control * (2 * u * t) + end * (t * t),
            startRadius * u * u + radii[i] * 2 * u * t + endRadius * t * t,
          );
        }
        start = end;
        startRadius = endRadius;
      }
    }
    _pencilWidth = width;
    _onPath?.call();
    return _pencilPath = path;
  }

  /// The returned cached path must not be mutated by callers.
  Path pathForWidth(double width) {
    if (_path != null && _width == width) return _path!;
    final path = Path();
    if (points.length >= 2) {
      path.moveTo(points[0] * width, points[1]);
      for (var i = 2; i + 1 < points.length; i += 2) {
        path.lineTo(points[i] * width, points[i + 1]);
      }
    }
    _width = width;
    _onPath?.call();
    return _path = path;
  }

  void draw(
    Canvas canvas,
    double width,
    double scrollOffset,
    String instrument,
    double opacity,
  ) {
    if (points.length < 2) return;
    if (isEditingDrawing(owner, id)) return;
    if (instrumentIsText(instrument)) {
      if (points.length < 6 || text.isEmpty) return;
      if (_textFrame == null ||
          _textFrameWidth != width ||
          _textFrameInstrument != instrument) {
        _textFrame?.dispose();
        _textFrame = TextDrawingFrame(
          points,
          width,
          text,
          instrument,
          textWidth,
        );
        _textFrameWidth = width;
        _textFrameInstrument = instrument;
      }
      canvas.save();
      canvas.translate(0, -scrollOffset);
      _textFrame!.paint(canvas, opacity);
      canvas.restore();
      return;
    }
    final paint = Paint()
      ..color = instrumentColor(
        instrument,
      ).withValues(alpha: opacity * instrumentOpacity(instrument))
      ..strokeWidth = instrumentStrokeWidth(instrument) * strokeScale
      ..strokeCap = instrumentIsHighlighter(instrument)
          ? StrokeCap.square
          : StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.save();
    canvas.translate(0, -scrollOffset);
    if (!instrumentIsHighlighter(instrument)) {
      canvas.drawPath(pencilPathForWidth(width), paint);
    } else if (points.length == 2) {
      canvas.drawCircle(
        Offset(points[0] * width, points[1]),
        paint.strokeWidth / 1.5,
        paint,
      );
    } else {
      canvas.drawPath(pathForWidth(width), paint..style = PaintingStyle.stroke);
    }
    canvas.restore();
  }
}
