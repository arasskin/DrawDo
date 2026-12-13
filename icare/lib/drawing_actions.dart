import 'dart:math' as math;
import 'drawing_layout.dart';
import 'drawing_text.dart';
import 'return_submit_formatter.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:native_datafriend/icare_store.dart';
import 'instrument_picker.dart'
    show instrumentStrokeWidth, instrumentIsText, shiftCursorForKeyboard;

void startTextAt(BuildContext context, Offset global) {
  final target = context
      .findAncestorStateOfType<_DrawingActionSurfaceState>()
      ?.target;
  if (target != null) {
    target._newText(global + textToolOrigin(target.widget.store.penColor));
  }
}

class EditableDrawing {
  EditableDrawing({
    required this.id,
    required this.instrument,
    required Iterable<dynamic> points,
    this.text = '',
    this.textWidth = 240,
    this.scale = 1,
  }) : points = List<double>.unmodifiable(
         points.map((n) => (n as num).toDouble()),
       );
  final int id;
  final String instrument;
  final List<double> points;
  final String text;
  final double textWidth, scale;
  bool get isText => instrumentIsText(instrument);
  TextDrawingFrame frame(double width) =>
      TextDrawingFrame(points, width, text, instrument, textWidth);
}

/// Shares the gesture arena with the page, so ordinary taps and scrolling
/// continue through ink. Only long presses that start near a stroke participate.
class DrawingActionSurface extends StatefulWidget {
  const DrawingActionSurface({super.key, required this.child});
  final Widget child;
  @override
  State<DrawingActionSurface> createState() => _DrawingActionSurfaceState();
}

class _DrawingActionSurfaceState extends State<DrawingActionSurface> {
  _DrawingActionTargetState? target;
  late final _InkLongPress _hold;
  late final _TextTap _tap;
  @override
  void initState() {
    super.initState();
    _hold = _InkLongPress();
    _hold.canStart = (point) => target?._canHold(point) ?? false;
    _hold.onLongPressStart = (details) =>
        target?._selectAt(details.globalPosition);
    _tap = _TextTap();
    _tap.canStart = (point) =>
        target?._hit(point, textOnly: true)?.isText ?? false;
    _tap.onTapUp = (details) => target?._editAt(details.globalPosition);
  }

  @override
  void dispose() {
    _hold.dispose();
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DrawingGestureRegion(
    textHit: (point) => target?._hit(point, textOnly: true)?.isText ?? false,
    onDown: (event) {
      _hold.addPointer(event);
      _tap.addPointer(event);
    },
    child: widget.child,
  );
}

/// Text taps enter the arena before page-background taps. The underlying
/// scrollable still receives the full pointer stream and wins ordinary drags.
class _DrawingGestureRegion extends SingleChildRenderObjectWidget {
  const _DrawingGestureRegion({
    required this.textHit,
    required this.onDown,
    required super.child,
  });
  final bool Function(Offset) textHit;
  final void Function(PointerDownEvent) onDown;
  @override
  _DrawingGestureRender createRenderObject(BuildContext context) =>
      _DrawingGestureRender(textHit, onDown);
  @override
  void updateRenderObject(
    BuildContext context,
    _DrawingGestureRender renderObject,
  ) {
    renderObject
      ..textHit = textHit
      ..onDown = onDown;
  }
}

class _DrawingGestureRender extends RenderProxyBox {
  _DrawingGestureRender(this.textHit, this.onDown);
  bool Function(Offset) textHit;
  void Function(PointerDownEvent) onDown;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    final first = textHit(localToGlobal(position));
    if (first) result.add(BoxHitTestEntry(this, position));
    hitTestChildren(result, position: position);
    if (!first) result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onDown(event);
  }
}

class _InkLongPress extends LongPressGestureRecognizer {
  bool Function(Offset)? canStart;
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (canStart?.call(event.position) ?? false) &&
      super.isPointerAllowed(event);
}

class _TextTap extends TapGestureRecognizer {
  bool Function(Offset)? canStart;
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (canStart?.call(event.position) ?? false) &&
      super.isPointerAllowed(event);
}

enum _TransformMode { move, rotate, scale }

class DrawingActionTarget extends StatefulWidget {
  const DrawingActionTarget({
    super.key,
    required this.store,
    required this.contextName,
    required this.strokes,
    required this.canvasWidth,
    required this.scrollOffset,
    required this.enabled,
    this.layout,
    this.scrollController,
    required this.child,
  });
  final IcareStore store;
  final String contextName;
  final Iterable<dynamic> strokes;
  final double canvasWidth, scrollOffset;
  final bool enabled;
  final DrawingLayout? layout;
  final ScrollController? scrollController;
  final Widget child;
  @override
  State<DrawingActionTarget> createState() => _DrawingActionTargetState();
}

class _DrawingActionTargetState extends State<DrawingActionTarget>
    with WidgetsBindingObserver {
  _DrawingActionSurfaceState? _surface;
  final _controls = List.generate(4, (_) => GlobalKey());
  final _actionGroup = Object();
  int? _selected;
  List<double>? _original;
  List<Offset>? _controlCenters, _originalCenters;
  Offset? _start, _pivot, _selectionPivot;
  _TransformMode _mode = _TransformMode.move;
  double _originalScale = 1;
  int? _editing;
  late final TextEditingController _textController;
  late final FocusNode _textFocus;
  double _keyboardLift = 0;
  bool _loadingText = false;
  bool _revealScheduled = false;
  late final _returnFormatter = ReturnSubmitFormatter(() {
    if (mounted) _finishText();
  });

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _textController = TextEditingController()..addListener(_textChanged);
    _textFocus = FocusNode()
      ..addListener(() {
        if (!_textFocus.hasFocus && _editing != null) _finishText();
      });
  }

  void _textChanged() {
    if (_loadingText || _editing == null) return;
    widget.store.set(_editing!, 'title', _textController.text);
    _scheduleReveal();
  }

  @override
  void didChangeMetrics() => _scheduleReveal();

  void _scheduleReveal() {
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (mounted && _editing != null) _revealText();
    });
  }

  void _revealText() {
    final drawing = _editingDrawing;
    if (drawing == null) return;
    final frame = drawing.frame(widget.canvasWidth);
    final box = context.findRenderObject() as RenderBox;
    final media = MediaQuery.of(context);
    final layoutOffset = widget.layout?.offsetForPoints(drawing.points) ?? 0;
    final visibleHeight = math.min(
      frame.painter.height,
      math.max(
        40.0,
        (box.size.height - media.viewInsets.bottom - 80) /
            math.max(.1, frame.yAxis.distance),
      ),
    );
    final controller = widget.scrollController;
    // Multiple keyboard/text notifications may arrive before the overlay has
    // rebuilt. Use the live offset, not the previous frame's scroll snapshot.
    final offset =
        widget.contextName != 'calendar' &&
            controller != null &&
            controller.hasClients
        ? controller.offset
        : widget.scrollOffset;
    final bottom =
        box.localToGlobal(frame.boundsForHeight(visibleHeight).bottomRight).dy +
        layoutOffset -
        offset;
    frame.dispose();
    final availableBottom = media.size.height - media.viewInsets.bottom - 20;
    var lift = math.max(0.0, bottom - availableBottom);
    var scrolled = 0.0;
    if (lift > 0 && controller != null && controller.hasClients) {
      final old = controller.offset;
      final next = (old + lift).clamp(
        controller.position.minScrollExtent,
        controller.position.maxScrollExtent,
      );
      if (next > old) controller.jumpTo(next);
      scrolled = next - old;
      lift -= scrolled;
    }
    final toolShift = _keyboardLift - lift - scrolled;
    if (toolShift.abs() > .1) shiftCursorForKeyboard(context, toolShift);
    if ((_keyboardLift - lift).abs() > .1) setState(() => _keyboardLift = lift);
  }

  EditableDrawing? get _editingDrawing {
    final id = _editing;
    if (id == null || widget.store.read(id, 'kind') != 'stroke') return null;
    return EditableDrawing(
      id: id,
      instrument: widget.store.read(id, 'color') as String,
      points: widget.store.strokePoints(id),
      text: _textController.text,
      textWidth: (widget.store.read(id, 'drawingTextWidth') as num).toDouble(),
    );
  }

  bool _canHold(Offset point) =>
      _editing == null &&
      (_hit(point) != null ||
          (widget.enabled &&
              widget.store.expandedId == 0 &&
              instrumentIsText(widget.store.penColor) &&
              _insideCanvas(point)));

  bool _insideCanvas(Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final local = box.globalToLocal(global);
    final media = MediaQuery.of(context);
    return local.dx >= 0 &&
        local.dx <= box.size.width &&
        local.dy >= media.viewPadding.top &&
        local.dy <= box.size.height - media.viewInsets.bottom;
  }

  void _newText(Offset global) {
    if (widget.store.expandedId != 0 ||
        !instrumentIsText(widget.store.penColor) ||
        !_insideCanvas(global)) {
      return;
    }
    _finishText();
    final local = _local(global);
    final x = local.dx.clamp(0.0, widget.canvasWidth - 2.5);
    final y =
        widget.layout?.contentY(local.dy + widget.scrollOffset) ??
        local.dy + widget.scrollOffset;
    final page = widget.contextName.startsWith('main/')
        ? 'calendar/${widget.contextName.substring(5)}'
        : widget.contextName;
    final id = widget.store.addTextDrawing(
      page,
      widget.store.penColor,
      x / widget.canvasWidth,
      y,
      widget.canvasWidth,
      math.max(1.0, math.min(260.0, widget.canvasWidth - x - 2.5)),
    );
    _openText(id, 0);
  }

  void _editAt(Offset global) {
    final drawing = _hit(global, textOnly: true);
    if (drawing == null || !drawing.isText || drawing.points.length < 6) return;
    final frame = drawing.frame(widget.canvasWidth);
    final position = frame.painter.getPositionForOffset(
      frame.toText(
        _local(global) +
            Offset(
              0,
              widget.scrollOffset -
                  (widget.layout?.offsetForPoints(drawing.points) ?? 0),
            ),
      ),
    );
    frame.dispose();
    _openText(drawing.id, position.offset);
  }

  void _openText(int id, int offset) {
    _finishText();
    final text = widget.store.read(id, 'title') as String? ?? '';
    _loadingText = true;
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset.clamp(0, text.length)),
    );
    _loadingText = false;
    setState(() {
      _editing = id;
      _selected = null;
      _keyboardLift = 0;
    });
    activeDrawingText.value = (owner: widget.store, id: id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing == id) {
        _textFocus.requestFocus();
        _scheduleReveal();
      }
    });
  }

  void _finishText({bool rebuilding = false}) {
    final id = _editing;
    if (id == null) return;
    _editing = null;
    if (!rebuilding && _keyboardLift > .1) {
      shiftCursorForKeyboard(context, _keyboardLift);
    }
    _keyboardLift = 0;
    _textFocus.unfocus();
    // An empty placement is not a drawing. Text already streams on each edit.
    if (_textController.text.trim().isEmpty) widget.store.eraseStrokes([id]);
    if (isEditingDrawing(widget.store, id)) activeDrawingText.value = null;
    if (mounted && !rebuilding) setState(() {});
  }

  Iterable<EditableDrawing> get _strokes =>
      widget.strokes.cast<EditableDrawing>();
  EditableDrawing? get _drawing {
    for (final stroke in _strokes) {
      if (stroke.id == _selected) return stroke;
    }
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_surface?.target == this) _surface?.target = null;
    _surface = context.findAncestorStateOfType<_DrawingActionSurfaceState>();
    _surface?.target = this;
  }

  @override
  void didUpdateWidget(DrawingActionTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_editing != null &&
        (oldWidget.contextName != widget.contextName ||
            !widget.enabled ||
            widget.store.expandedId != 0)) {
      _finishText(rebuilding: true);
    }
    if (oldWidget.contextName != widget.contextName ||
        !widget.enabled ||
        oldWidget.canvasWidth != widget.canvasWidth ||
        _drawing == null) {
      _selected = null;
      _original = null;
      _controlCenters = null;
      _originalCenters = null;
      _selectionPivot = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _finishText(rebuilding: true);
    _textController.dispose();
    _textFocus.dispose();
    if (_surface?.target == this) _surface?.target = null;
    super.dispose();
  }

  Offset _local(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global);
  double get _inkOffset =>
      widget.layout?.offsetForPoints(_drawing?.points ?? const []) ?? 0;
  Offset _content(Offset global) =>
      _local(global) + Offset(0, widget.scrollOffset - _inkOffset);

  EditableDrawing? _hit(Offset global, {bool textOnly = false}) {
    if (!widget.enabled || widget.store.expandedId != 0) {
      return null;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final local = box.globalToLocal(global);
    final media = MediaQuery.of(context);
    if (local.dx < 0 ||
        local.dx > box.size.width ||
        local.dy < media.viewPadding.top ||
        local.dy > box.size.height - media.viewInsets.bottom) {
      return null;
    }
    for (final key in _controls) {
      final control = key.currentContext?.findRenderObject() as RenderBox?;
      if (control != null &&
          (Offset.zero & control.size).contains(
            control.globalToLocal(global),
          )) {
        return null;
      }
    }
    final point = local + Offset(0, widget.scrollOffset);
    for (final stroke in _strokes.toList().reversed) {
      if (stroke.id == _editing || (textOnly && !stroke.isText)) continue;
      final radius =
          12 + instrumentStrokeWidth(stroke.instrument) * stroke.scale / 2;
      final points = stroke.points;
      final shiftedPoint =
          point - Offset(0, widget.layout?.offsetForPoints(points) ?? 0);
      if (stroke.isText) {
        if (points.length < 6 || stroke.text.isEmpty) continue;
        final frame = stroke.frame(widget.canvasWidth);
        final hit = frame.hit(shiftedPoint);
        frame.dispose();
        if (hit) return stroke;
        continue;
      }
      for (var i = 0; i + 1 < points.length; i += 2) {
        final a = Offset(points[i] * widget.canvasWidth, points[i + 1]);
        final b = i + 3 < points.length
            ? Offset(points[i + 2] * widget.canvasWidth, points[i + 3])
            : a;
        final delta = b - a;
        final relative = shiftedPoint - a;
        final t = delta.distanceSquared == 0
            ? 0.0
            : ((relative.dx * delta.dx + relative.dy * delta.dy) /
                      delta.distanceSquared)
                  .clamp(0.0, 1.0);
        if ((shiftedPoint - (a + delta * t)).distance <= radius) return stroke;
      }
    }
    return null;
  }

  void _selectAt(Offset global) {
    final stroke = _hit(global);
    if (stroke == null) {
      _newText(global);
      return;
    }
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    setState(() {
      _selected = stroke.id;
      _controlCenters = null;
      _selectionPivot = _drawingBounds(stroke).center;
    });
  }

  Rect _bounds(List<double> points) {
    var left = double.infinity, top = double.infinity;
    var right = double.negativeInfinity, bottom = double.negativeInfinity;
    for (var i = 0; i + 1 < points.length; i += 2) {
      final x = points[i] * widget.canvasWidth, y = points[i + 1];
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Rect _drawingBounds(EditableDrawing drawing) {
    if (!drawing.isText || drawing.points.length < 6) {
      return _bounds(drawing.points);
    }
    final frame = drawing.frame(widget.canvasWidth);
    final bounds = frame.bounds;
    frame.dispose();
    return bounds;
  }

  void _begin(DragStartDetails details, _TransformMode mode) {
    final stroke = _drawing;
    if (stroke == null) return;
    _original = stroke.points;
    _originalScale = stroke.scale;
    _start = _content(details.globalPosition);
    _pivot = _selectionPivot ?? _drawingBounds(stroke).center;
    _originalCenters = [
      for (final key in _controls)
        _content(
          (key.currentContext!.findRenderObject()! as RenderBox).localToGlobal(
            const Offset(29, 26),
          ),
        ),
    ];
    _mode = mode;
  }

  void _update(DragUpdateDetails details) {
    final original = _original;
    final id = _selected;
    if (original == null || id == null) return;
    final current = _content(details.globalPosition);
    final delta = current - _start!;
    final pivot = _pivot!;
    final angle =
        math.atan2(current.dy - pivot.dy, current.dx - pivot.dx) -
        math.atan2(_start!.dy - pivot.dy, _start!.dx - pivot.dx);
    final c = math.cos(angle), s = math.sin(angle);
    final scale =
        ((current - pivot).distance / math.max(1.0, (_start! - pivot).distance))
            .clamp(.1 / _originalScale, 10 / _originalScale);
    Offset transform(Offset point) {
      final relative = point - pivot;
      return _mode == _TransformMode.scale
          ? pivot + relative * scale
          : _mode == _TransformMode.rotate
          ? pivot +
                Offset(
                  relative.dx * c - relative.dy * s,
                  relative.dx * s + relative.dy * c,
                )
          : point + delta;
    }

    final points = <double>[];
    for (var i = 0; i < original.length; i += 2) {
      final next = transform(
        Offset(original[i] * widget.canvasWidth, original[i + 1]),
      );
      points.addAll([next.dx / widget.canvasWidth, next.dy]);
    }
    setState(() {
      _controlCenters = _originalCenters!.map(transform).toList();
      _selectionPivot = _mode == _TransformMode.move ? pivot + delta : pivot;
    });
    // Each pointer move is one atomic native commit, shared immediately by the
    // main list, calendar previews, and replicas through their existing queries.
    widget.store.updateStrokePoints(
      id,
      points,
      scale: _mode == _TransformMode.scale ? _originalScale * scale : null,
    );
  }

  void _cancel() {
    if (_original != null && _selected != null) {
      widget.store.updateStrokePoints(
        _selected!,
        _original!,
        scale: _originalScale,
      );
      setState(() {
        _controlCenters = _originalCenters;
        _selectionPivot = _pivot;
      });
    }
    _original = null;
    _originalCenters = null;
  }

  Widget _handle(String label, IconData icon, _TransformMode mode) => Listener(
    onPointerCancel: (_) => _cancel(),
    child: GestureDetector(
      key: ValueKey('drawing-${mode.name}'),
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onPanStart: (details) => _begin(details, mode),
      onPanUpdate: _update,
      onPanEnd: (_) {
        _original = null;
        _originalCenters = null;
      },
      onPanCancel: _cancel,
      child: _control(label, icon),
    ),
  );

  Widget _control(String label, IconData icon) => SizedBox(
    width: 58,
    height: 52,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 21, color: const Color(0xFF77776F)),
        const SizedBox(height: 3),
        Text(
          label,
          style: const TextStyle(
            fontFamily: 'CupertinoSystemText',
            fontSize: 10,
            color: Color(0xFF77776F),
          ),
        ),
      ],
    ),
  );

  Widget _editor(EditableDrawing drawing, BoxConstraints constraints) {
    final frame = drawing.frame(widget.canvasWidth);
    final matrix = frame.matrix;
    matrix.setEntry(
      1,
      3,
      matrix.entry(1, 3) -
          widget.scrollOffset +
          (widget.layout?.offsetForPoints(drawing.points) ?? 0) -
          _keyboardLift,
    );
    final scale = math.max(.1, frame.yAxis.distance);
    frame.dispose();
    return Positioned(
      left: 0,
      top: 0,
      // Match RenderEditable's reserved cursor width so wrapping does not
      // change when the painted text becomes an input field.
      width: drawing.textWidth + 2.5,
      child: Transform(
        transform: matrix,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(
              40,
              (constraints.maxHeight -
                      MediaQuery.viewInsetsOf(context).bottom -
                      80) /
                  scale,
            ),
          ),
          child: MediaQuery.withNoTextScaling(
            child: TextField(
              key: const ValueKey('drawing-text-editor'),
              controller: _textController,
              focusNode: _textFocus,
              style: drawingTextStyle(drawing.instrument),
              // EditableText inherits font metrics even with StrutStyle.disabled.
              // Match the painted line height explicitly so Dekko's baseline
              // stays fixed, including when its transform magnifies the offset.
              strutStyle: StrutStyle.fromTextStyle(
                drawingTextStyle(drawing.instrument),
                leading: 0,
              ),
              cursorColor: Colors.black,
              cursorWidth: 1.5,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              inputFormatters: [_returnFormatter],
              onSubmitted: (_) => _finishText(),
              scrollPadding: EdgeInsets.zero,
              decoration: const InputDecoration(
                border: InputBorder.none,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
              ),
              onTapOutside: (_) => _finishText(),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.enabled ? _drawing : null;
    final bounds = selected == null
        ? null
        : _drawingBounds(
            selected,
          ).shift(Offset(0, _inkOffset - widget.scrollOffset));
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final centers = <Offset>[];
        if (bounds != null) {
          // Leave room around even a single dot, then stagger clockwise from
          // above the drawing. Only the controls have hit targets, not the gaps.
          final orbit = Rect.fromCenter(
            center: bounds.center,
            width: math.max(64, bounds.width),
            height: math.max(64, bounds.height),
          );
          final placed = _controlCenters;
          centers.addAll(
            placed == null
                ? [
                    Offset(orbit.center.dx - 18, orbit.top - 34),
                    Offset(orbit.right + 37, orbit.center.dy),
                    Offset(orbit.center.dx + 28, orbit.bottom + 34),
                    Offset(orbit.left - 37, orbit.center.dy + 16),
                  ]
                : placed.map(
                    (point) =>
                        point + Offset(0, _inkOffset - widget.scrollOffset),
                  ),
          );
          final left = media.viewPadding.left + 8 + 29;
          final right = math.max(
            left,
            constraints.maxWidth - media.viewPadding.right - 8 - 29,
          );
          final top = media.viewPadding.top + 8 + 26;
          final bottom = math.max(
            top,
            constraints.maxHeight -
                math.max(media.viewInsets.bottom, media.viewPadding.bottom) -
                8 -
                26,
          );
          double fit(double low, double high, double start, double end) =>
              low < start
              ? start - low
              : high > end
              ? end - high
              : 0;
          final dx = placed != null
              ? 0.0
              : fit(
                  centers.map((p) => p.dx).reduce(math.min),
                  centers.map((p) => p.dx).reduce(math.max),
                  left,
                  right,
                );
          final dy = placed != null
              ? 0.0
              : fit(
                  centers.map((p) => p.dy).reduce(math.min),
                  centers.map((p) => p.dy).reduce(math.max),
                  top,
                  bottom,
                );
          for (var i = 0; i < centers.length; i++) {
            centers[i] = Offset(
              (centers[i].dx + dx).clamp(left, right),
              (centers[i].dy + dy).clamp(top, bottom),
            );
          }
          // Retain the selected layout in content coordinates: it rotates and
          // translates with the ink instead of being rebuilt from its new bounds.
          _controlCenters ??= centers
              .map(
                (point) => point + Offset(0, widget.scrollOffset - _inkOffset),
              )
              .toList();
        }
        final actions = [
          GestureDetector(
            key: const ValueKey('drawing-delete'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              widget.store.eraseStrokes([_selected!]);
              setState(() => _selected = null);
            },
            child: _control('Delete', Icons.delete_outline_rounded),
          ),
          _handle('Move', Icons.open_with_rounded, _TransformMode.move),
          _handle('Rotate', Icons.rotate_right_rounded, _TransformMode.rotate),
          _handle('Scale', Icons.open_in_full_rounded, _TransformMode.scale),
        ];
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(child: widget.child),
            if (_editingDrawing case final drawing?)
              _editor(drawing, constraints),
            for (var i = 0; i < centers.length; i++)
              Positioned(
                left: centers[i].dx - 29,
                top: centers[i].dy - 26,
                child: TapRegion(
                  key: _controls[i],
                  groupId: _actionGroup,
                  onTapOutside: i == 0
                      ? (_) {
                          if (_original == null) {
                            setState(() => _selected = null);
                          }
                        }
                      : null,
                  child: actions[i],
                ),
              ),
          ],
        );
      },
    );
  }
}
