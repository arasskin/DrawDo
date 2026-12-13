import 'dart:math' as math;
import 'package:flutter/widgets.dart';

/// View-local space inserted by task menus. Stored ink coordinates stay intact.
class DrawingLayout extends ChangeNotifier {
  DrawingLayout._(ScrollController controller) {
    controller.addListener(invalidate);
  }
  static final _layouts = Expando<DrawingLayout>();
  static DrawingLayout forController(ScrollController controller) =>
      _layouts[controller] ??= DrawingLayout._(controller);
  static DrawingLayout? maybeOf(BuildContext context) {
    final controller = Scrollable.maybeOf(context)?.widget.controller;
    return controller == null ? null : forController(controller);
  }

  final _spaces = <Object, _Space? Function()>{};
  final _tops = Expando<double>();
  List<_Space>? _snapshot;
  Duration? _snapshotTime;
  void _register(Object owner, _Space? Function() measure) {
    _spaces[owner] = measure;
    invalidate();
  }

  void _unregister(Object owner) {
    if (_spaces.remove(owner) != null) invalidate();
  }

  void invalidate() {
    _snapshot = null;
    notifyListeners();
  }

  List<_Space> get _gaps {
    final frame = WidgetsBinding.instance.currentSystemFrameTimeStamp;
    if (_snapshot != null && _snapshotTime == frame) return _snapshot!;
    // Read after layout, at paint/hit-test time, so ink and rows use the same
    // frame's geometry rather than a post-frame measurement one frame behind.
    final spaces =
        _spaces.values.map((measure) => measure()).whereType<_Space>().toList()
          ..sort((a, b) => a.top.compareTo(b.top));
    var preceding = 0.0;
    final gaps = <_Space>[];
    for (final space in spaces) {
      gaps.add(_Space(space.top - preceding, space.height));
      preceding += space.height;
    }
    _snapshotTime = frame;
    return _snapshot = gaps;
  }

  double offsetForPoints(Iterable<dynamic> points) {
    final gaps = _gaps;
    if (gaps.isEmpty) return 0;
    final top = _tops[points] ?? _measureTop(points);
    if (!top.isFinite) return 0;
    var offset = 0.0;
    for (final gap in gaps) {
      if (top >= gap.top - .01) offset += gap.height;
    }
    return offset;
  }

  double _measureTop(Iterable<dynamic> points) {
    var top = double.infinity, index = 0;
    for (final point in points) {
      if ((index++).isOdd) top = math.min(top, (point as num).toDouble());
    }
    _tops[points] = top;
    return top;
  }

  double contentY(double displayedY) {
    var result = displayedY, preceding = 0.0;
    for (final gap in _gaps) {
      final start = gap.top + preceding;
      if (displayedY > start) {
        result -= math.min(gap.height, displayedY - start);
      }
      preceding += gap.height;
    }
    return result;
  }
}

class _Space {
  const _Space(this.top, this.height);
  final double top, height;
}

/// Wrap only the expanding controls, excluding the task itself and its padding.
class DrawingSpace extends StatefulWidget {
  const DrawingSpace({super.key, required this.child});
  final Widget child;
  @override
  State<DrawingSpace> createState() => _DrawingSpaceState();
}

class _DrawingSpaceState extends State<DrawingSpace> {
  final _box = GlobalKey();
  DrawingLayout? _layout;
  ScrollableState? _scrollable;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollable = Scrollable.maybeOf(context);
    final layout = DrawingLayout.maybeOf(context);
    if (identical(layout, _layout)) return;
    _layout?._unregister(this);
    _layout = layout;
    _layout?._register(this, _measure);
  }

  @override
  void didUpdateWidget(DrawingSpace oldWidget) {
    super.didUpdateWidget(oldWidget);
    _layout?.invalidate();
  }

  _Space? _measure() {
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    final viewport = _scrollable?.context.findRenderObject() as RenderBox?;
    if (box == null ||
        viewport == null ||
        !box.attached ||
        !box.hasSize ||
        box.size.height <= .01) {
      return null;
    }
    return _Space(
      box.localToGlobal(Offset.zero, ancestor: viewport).dy +
          _scrollable!.position.pixels,
      box.size.height,
    );
  }

  @override
  void dispose() {
    _layout?._unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(key: _box, child: widget.child);
}
