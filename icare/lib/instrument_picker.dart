import 'dart:async';
import 'drawing_text.dart';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

enum InstrumentKind { pencil, eraser, highlighter, text }

const instrumentVariants = <InstrumentKind, List<String>>{
  InstrumentKind.pencil: ['black', 'red', 'orange', 'green', 'blue', 'purple'],
  InstrumentKind.eraser: ['eraser'],
  InstrumentKind.text: ['text-dekko', 'text-regular'],
  InstrumentKind.highlighter: [
    'highlighter-yellow',
    'highlighter-pink',
    'highlighter-orange',
    'highlighter-green',
    'highlighter-blue',
  ],
};
const _colors = <String, Color>{
  'black': Colors.black,
  'red': Colors.red,
  'orange': Colors.orange,
  'green': Colors.green,
  'blue': Colors.blue,
  'purple': Colors.purple,
  'yellow': Color(0xFFFFD600),
  'pink': Color(0xFFFF69A5),
};
InstrumentKind instrumentKind(String value) => value.startsWith('eraser')
    ? InstrumentKind.eraser
    : value.startsWith('text-')
    ? InstrumentKind.text
    : value.startsWith('highlighter-')
    ? InstrumentKind.highlighter
    : InstrumentKind.pencil;
bool instrumentIsEraser(String value) =>
    instrumentKind(value) == InstrumentKind.eraser;
bool instrumentIsHighlighter(String value) =>
    instrumentKind(value) == InstrumentKind.highlighter;
bool instrumentIsText(String value) =>
    instrumentKind(value) == InstrumentKind.text;
Color instrumentColor(String value) => instrumentIsText(value)
    ? Colors.black
    : _colors[value.replaceFirst('highlighter-', '')] ??
          const Color(0xFF777770);
double instrumentStrokeWidth(String value) =>
    instrumentIsHighlighter(value) ? 16 : 3;
double instrumentOpacity(String value) =>
    instrumentIsHighlighter(value) ? .26 : 1;
String _label(String value, TargetPlatform platform) {
  if (instrumentIsEraser(value)) return 'Eraser';
  if (instrumentIsText(value)) {
    if (value == 'text-dekko') return 'Dekko';
    return switch (platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'SF Pro',
      TargetPlatform.android || TargetPlatform.fuchsia => 'Roboto',
      _ => 'System',
    };
  }
  final color = value.replaceFirst('highlighter-', '');
  return '${color[0].toUpperCase()}${color.substring(1)} ${instrumentIsHighlighter(value) ? 'highlighter' : 'pencil'}';
}

// Primitive tools draw at their center, directly under the visible mark.
Offset instrumentTipOffset(String value) => Offset.zero;

class InstrumentGlyph extends StatelessWidget {
  const InstrumentGlyph({super.key, required this.instrument});
  final String instrument;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: CustomPaint(painter: _InstrumentPainter(instrument)),
  );
}

/// Pair only unclaimed taps, so double-tapping a child control cannot place
/// the cursor or delay the child's normal single-tap action.
class CursorTapSurface extends StatefulWidget {
  const CursorTapSurface({super.key, required this.child});
  final Widget child;
  @override
  State<CursorTapSurface> createState() => _CursorTapSurfaceState();
}

class _CursorTapSurfaceState extends State<CursorTapSurface> {
  _CursorPlacementTargetState? target;
  Offset? _firstTap;
  Timer? _tapTimeout, _minimumDelay;
  bool _secondTapReady = false;

  void _clearTap() {
    _tapTimeout?.cancel();
    _minimumDelay?.cancel();
    _firstTap = null;
    _secondTapReady = false;
  }

  void _tap(TapUpDetails event) {
    final point = event.globalPosition;
    final doubleTap =
        _firstTap != null &&
        _secondTapReady &&
        (point - _firstTap!).distance <= kDoubleTapSlop;
    _clearTap();
    if (!doubleTap) {
      _firstTap = point;
      _minimumDelay = Timer(kDoubleTapMinTime, () => _secondTapReady = true);
      _tapTimeout = Timer(kDoubleTapTimeout, _clearTap);
    }
    target?.widget.onPlace(point, doubleTap);
  }

  @override
  void dispose() {
    _clearTap();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onTapUp: _tap,
    onTapCancel: _clearTap,
    child: widget.child,
  );
}

/// Registers the live drawing tool with its surrounding tap surface.
void shiftCursorForKeyboard(BuildContext context, double dy) => context
    .findAncestorStateOfType<_CursorTapSurfaceState>()
    ?.target
    ?.widget
    .onKeyboardShift
    ?.call(dy);

class CursorPlacementTarget extends StatefulWidget {
  const CursorPlacementTarget({
    super.key,
    required this.onPlace,
    this.onKeyboardShift,
    required this.child,
  });
  final void Function(Offset position, bool doubleTap) onPlace;
  final ValueChanged<double>? onKeyboardShift;
  final Widget child;
  @override
  State<CursorPlacementTarget> createState() => _CursorPlacementTargetState();
}

class _CursorPlacementTargetState extends State<CursorPlacementTarget> {
  _CursorTapSurfaceState? _surface;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_surface?.target == this) _surface?.target = null;
    _surface = context.findAncestorStateOfType<_CursorTapSurfaceState>();
    _surface?.target = this;
  }

  @override
  void dispose() {
    if (_surface?.target == this) _surface?.target = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The picker keeps a visible pad clear of its two ribbons. While closed,
/// grabbing anywhere in the circle sets the pad's angle on a fixed orbit.
const instrumentGripOffset = Offset(48, 56);
final double instrumentGripRadius = instrumentGripOffset.distance;
const instrumentGripSize = 70.0;
const instrumentGripTouchSize = 84.0;
const instrumentGrabRadius = 112.0;

class HeldInstrument extends StatefulWidget {
  const HeldInstrument({
    super.key,
    required this.instrument,
    this.showInstrument = true,
    this.showHolder = false,
    this.engaged = false,
    this.onTap,
    this.gestureBuilder,
  });
  final String instrument;
  final bool showInstrument;
  final bool showHolder;

  /// True only after a carry or drawing gesture has actually been accepted.
  final bool engaged;
  final VoidCallback? onTap;
  final Widget Function(Widget child)? gestureBuilder;

  @override
  State<HeldInstrument> createState() => _HeldInstrumentState();
}

class _HeldInstrumentState extends State<HeldInstrument> {
  int? _pointer;
  Offset _grip = instrumentGripOffset;

  @override
  void didUpdateWidget(HeldInstrument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showHolder && !oldWidget.showHolder && _pointer == null) {
      // A nearby tap can open the picker from any angle. Park its pad off the
      // ribbons rather than covering a tool or color at that tap location.
      _grip = instrumentGripOffset;
    }
  }

  void _release(PointerEvent event) {
    if (event.pointer != _pointer) return;
    setState(() {
      _pointer = null;
    });
  }

  Widget _reveal(Widget child, {Key? key}) => AnimatedOpacity(
    key: key,
    opacity: widget.engaged || widget.showHolder ? 1 : 0,
    duration: Duration(milliseconds: widget.engaged ? 100 : 220),
    curve: Curves.easeOut,
    child: child,
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: activeDrawingText,
    builder: (context, editing, _) => _buildInstrument(
      context,
      instrumentIsText(widget.instrument) && editing != null,
    ),
  );

  Widget _buildInstrument(BuildContext context, bool textEditing) {
    const center = Offset(instrumentGrabRadius, instrumentGrabRadius);
    final content = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_pointer != null) return;
        final offset = event.localPosition - center;
        setState(() {
          _pointer = event.pointer;
          // Keep the pad on its orbit; only the grab angle changes. A press
          // right at the cursor has no stable angle, so use the default direction.
          if (!widget.showHolder) {
            _grip = offset.distance < 1
                ? instrumentGripOffset
                : offset / offset.distance * instrumentGripRadius;
          }
        });
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: SizedBox(
        width: instrumentGrabRadius * 2,
        height: instrumentGrabRadius * 2,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: instrumentGrabRadius - 22,
              top: instrumentGrabRadius - 22,
              child: IgnorePointer(
                ignoring: !widget.showInstrument,
                child: Opacity(
                  opacity: widget.showInstrument ? 1 : 0,
                  child: AnimatedOpacity(
                    key: const ValueKey('text-tool-visibility'),
                    opacity: textEditing ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: GestureDetector(
                      onTap: widget.onTap,
                      child: InstrumentGlyph(
                        key: const ValueKey('coloring-pen'),
                        instrument: widget.instrument,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left:
                  instrumentGrabRadius + _grip.dx - instrumentGripTouchSize / 2,
              top:
                  instrumentGrabRadius + _grip.dy - instrumentGripTouchSize / 2,
              child: IgnorePointer(
                child: Semantics(
                  label: 'Tool grip',
                  hint: 'Drag to move. Hold and move to use the selected tool.',
                  child: SizedBox.square(
                    key: const ValueKey('instrument-holder-target'),
                    dimension: instrumentGripTouchSize,
                    child: Center(
                      child: _reveal(
                        SizedBox.square(
                          key: const ValueKey('instrument-holder'),
                          dimension: instrumentGripSize,
                          child: const CustomPaint(painter: _GripPadPainter()),
                        ),
                        key: const ValueKey('instrument-holder-visibility'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return IgnorePointer(
      ignoring: textEditing,
      child: _InstrumentHitRegion(
        gripOnly: !widget.showInstrument,
        grip: _grip,
        canGrab: () => _pointer == null,
        child: widget.gestureBuilder?.call(content) ?? content,
      ),
    );
  }
}

/// Gate gesture participation by distance without swallowing taps on controls
/// below the invisible grab circle. Only the visible mark takes a normal tap.
class _InstrumentHitRegion extends SingleChildRenderObjectWidget {
  const _InstrumentHitRegion({
    required this.gripOnly,
    required this.grip,
    required this.canGrab,
    required super.child,
  });
  final bool gripOnly;
  final Offset grip;
  final bool Function() canGrab;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderInstrumentHitRegion(gripOnly, grip, canGrab);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderInstrumentHitRegion renderObject,
  ) {
    renderObject.gripOnly = gripOnly;
    renderObject.grip = grip;
    renderObject.canGrab = canGrab;
  }
}

class _RenderInstrumentHitRegion extends RenderProxyBox {
  _RenderInstrumentHitRegion(this.gripOnly, this.grip, this.canGrab);
  bool gripOnly;
  Offset grip;
  bool Function() canGrab;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // The original pointer retains its hit-test path. Additional fingers
    // should reach the screen rather than join this tool's gesture recognizers.
    if (!canGrab()) return false;
    final offset =
        position - const Offset(instrumentGrabRadius, instrumentGrabRadius);
    final inside = gripOnly
        ? Rect.fromCenter(
            center: grip,
            width: instrumentGripTouchSize,
            height: instrumentGripTouchSize,
          ).contains(offset)
        : offset.distanceSquared <= instrumentGrabRadius * instrumentGrabRadius;
    return inside && super.hitTest(result, position: position);
  }
}

/// A plain fingertip-sized pad, revealed only while held or picking a tool.
class _GripPadPainter extends CustomPainter {
  const _GripPadPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 60, size.height / 60);
    final pad = Path()
      ..moveTo(30, 4)
      ..cubicTo(18, 4, 10, 13, 10, 25)
      ..lineTo(12, 43)
      ..cubicTo(13, 52, 20, 56, 30, 56)
      ..cubicTo(40, 56, 47, 52, 48, 43)
      ..lineTo(50, 25)
      ..cubicTo(50, 13, 42, 4, 30, 4)
      ..close();
    canvas.drawPath(pad, Paint()..color = const Color(0xE6F0F0EC));
    canvas.drawPath(
      pad,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = const Color(0xFFC3C4BC),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GripPadPainter oldDelegate) => false;
}

/// Two ribbons share one fixed selection slot: tools across, variants vertically.
class InstrumentPicker extends StatefulWidget {
  const InstrumentPicker({
    super.key,
    required this.center,
    required this.instrument,
    required this.open,
    required this.onChanged,
    required this.onClose,
  });
  final Offset center;
  final String instrument;
  final bool open;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;
  @override
  State<InstrumentPicker> createState() => _InstrumentPickerState();
}

class _InstrumentPickerState extends State<InstrumentPicker>
    with TickerProviderStateMixin {
  late final AnimationController _reveal, _tools, _variants;
  late int _toolSelection, _variantSelection;
  bool _syncing = false;
  final _remembered = <InstrumentKind, String>{
    InstrumentKind.pencil: 'black',
    InstrumentKind.eraser: 'eraser',
    InstrumentKind.highlighter: 'highlighter-yellow',
    InstrumentKind.text: 'text-dekko',
  };
  InstrumentKind _kindAt(int index) =>
      InstrumentKind.values[index % InstrumentKind.values.length];
  InstrumentKind get _kind => _kindAt(_toolSelection);
  List<String> get _values => instrumentVariants[_kind]!;
  String get _current => _remembered[_kind]!;
  String _variantAt(int index) => _values[index % _values.length];

  @override
  void initState() {
    super.initState();
    final kind = instrumentKind(widget.instrument);
    _toolSelection = kind.index;
    _variantSelection = math.max(
      0,
      instrumentVariants[kind]!.indexOf(widget.instrument),
    );
    _remembered[kind] = instrumentVariants[kind]![_variantSelection];
    _reveal = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: widget.open ? 1 : 0,
    )..addListener(_redraw);
    _tools = AnimationController.unbounded(
      vsync: this,
      value: _toolSelection.toDouble(),
    )..addListener(_toolsChanged);
    _variants = AnimationController.unbounded(
      vsync: this,
      value: _variantSelection.toDouble(),
    )..addListener(_variantsChanged);
  }

  void _redraw() {
    if (!_syncing) setState(() {});
  }

  void _publish() {
    if (widget.open) {
      HapticFeedback.selectionClick();
      widget.onChanged(_current);
    }
  }

  void _toolsChanged() {
    if (_syncing) return;
    final next = _tools.value.round();
    while (_toolSelection != next) {
      _toolSelection += next > _toolSelection ? 1 : -1;
      _syncing = true;
      _variants.stop();
      _variantSelection = _values.indexOf(_current);
      _variants.value = _variantSelection.toDouble();
      _syncing = false;
      _publish();
    }
    _redraw();
  }

  void _variantsChanged() {
    if (_syncing || _values.length == 1) return;
    final next = _variants.value.round();
    while (_variantSelection != next) {
      _variantSelection += next > _variantSelection ? 1 : -1;
      _remembered[_kind] = _variantAt(_variantSelection);
      _publish();
    }
    _redraw();
  }

  void _reset(String value) {
    _syncing = true;
    _tools.stop();
    _variants.stop();
    _toolSelection = instrumentKind(value).index;
    _variantSelection = math.max(0, _values.indexOf(value));
    _remembered[_kind] = _values[_variantSelection];
    _tools.value = _toolSelection.toDouble();
    _variants.value = _variantSelection.toDouble();
    _syncing = false;
  }

  @override
  void didUpdateWidget(InstrumentPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open) {
      _reset(widget.instrument);
      widget.open ? _reveal.forward() : _reveal.reverse();
    } else if (widget.instrument != oldWidget.instrument &&
        widget.instrument != _current) {
      _reset(widget.instrument);
    }
  }

  void _snap(AnimationController controller, double target) =>
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
  void _start(bool horizontal) {
    _tools.stop();
    _variants.stop();
    if (horizontal) {
      _variants.value = _variantSelection.toDouble();
    } else {
      _tools.value = _toolSelection.toDouble();
    }
  }

  void _end(AnimationController controller, double velocity) {
    final coast = (-velocity / 1600).clamp(-2.0, 2.0);
    _snap(controller, (controller.value + coast).roundToDouble());
  }

  @override
  void dispose() {
    _tools.dispose();
    _variants.dispose();
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: activeDrawingText,
    builder: (context, editing, _) {
      final typing = instrumentIsText(widget.instrument) && editing != null;
      return IgnorePointer(
        ignoring: typing,
        child: AnimatedOpacity(
          key: const ValueKey('text-picker-visibility'),
          opacity: typing ? 0 : 1,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: _buildPicker(context),
        ),
      );
    },
  );

  Widget _buildPicker(BuildContext context) {
    if (!widget.open && _reveal.isDismissed) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final padding = MediaQuery.viewPaddingOf(context);
        final reveal = Curves.easeOutCubic.transform(_reveal.value);
        final horizontal = _RibbonLayout(widget.center, size, padding, true, 3);
        final vertical = _RibbonLayout(
          widget.center,
          size,
          padding,
          false,
          _values.length,
        );
        final area = horizontal.area.expandToInclude(vertical.area);
        final toolTravel = (_tools.value - _toolSelection).abs();
        final movingTools = toolTravel > .001;
        final selection = Rect.fromCenter(
          center: widget.center,
          width: 44,
          height: 48,
        );
        Widget ribbon(
          _RibbonLayout layout,
          AnimationController scroll,
          String Function(int) valueAt,
        ) {
          final base = scroll.value.floor();
          final fraction = scroll.value - base;
          return Positioned.fromRect(
            rect: layout.area,
            child: IgnorePointer(
              child: ShaderMask(
                key: ValueKey(
                  layout.horizontal ? 'instrument-ribbon' : 'variant-ribbon',
                ),
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: layout.horizontal
                      ? Alignment.centerLeft
                      : Alignment.topCenter,
                  end: layout.horizontal
                      ? Alignment.centerRight
                      : Alignment.bottomCenter,
                  colors: const [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [
                    0,
                    layout.fadeBefore / layout.length,
                    1 - layout.fadeAfter / layout.length,
                    1,
                  ],
                ).createShader(bounds),
                child: ClipRect(
                  child: Stack(
                    children: [
                      for (
                        var offset = -layout.before;
                        offset < layout.after + 1 + fraction;
                        offset++
                      )
                        if (layout.horizontal
                            ? (movingTools || offset != 0)
                            : (!movingTools || offset != 0))
                          Positioned.fromRect(
                            rect: Rect.fromCenter(
                              center:
                                  widget.center -
                                  layout.area.topLeft +
                                  (layout.horizontal
                                      ? Offset(
                                          (offset - fraction) *
                                              layout.spacing *
                                              reveal,
                                          0,
                                        )
                                      : Offset(
                                          0,
                                          (offset - fraction) *
                                              layout.spacing *
                                              reveal,
                                        )),
                              width: 44,
                              height: 44,
                            ),
                            child: Opacity(
                              opacity:
                                  reveal *
                                  (layout.horizontal
                                      ? 1
                                      : (1 - 2 * toolTravel).clamp(0.0, 1.0)),
                              child: Transform.scale(
                                scale:
                                    1 -
                                    .1 *
                                        (offset - fraction).abs().clamp(
                                          0.0,
                                          1.0,
                                        ),
                                child: InstrumentGlyph(
                                  instrument: valueAt(base + offset),
                                ),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return IgnorePointer(
          ignoring: !widget.open,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                ),
              ),
              Positioned.fromRect(
                rect: area,
                child: Semantics(
                  label: 'Drawing instrument',
                  value: _label(_current, Theme.of(context).platform),
                  hint:
                      'Scroll horizontally for tools, vertically for variants. Tap a tool to select it, or the selected tool to close.',
                  increasedValue: _label(
                    _remembered[_kindAt(_toolSelection + 1)]!,
                    Theme.of(context).platform,
                  ),
                  decreasedValue: _label(
                    _remembered[_kindAt(_toolSelection - 1)]!,
                    Theme.of(context).platform,
                  ),
                  onIncrease: () =>
                      _snap(_tools, (_toolSelection + 1).toDouble()),
                  onDecrease: () =>
                      _snap(_tools, (_toolSelection - 1).toDouble()),
                  customSemanticsActions: {
                    if (_values.length > 1)
                      const CustomSemanticsAction(label: 'Next variant'): () =>
                          _snap(_variants, (_variantSelection + 1).toDouble()),
                    if (_values.length > 1)
                      const CustomSemanticsAction(
                        label: 'Previous variant',
                      ): () =>
                          _snap(_variants, (_variantSelection - 1).toDouble()),
                  },
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent) {
                        final across =
                            event.scrollDelta.dx.abs() >
                            event.scrollDelta.dy.abs();
                        if (!across && _values.length == 1) return;
                        final delta = across
                            ? event.scrollDelta.dx
                            : event.scrollDelta.dy;
                        _start(across);
                        _snap(
                          across ? _tools : _variants,
                          ((across ? _toolSelection : _variantSelection) +
                                  (delta > 0 ? 1 : -1))
                              .toDouble(),
                        );
                      }
                    },
                    child: GestureDetector(
                      key: const ValueKey('pen-palette'),
                      dragStartBehavior: DragStartBehavior.down,
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: (_) => _start(true),
                      onHorizontalDragUpdate: (d) =>
                          _tools.value -= d.delta.dx / horizontal.spacing,
                      onHorizontalDragEnd: (d) =>
                          _end(_tools, d.velocity.pixelsPerSecond.dx),
                      onHorizontalDragCancel: () =>
                          _snap(_tools, _tools.value.roundToDouble()),
                      onVerticalDragStart: (_) => _start(false),
                      onVerticalDragUpdate: (d) {
                        if (_values.length > 1) {
                          _variants.value -= d.delta.dy / vertical.spacing;
                        }
                      },
                      onVerticalDragEnd: (d) {
                        if (_values.length > 1) {
                          _end(_variants, d.velocity.pixelsPerSecond.dy);
                        }
                      },
                      onVerticalDragCancel: () =>
                          _snap(_variants, _variants.value.roundToDouble()),
                      onTapUp: (d) {
                        final point = d.localPosition + area.topLeft;
                        if (selection.contains(point)) {
                          widget.onClose();
                          return;
                        }
                        final across =
                            horizontal.area.contains(point) &&
                            (point.dx - widget.center.dx).abs() > 24;
                        if (!across && !vertical.area.contains(point)) {
                          widget.onClose();
                          return;
                        }
                        if (!across && _values.length == 1) {
                          widget.onClose();
                          return;
                        }
                        final layout = across ? horizontal : vertical;
                        final scroll = across ? _tools : _variants;
                        if (!across && _values.length == 1) return;
                        final delta = across
                            ? point.dx - widget.center.dx
                            : point.dy - widget.center.dy;
                        _start(across);
                        _snap(
                          scroll,
                          (scroll.value + delta / layout.spacing)
                              .roundToDouble(),
                        );
                      },
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
              ribbon(
                horizontal,
                _tools,
                (index) => _remembered[_kindAt(index)]!,
              ),
              ribbon(vertical, _variants, _variantAt),
              Positioned.fromRect(
                rect: selection,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: reveal,
                    child: CustomPaint(
                      key: const ValueKey('instrument-selection-slot'),
                      painter: const _SelectionPainter(),
                    ),
                  ),
                ),
              ),
              Positioned(
                left:
                    (widget.center.dx +
                            (widget.center.dx > size.width / 2 ? -140 : 28))
                        .clamp(4.0, math.max(4.0, size.width - 112)),
                // Placement depends only on the anchor and screen edges, never
                // on the active tool or how many variants it has.
                top: (widget.center.dy - 50).clamp(
                  padding.top,
                  size.height - padding.bottom - 20,
                ),
                child: IgnorePointer(
                  child: Opacity(
                    opacity: reveal,
                    child: SizedBox(
                      key: const ValueKey('instrument-label'),
                      width: 112,
                      height: 20,
                      child: Text(
                        _label(_current, Theme.of(context).platform),
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF66665E),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RibbonLayout {
  _RibbonLayout(
    Offset center,
    Size size,
    EdgeInsets padding,
    this.horizontal,
    int count,
  ) {
    final origin = horizontal ? center.dx : center.dy;
    final minimum = horizontal ? 0.0 : padding.top;
    final maximum = horizontal ? size.width : size.height - padding.bottom;
    final roomBefore = math.max(0, ((origin - minimum - 26) / spacing).floor());
    final roomAfter = math.max(0, ((maximum - origin - 26) / spacing).floor());
    before = math.min(roomBefore, math.max(count ~/ 2, count - 1 - roomAfter));
    after = math.min(roomAfter, count - 1 - before);
    final low = origin - before * spacing - 24 - (before == 0 ? 32 : 0);
    final high = origin + after * spacing + 24 + (after == 0 ? 32 : 0);
    area =
        (horizontal
                ? Rect.fromLTRB(low, center.dy - 26, high, center.dy + 26)
                : Rect.fromLTRB(center.dx - 26, low, center.dx + 26, high))
            .intersect(Offset.zero & size);
    final start = horizontal ? area.left : area.top;
    final end = horizontal ? area.right : area.bottom;
    fadeBefore = math.min(32.0, math.max(0.0, origin - 24 - start));
    fadeAfter = math.min(32.0, math.max(0.0, end - origin - 24));
  }
  final bool horizontal;
  double get spacing => horizontal ? 60 : 44;
  double get length => horizontal ? area.width : area.height;
  late final int before, after;
  late final Rect area;
  late final double fadeBefore, fadeAfter;
}

class _SelectionPainter extends CustomPainter {
  const _SelectionPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 44, size.height / 48);
    canvas.drawCircle(
      const Offset(22, 24),
      17,
      Paint()
        ..color = const Color(0xFF96968D)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.05,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SelectionPainter oldDelegate) => false;
}

/// The mark each tool makes, kept simple enough to sit alongside the list.
class _InstrumentPainter extends CustomPainter {
  const _InstrumentPainter(this.instrument);
  final String instrument;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 44, size.height / 44);
    final color = instrumentColor(instrument);
    if (instrumentIsText(instrument)) {
      final label = textToolLabel(instrument);
      label.paint(canvas, Offset(22 - label.width / 2, 22 - label.height / 2));
      label.dispose();
    } else if (instrumentIsEraser(instrument)) {
      canvas.drawPath(
        Path()
          ..moveTo(16, 16)
          ..lineTo(28, 28)
          ..moveTo(28, 16)
          ..lineTo(16, 28),
        Paint()
          ..color = const Color(0xFF777970)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
    } else if (instrumentIsHighlighter(instrument)) {
      final width = instrumentStrokeWidth(instrument);
      canvas.drawRect(
        Rect.fromCenter(
          center: const Offset(22, 22),
          width: width,
          height: width,
        ),
        Paint()..color = color.withValues(alpha: instrumentOpacity(instrument)),
      );
    } else {
      canvas.drawCircle(
        const Offset(22, 22),
        instrumentStrokeWidth(instrument) / 2,
        Paint()..color = color.withValues(alpha: instrumentOpacity(instrument)),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InstrumentPainter oldDelegate) =>
      instrument != oldDelegate.instrument;
}
