import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Only the local canvas hides its painted text while the editor owns it.
final activeDrawingText = ValueNotifier<({Object owner, int id})?>(null);
bool isEditingDrawing(Object? owner, int? id) =>
    owner != null &&
    activeDrawingText.value?.owner == owner &&
    activeDrawingText.value?.id == id;

TextStyle drawingTextStyle(String instrument) => TextStyle(
  inherit: false,
  fontFamily: instrument == 'text-dekko' ? 'Dekko' : 'CupertinoSystemText',
  fontFamilyFallback: const [],
  fontSize: 20,
  textBaseline: TextBaseline.alphabetic,
  fontWeight: FontWeight.normal,
  letterSpacing: 0,
  height: 1.25,
  color: Colors.black,
);

TextPainter textToolLabel(String instrument) => TextPainter(
  text: TextSpan(text: 'Aa', style: drawingTextStyle(instrument)),
  textDirection: TextDirection.ltr,
)..layout();

Offset textToolOrigin(String instrument) {
  final label = textToolLabel(instrument);
  final offset = Offset(-label.width / 2, -label.height / 2);
  label.dispose();
  return offset;
}

/// Three stored points define the text's origin and its two 20-point axes.
/// Moving, rotating, or scaling those points preserves editable text and wrapping.
class TextDrawingFrame {
  TextDrawingFrame(
    List<double> points,
    double canvasWidth,
    String text,
    this.instrument,
    this.wrapWidth,
  ) : origin = Offset(points[0] * canvasWidth, points[1]),
      xAxis =
          Offset((points[2] - points[0]) * canvasWidth, points[3] - points[1]) /
          20,
      yAxis =
          Offset((points[4] - points[0]) * canvasWidth, points[5] - points[1]) /
          20,
      painter = TextPainter(
        text: TextSpan(text: text, style: drawingTextStyle(instrument)),
        textDirection: TextDirection.ltr,
        textWidthBasis: TextWidthBasis.longestLine,
      ) {
    painter.layout(maxWidth: wrapWidth);
  }
  final String instrument;
  final Offset origin, xAxis, yAxis;
  final double wrapWidth;
  final TextPainter painter;
  double _opacity = 1;
  Offset toCanvas(Offset point) => origin + xAxis * point.dx + yAxis * point.dy;
  Offset toText(Offset point) {
    final p = point - origin;
    final determinant = xAxis.dx * yAxis.dy - xAxis.dy * yAxis.dx;
    if (determinant.abs() < .000001) return Offset.zero;
    return Offset(
      (p.dx * yAxis.dy - p.dy * yAxis.dx) / determinant,
      (xAxis.dx * p.dy - xAxis.dy * p.dx) / determinant,
    );
  }

  Matrix4 get matrix => Matrix4.identity()
    ..setEntry(0, 0, xAxis.dx)
    ..setEntry(1, 0, xAxis.dy)
    ..setEntry(0, 1, yAxis.dx)
    ..setEntry(1, 1, yAxis.dy)
    ..setEntry(0, 3, origin.dx)
    ..setEntry(1, 3, origin.dy);
  Rect get bounds => boundsForHeight(painter.height);
  Rect boundsForHeight(double height) {
    final corners = [
      Offset.zero,
      Offset(math.max(4, painter.width), 0),
      Offset(0, height),
      Offset(math.max(4, painter.width), height),
    ].map(toCanvas).toList();
    return Rect.fromLTRB(
      corners.map((p) => p.dx).reduce(math.min),
      corners.map((p) => p.dy).reduce(math.min),
      corners.map((p) => p.dx).reduce(math.max),
      corners.map((p) => p.dy).reduce(math.max),
    );
  }

  bool hit(Offset point) =>
      (Offset.zero & Size(math.max(8, painter.width), painter.height))
          .inflate(6)
          .contains(toText(point));
  void paint(Canvas canvas, double opacity) {
    if (_opacity != opacity) {
      _opacity = opacity;
      painter.text = TextSpan(
        text: painter.text!.toPlainText(),
        style: drawingTextStyle(
          instrument,
        ).copyWith(color: Colors.black.withValues(alpha: opacity)),
      );
      painter.layout(maxWidth: wrapWidth);
    }
    canvas.save();
    canvas.transform(matrix.storage);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
  }

  void dispose() => painter.dispose();
}

bool textDrawingHit(
  Iterable<dynamic> points,
  double canvasWidth,
  double x,
  double y,
  String text,
  String instrument,
  double wrapWidth,
) {
  final values = [for (final value in points) (value as num).toDouble()];
  if (values.length < 6) return false;
  final frame = TextDrawingFrame(
    values,
    canvasWidth,
    text,
    instrument,
    wrapWidth,
  );
  final hit = frame.hit(Offset(x, y));
  frame.dispose();
  return hit;
}
