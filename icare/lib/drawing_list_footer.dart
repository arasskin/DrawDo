import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'drawing_cache.dart';
import 'drawing_layout.dart';
import 'drawing_text.dart';
import 'instrument_picker.dart';

/// Canvas content belongs to the list's scroll extent, even though it is painted
/// in an overlay. Measure the footer against its sliver's actual content offset.
class DrawingListFooter extends StatefulWidget {
  const DrawingListFooter({
    super.key,
    required this.store,
    required this.controller,
    this.date,
  });
  final IcareStore store;
  final ScrollController controller;
  final String? date;
  @override
  State<DrawingListFooter> createState() => _DrawingListFooterState();
}

class _DrawingListFooterState extends State<DrawingListFooter> {
  late final _cache = StrokeCache(owner: widget.store);
  double _space = 400;
  @override
  Widget build(BuildContext context) {
    // Keep enough room after dismissal for the position reached while typing.
    _space = math.max(_space, MediaQuery.viewInsetsOf(context).bottom + 40);
    const entity = QueryVariable(0), parent = QueryVariable(1);
    List<List<Object>> scope(QueryVariable entity) => [
      [entity, Attribute.kind, 'stroke', false],
      [
        entity,
        widget.date == null ? Attribute.inMainList : Attribute.page,
        widget.date == null ? true : 'calendar/${widget.date}',
        false,
      ],
    ];
    return df.widget(
      widget.store,
      [
        ...scope(entity),
        [entity, Attribute.color, const QueryVariable(2)],
      ],
      (heads) => df.widget(
        widget.store,
        [
          [entity, Attribute.kind, 'stroke-part', false],
          [entity, Attribute.parent, parent],
          [entity, Attribute.part, const QueryVariable(3)],
          [entity, Attribute.points, const QueryVariable(4)],
        ],
        (parts) {
          _cache.sync(parts);
          return withStrokeStyles(
            widget.store,
            _cache,
            () => _CanvasFooter(
              drawings: [
                for (final head in heads)
                  (head[Attribute.color] as String, _cache.geometry(head.id)),
              ],
              layout: DrawingLayout.forController(widget.controller),
              space: _space,
            ),
          );
        },
      ),
    );
  }
}

class _CanvasFooter extends LeafRenderObjectWidget {
  const _CanvasFooter({
    required this.drawings,
    required this.layout,
    required this.space,
  });
  final List<(String, StrokeGeometry)> drawings;
  final DrawingLayout layout;
  final double space;
  @override
  _RenderCanvasFooter createRenderObject(BuildContext context) =>
      _RenderCanvasFooter(drawings, layout, space);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCanvasFooter renderObject,
  ) {
    renderObject.update(drawings, layout, space);
  }
}

class _RenderCanvasFooter extends RenderBox {
  _RenderCanvasFooter(this.drawings, this.drawingLayout, this.space);
  List<(String, StrokeGeometry)> drawings;
  DrawingLayout drawingLayout;
  double space;
  final _bounds = Expando<(double, String, Rect)>();
  final _offsets = Expando<double>();
  bool _offsetsScheduled = false;
  void _scheduleOffsets() {
    if (_offsetsScheduled) return;
    _offsetsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offsetsScheduled = false;
      if (!attached) return;
      var changed = false;
      for (final (_, geometry) in drawings) {
        final offset = drawingLayout.offsetForPoints(geometry.points);
        if (((_offsets[geometry] ?? 0) - offset).abs() > .01) changed = true;
        _offsets[geometry] = offset;
      }
      if (changed) markNeedsLayout();
    });
  }

  void update(
    List<(String, StrokeGeometry)> value,
    DrawingLayout newLayout,
    double newSpace,
  ) {
    if (drawingLayout != newLayout && attached) {
      drawingLayout.removeListener(_scheduleOffsets);
      newLayout.addListener(_scheduleOffsets);
    }
    drawings = value;
    drawingLayout = newLayout;
    space = newSpace;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    drawingLayout.addListener(_scheduleOffsets);
  }

  @override
  void detach() {
    drawingLayout.removeListener(_scheduleOffsets);
    super.detach();
  }

  Rect _measure(String instrument, StrokeGeometry geometry, double width) {
    final points = geometry.points;
    if (instrumentIsText(instrument) && points.length >= 6) {
      final frame = TextDrawingFrame(
        points,
        width,
        geometry.text,
        instrument,
        geometry.textWidth,
      );
      final bounds = frame.bounds;
      frame.dispose();
      return bounds;
    }
    var bottom = 0.0;
    for (var i = 1; i < points.length; i += 2) {
      bottom = math.max(bottom, points[i]);
    }
    return Rect.fromLTRB(
      0,
      0,
      0,
      bottom + instrumentStrokeWidth(instrument) * geometry.strokeScale / 2,
    );
  }

  @override
  void performLayout() {
    _scheduleOffsets();
    final width = constraints.maxWidth;
    var bottom = 0.0;
    for (final (instrument, geometry) in drawings) {
      if (geometry.points.isEmpty) continue;
      final cached = _bounds[geometry];
      final measured =
          cached != null && cached.$1 == width && cached.$2 == instrument
          ? cached.$3
          : _measure(instrument, geometry, width);
      _bounds[geometry] = (width, instrument, measured);
      bottom = math.max(bottom, measured.bottom + (_offsets[geometry] ?? 0));
    }
    final sliver = parent! as RenderSliver;
    final top = sliver.constraints.precedingScrollExtent;
    size = constraints.constrain(
      Size(width, math.max(space, bottom + space - top)),
    );
  }
}
