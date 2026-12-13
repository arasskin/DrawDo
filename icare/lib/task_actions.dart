import 'return_submit_formatter.dart';
import 'dart:async';
import 'drawing_layout.dart';
import 'task_checkbox.dart' show TaskRepeatPreview;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:native_datafriend/icare_store.dart';

const _ink = Color(0xFF77776F);
const _accent = Color(0xFFD63832);
const _taskSlideDuration = Duration(milliseconds: 700);
const _taskSlideCurve = Cubic(.75, 0, .35, 1);

/// A stable patchwork of irregular pieces disappears in a scattered order.
/// Shared corners keep the remaining ink continuous, without tile seams.
class _EraseChunksClipper extends CustomClipper<Path> {
  _EraseChunksClipper({required this.progress, required this.seed})
    : super(reclip: progress);

  final Animation<double> progress;
  final int seed;

  @override
  Path getClip(Size size) {
    final path = Path();
    if (progress.value <= 0) return path..addRect(Offset.zero & size);
    if (progress.value >= 1 || size.isEmpty) return path;
    final columns = (size.width / 10).ceil();
    final rows = (size.height / 8).ceil();
    final shape = math.Random(seed);
    final order = math.Random(seed ^ 0x5f3759df);
    final corners = List.generate(
      rows + 1,
      (y) => List.generate(columns + 1, (x) {
        final dx = (shape.nextDouble() - .5) * 5;
        final dy = (shape.nextDouble() - .5) * 4;
        return Offset(
          x == 0
              ? 0
              : x == columns
              ? size.width
              : x * 10.0 + dx,
          y == 0
              ? 0
              : y == rows
              ? size.height
              : y * 8.0 + dy,
        );
      }),
    );
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < columns; x++) {
        if (order.nextDouble() < progress.value) continue;
        path.addPolygon([
          corners[y][x],
          corners[y][x + 1],
          corners[y + 1][x + 1],
          corners[y + 1][x],
        ], true);
      }
    }
    return path;
  }

  @override
  bool shouldReclip(_EraseChunksClipper oldClipper) =>
      oldClipper.seed != seed || oldClipper.progress != progress;
}

/// Task-local controls shared by the main list and calendar day list.
class TaskActions extends StatefulWidget {
  const TaskActions({
    super.key,
    required this.store,
    required this.taskId,
    required this.child,
    this.day,
    this.padding = EdgeInsets.zero,
  });
  final IcareStore store;
  final int taskId;
  final String? day;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  State<TaskActions> createState() => _TaskActionsState();
}

class _TaskActionsState extends State<TaskActions>
    with TickerProviderStateMixin {
  bool _open = false, _weekdays = false;
  int _mask = 0;
  int? _repeatPreview;
  bool _moving = false, _copying = false, _erasing = false;
  final _copySource = GlobalKey();
  final _eraseBody = GlobalKey();
  ui.Image? _copyImage;
  late final AnimationController _copyFlight;

  @override
  void initState() {
    super.initState();
    _copyFlight = AnimationController(vsync: this, duration: _taskSlideDuration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          final image = _copyImage;
          setState(() {
            _copyImage = null;
            _copying = false;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) => image?.dispose());
        }
      });
  }

  late final _copySlide = Tween(
    begin: Offset.zero,
    end: const Offset(1.05, 0),
  ).chain(CurveTween(curve: _taskSlideCurve)).animate(_copyFlight);

  void _copyTomorrow() {
    if (_moving || _copying || _erasing) return;
    setState(() {
      _copying = true;
    });
    widget.store.taskTomorrow(
      widget.taskId,
      keepToday: true,
      fromDate: widget.day,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final boundary =
          _copySource.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null || !boundary.attached || !boundary.hasSize) {
        setState(() => _copying = false);
        return;
      }
      // Snapshot just the checkbox and text: no duplicate editors, gesture
      // targets, or native subscriptions in the departing ghost.
      final image = boundary.toImageSync(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
      setState(() => _copyImage = image);
      _copyFlight.forward(from: 0);
    });
  }

  late final _departure = AnimationController(
    vsync: this,
    duration: _taskSlideDuration,
  );
  late final _slideOut = Tween(
    begin: Offset.zero,
    end: const Offset(1.05, 0),
  ).chain(CurveTween(curve: _taskSlideCurve)).animate(_departure);
  late final _fadeOut = Tween(begin: 1.0, end: 0.0)
      .chain(
        CurveTween(curve: const Interval(.1, .85, curve: Curves.easeInOut)),
      )
      .animate(_departure);
  late final _closeSpace = Tween(begin: 1.0, end: 0.0)
      .chain(
        CurveTween(curve: const Interval(.35, 1, curve: Curves.easeInOutCubic)),
      )
      .animate(_departure);

  late final _eraseSpace = Tween(begin: 1.0, end: 0.0)
      .chain(
        CurveTween(curve: const Interval(.86, 1, curve: Curves.easeInOutCubic)),
      )
      .animate(_departure);
  late final _eraseProgress = CurveTween(
    curve: const Interval(0, .86),
  ).animate(_departure);

  void _eraseTask() {
    if (_moving || _copying || _erasing) return;
    final store = widget.store, id = widget.taskId;
    setState(() {
      _erasing = true;
      _open = false;
      _weekdays = false;
      _repeatPreview = null;
    });
    _departure.duration = const Duration(milliseconds: 200);
    _departure.forward().whenCompleteOrCancel(() => store.eraseTask(id));
  }

  void _moveTomorrow() {
    if (_moving || _copying || _erasing) return;
    final store = widget.store,
        id = widget.taskId,
        day = widget.day ?? IcareStore.today();
    setState(() {
      _moving = true;
      _open = false;
      _weekdays = false;
      _repeatPreview = null;
    });
    _departure.forward().whenCompleteOrCancel(() {
      // Finish the requested move even if the user leaves this view mid-animation.
      store.taskTomorrow(id, fromDate: day);
    });
  }

  @override
  void dispose() {
    _departure.dispose();
    _copyFlight.dispose();
    _copyImage?.dispose();
    super.dispose();
  }

  void _close() {
    if (_open) {
      FocusScope.of(context).unfocus();
      setState(() {
        _open = false;
        _weekdays = false;
        _repeatPreview = null;
      });
    }
  }

  void _show() {
    FocusScope.of(context).unfocus();
    HapticFeedback.selectionClick();
    setState(() {
      _open = true;
      _weekdays = false;
      _repeatPreview = null;
      _mask = widget.store.repeatWeekdays(widget.taskId);
    });
  }

  void _revealIntoView() {
    if (_open) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
  }

  Widget _button(
    String label,
    String hint,
    IconData icon,
    VoidCallback action, {
    bool selected = false,
  }) => Expanded(
    child: Tooltip(
      message: hint,
      child: TextButton(
        onPressed: () {
          FocusScope.of(context).unfocus();
          action();
        },
        style: TextButton.styleFrom(
          foregroundColor: selected ? _accent : _ink,
          overlayColor: Colors.transparent,
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          minimumSize: const Size(0, 52),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 21),
            const SizedBox(height: 4),
            SizedBox(
              height: 26,
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(
                  fontFamily: 'CupertinoSystemText',
                  fontFamilyFallback: [],
                  fontSize: 10,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: _moving || _copying || _erasing,
    child: SizeTransition(
      key: const ValueKey('task-departure'),
      sizeFactor: _erasing ? _eraseSpace : _closeSpace,
      axisAlignment: -1,
      child: SlideTransition(
        position: _erasing
            ? const AlwaysStoppedAnimation(Offset.zero)
            : _slideOut,
        child: FadeTransition(
          opacity: _erasing ? const AlwaysStoppedAnimation(1.0) : _fadeOut,
          child: _erasing
              ? ClipPath(
                  key: const ValueKey('task-erase-chunks'),
                  clipper: _EraseChunksClipper(
                    progress: _eraseProgress,
                    seed: widget.taskId,
                  ),
                  child: Padding(
                    key: _eraseBody,
                    padding: widget.padding,
                    child: _controls(),
                  ),
                )
              : Padding(
                  key: _eraseBody,
                  padding: widget.padding,
                  child: _controls(),
                ),
        ),
      ),
    ),
  );

  Widget _controls() => TapRegion(
    onTapOutside: (_) => _close(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: _show,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              RepaintBoundary(
                key: _copySource,
                child: TaskRepeatPreview(
                  repeating: _repeatPreview == null
                      ? null
                      : _repeatPreview != 0,
                  child: widget.child,
                ),
              ),
              if (_copyImage != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: SlideTransition(
                        position: _copySlide,
                        child: RawImage(
                          key: const ValueKey('task-copy-ghost'),
                          image: _copyImage,
                          fit: BoxFit.fill,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        DrawingSpace(
          child: _ControlsReveal(
            key: const ValueKey('task-actions-reveal'),
            open: _open,
            onOpened: _revealIntoView,
            child: SizedBox(
              width: 248,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _button(
                        'Erase',
                        'Erase task',
                        Icons.delete_outline_rounded,
                        _eraseTask,
                      ),
                      _button(
                        'Tomorrow',
                        'Move task to the following day',
                        Icons.arrow_forward_rounded,
                        _moveTomorrow,
                      ),
                      _button(
                        'Today & tomorrow',
                        'Copy to the following day and keep this task',
                        Icons.double_arrow_rounded,
                        _copyTomorrow,
                      ),
                      _button(
                        'Repeat',
                        'Choose repeat weekdays',
                        Icons.autorenew_rounded,
                        () => setState(() => _weekdays = !_weekdays),
                        selected: _weekdays || _mask != 0,
                      ),
                    ],
                  ),
                  _ControlsReveal(
                    open: _weekdays,
                    onOpened: _revealIntoView,
                    child: WeekdayStrip(
                      mask: _mask,
                      onPreviewChanged: (mask) =>
                          setState(() => _repeatPreview = mask),
                      onChanged: (mask) {
                        setState(() => _mask = mask);
                        widget.store.setRepeatWeekdays(widget.taskId, mask);
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Both the action row and weekday strip unfold, fade and settle into place.
class _ControlsReveal extends StatefulWidget {
  const _ControlsReveal({
    super.key,
    required this.open,
    required this.child,
    this.onOpened,
  });
  final bool open;
  final Widget child;
  final VoidCallback? onOpened;
  @override
  State<_ControlsReveal> createState() => _ControlsRevealState();
}

class _ControlsRevealState extends State<_ControlsReveal>
    with SingleTickerProviderStateMixin {
  DrawingLayout? _inkLayout;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inkLayout = DrawingLayout.maybeOf(context);
  }

  late final _animation =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
          reverseDuration: const Duration(milliseconds: 180),
          value: widget.open ? 1 : 0,
        )
        ..addListener(() => _inkLayout?.invalidate())
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) widget.onOpened?.call();
        });
  late final _ease = CurvedAnimation(
    parent: _animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final _slide = Tween(
    begin: const Offset(0, -.12),
    end: Offset.zero,
  ).animate(_ease);

  @override
  void didUpdateWidget(_ControlsReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open) {
      widget.open ? _animation.forward() : _animation.reverse();
    }
  }

  @override
  void dispose() {
    _ease.dispose();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _animation,
    builder: (_, child) => IgnorePointer(
      ignoring: !widget.open,
      child: Offstage(
        offstage: _animation.isDismissed,
        child: SizeTransition(
          sizeFactor: _ease,
          axisAlignment: -1,
          child: FadeTransition(
            opacity: _ease,
            child: SlideTransition(position: _slide, child: child),
          ),
        ),
      ),
    ),
    child: widget.child,
  );
}

/// Each sweep paints the crossed days, including labels skipped by fast moves.
/// Reversing across a day switches between selecting and clearing.
class WeekdayStrip extends StatefulWidget {
  const WeekdayStrip({
    super.key,
    required this.mask,
    required this.onChanged,
    this.onPreviewChanged,
  });
  final int mask;
  final ValueChanged<int> onChanged;
  final ValueChanged<int?>? onPreviewChanged;
  @override
  State<WeekdayStrip> createState() => _WeekdayStripState();
}

class _WeekdayStripState extends State<WeekdayStrip> {
  static const _days = [7, 1, 2, 3, 4, 5, 6];
  static const _names = [
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];
  late int _value = widget.mask;
  int? _dragMask, _pointer;

  @override
  void didUpdateWidget(WeekdayStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mask != widget.mask) _value = widget.mask;
  }

  int _start = 0, _last = 0, _direction = 0;
  bool _select = true, _cancelled = false;
  int _index(double x, double width) => (x / (width / 7)).floor().clamp(0, 6);
  int _bit(int index) => 1 << (_days[index] - 1);

  void _tap(int index) {
    setState(() => _value ^= _bit(index));
    widget.onChanged(_value);
  }

  void _begin(int index) {
    if (_dragMask != null) return;
    _start = _last = index;
    _direction = 0;
    _select = _value & _bit(index) == 0;
    _dragMask = _value;
    _paint(index);
  }

  void _cancelPreview() {
    if (_dragMask == null) return;
    setState(() => _dragMask = null);
    widget.onPreviewChanged?.call(null);
  }

  void _commitPreview() {
    if (_cancelled || _dragMask == null) {
      _cancelPreview();
      return;
    }
    final mask = _dragMask!;
    setState(() {
      _value = mask;
      _dragMask = null;
    });
    widget.onChanged(mask);
    widget.onPreviewChanged?.call(null);
  }

  void _paint(int index) {
    final direction = (index - _last).sign;
    // Small movement within a label should not flip modes or flicker its state.
    if (direction == 0 && _direction != 0) return;
    if (direction != 0) {
      if (_direction != 0 && direction != _direction) _select = !_select;
      _direction = direction;
    }
    var mask = _dragMask!;
    final from = index < _last ? index : _last;
    final to = index > _last ? index : _last;
    for (var i = from; i <= to; i++) {
      mask = _select ? mask | _bit(i) : mask & ~_bit(i);
    }
    setState(() {
      _dragMask = mask;
      _last = index;
    });
    widget.onPreviewChanged?.call(mask);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) => Listener(
      onPointerDown: (event) {
        if (_pointer != null) return;
        _pointer = event.pointer;
        _cancelled = false;
        _begin(_index(event.localPosition.dx, constraints.maxWidth));
      },
      onPointerUp: (event) {
        if (_pointer == event.pointer) _pointer = null;
      },
      onPointerCancel: (event) {
        if (_pointer != event.pointer) return;
        _pointer = null;
        _cancelled = true;
        _cancelPreview();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: (details) {
          if (_cancelled) return;
          if (_dragMask != null) {
            _commitPreview();
          } else {
            _tap(_index(details.localPosition.dx, constraints.maxWidth));
          }
        },
        onHorizontalDragStart: (details) {
          _begin(_start);
          _paint(_index(details.localPosition.dx, constraints.maxWidth));
        },
        onHorizontalDragUpdate: (details) =>
            _paint(_index(details.localPosition.dx, constraints.maxWidth)),
        onHorizontalDragEnd: (_) => _commitPreview(),
        onHorizontalDragCancel: _cancelPreview,
        child: Row(
          children: [
            for (var index = 0; index < 7; index++)
              Expanded(
                child: Semantics(
                  label: _names[index],
                  button: true,
                  selected: (_dragMask ?? _value) & _bit(index) != 0,
                  onTap: () => _tap(index),
                  excludeSemantics: true,
                  child: Tooltip(
                    message: _names[index],
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 100),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'CupertinoSystemText',
                            fontFamilyFallback: [],
                            fontSize: 17,
                            height: 1,
                            leadingDistribution: TextLeadingDistribution.even,
                            color: (_dragMask ?? _value) & _bit(index) != 0
                                ? _accent
                                : _ink,
                            fontWeight: (_dragMask ?? _value) & _bit(index) != 0
                                ? FontWeight.w600
                                : FontWeight.w400,
                            decoration: (_dragMask ?? _value) & _bit(index) != 0
                                ? TextDecoration.underline
                                : TextDecoration.none,
                            decorationColor: _accent,
                            decorationThickness: 1.2,
                          ),
                          child: Text(_names[index][0]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Wait for Return's text edit before clearing the entry. Submitting from its
/// earlier action event lets iOS's subsequent edit restore the submitted text.
class AddTaskTextField extends StatefulWidget {
  const AddTaskTextField({
    super.key,
    required this.style,
    required this.onSubmitted,
    required this.text,
    required this.onChanged,
  });
  final String text;
  final TextStyle style;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  State<AddTaskTextField> createState() => _AddTaskTextFieldState();
}

class _AddTaskTextFieldState extends State<AddTaskTextField>
    with WidgetsBindingObserver {
  late final _controller = TextEditingController(text: widget.text);
  final _focus = FocusNode();
  late final _entryChanges = Listenable.merge([_controller, _focus]);
  late final _returnFormatter = ReturnSubmitFormatter(_submit);
  bool _submitting = false;
  ui.FlutterView? _view;
  bool _wasFocused = false;
  bool _keyboardWasVisible = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
  }

  void _focusChanged() {
    final focused = _focus.hasFocus;
    final lostFocus = _wasFocused && !focused;
    _wasFocused = focused;
    _keyboardWasVisible = focused && (_view?.viewInsets.bottom ?? 0) > 0;
    if (lostFocus) _submit();
  }

  @override
  void didChangeMetrics() {
    final visible = (_view?.viewInsets.bottom ?? 0) > 0;
    // System dismissal can hide the keyboard without clearing field focus.
    final dismissed = _focus.hasFocus && _keyboardWasVisible && !visible;
    _keyboardWasVisible = _focus.hasFocus && visible;
    if (dismissed) _submit();
  }

  @override
  void didUpdateWidget(AddTaskTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTaskText(_controller, widget.text);
  }

  void _submit() {
    if (!mounted || _submitting) return;
    _submitting = true;
    final title = _controller.text;
    _focus.unfocus();
    // Let focus loss settle before clearing. Return has already scheduled a
    // caret reveal: an inactive selection prevents it chasing the blank adder
    // down the list after insertion while the keyboard is still closing.
    scheduleMicrotask(() {
      if (!mounted) return;
      try {
        _controller.value = TextEditingValue.empty;
        widget.onChanged('');
        if (title.trim().isNotEmpty) widget.onSubmitted(title);
      } finally {
        _submitting = false;
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _entryChanges,
    builder: (context, child) => SizedBox(
      width: _focus.hasFocus || _controller.text.isNotEmpty ? 200 : 56,
      child: child,
    ),
    child: TextField(
      controller: _controller,
      focusNode: _focus,
      style: widget.style,
      cursorHeight: 38,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      maxLines: null,
      inputFormatters: [_returnFormatter],
      onChanged: widget.onChanged,
      onSubmitted: (_) => _submit(),
      onTapOutside: (_) => _focus.unfocus(),
      decoration: const InputDecoration(border: InputBorder.none),
    ),
  );
}

/// Taps place the native text caret; long press belongs to the task actions.
/// Keyboard editing uses a standard TextField.
class TaskActionTextField extends StatefulWidget {
  const TaskActionTextField({
    super.key,
    required this.text,
    required this.style,
    required this.onSubmitted,
    required this.onChanged,
  });
  final String text;
  final ValueChanged<String> onChanged;
  final TextStyle style;
  final ValueChanged<String> onSubmitted;

  @override
  State<TaskActionTextField> createState() => _TaskActionTextFieldState();
}

class _TaskActionTextFieldState extends State<TaskActionTextField> {
  final _field = GlobalKey();
  late final _controller = TextEditingController(text: widget.text);
  final _focus = FocusNode();
  late final _returnFormatter = ReturnSubmitFormatter(_submit);
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(TaskActionTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.text) {
      _syncTaskText(_controller, widget.text);
      _edited = false;
    }
  }

  void _commit() {
    if (!_edited) return;
    _edited = false;
    widget.onSubmitted(_controller.text);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _submit() {
    if (!mounted) return;
    _commit();
    _focus.unfocus();
  }

  void _tap(TapUpDetails details) {
    RenderEditable? editable;
    void visit(RenderObject object) {
      if (object is RenderEditable) {
        editable = object;
        return;
      }
      object.visitChildren(visit);
    }

    final object = _field.currentContext?.findRenderObject();
    if (object != null) visit(object);
    final position = editable?.getPositionForPoint(details.globalPosition);
    if (position != null) {
      _controller.selection = TextSelection.collapsed(
        offset: position.offset,
        affinity: position.affinity,
      );
    }
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    // The native field ignores pointer events so the task owns long presses.
    // Track outside taps around the actual interactive wrapper instead.
    onTapOutside: (_) => _focus.unfocus(),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: _tap,
      child: IgnorePointer(
        child: TextField(
          key: _field,
          controller: _controller,
          focusNode: _focus,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          inputFormatters: [_returnFormatter],
          autocorrect: false,
          maxLines: null,
          style: widget.style,
          onChanged: (text) {
            _edited = true;
            widget.onChanged(text);
          },
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(border: InputBorder.none),
        ),
      ),
    ),
  );
}

// Local query echoes must not reset selection, composing text, or the keyboard.
// Only a genuinely different value from the database updates the editor.
void _syncTaskText(TextEditingController controller, String text) {
  if (controller.text == text) return;
  final selection = controller.selection;
  controller.value = TextEditingValue(
    text: text,
    selection: selection.isValid
        ? TextSelection(
            baseOffset: math.min(selection.baseOffset, text.length),
            extentOffset: math.min(selection.extentOffset, text.length),
            affinity: selection.affinity,
            isDirectional: selection.isDirectional,
          )
        : TextSelection.collapsed(offset: text.length),
  );
}
