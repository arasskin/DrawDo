import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:native_datafriend/icare_store.dart';
import 'calendar_day_preview.dart';
import 'view_state.dart';

const dayHeadingExtent = 36.0;
const _dayMotionCurve = Curves.easeOutCubic;
const _dayContentCurve = Interval(0, .18, curve: Curves.easeOut);

class CalendarDayPage {
  const CalendarDayPage(this.contextName, this.offset);
  final String contextName;
  final double offset;
}

/// One frame shared by the expanding list and its viewport-space drawings.
class CalendarDayTransition {
  const CalendarDayTransition({
    required this.bounds,
    required this.viewport,
    required this.opacity,
    Rect? contentBounds,
    this.cornerRadius = 0,
    this.pages = const [],
  }) : contentBounds = contentBounds ?? bounds;
  final Rect bounds, contentBounds;
  final Size viewport;
  final double opacity, cornerRadius;
  final List<CalendarDayPage> pages;
  List<CalendarDayPage> pagesFor(String contextName) =>
      pages.isEmpty ? [CalendarDayPage(contextName, 0)] : pages;
  CalendarDayTransition pageFrame(CalendarDayPage page) =>
      CalendarDayTransition(
        bounds: bounds,
        contentBounds: contentBounds.shift(
          Offset(page.offset * contentBounds.width, 0),
        ),
        viewport: viewport,
        opacity: opacity,
        cornerRadius: cornerRadius,
      );
  bool get isFullScreen =>
      bounds == (Offset.zero & viewport) &&
      contentBounds == bounds &&
      pages.every((page) => page.offset.abs() < .001);

  void applyToCanvas(Canvas canvas) {
    canvas.clipRRect(
      RRect.fromRectAndRadius(bounds, Radius.circular(cornerRadius)),
    );
    canvas.clipRect(contentBounds);
    canvas.translate(contentBounds.left, contentBounds.top);
    canvas.scale(
      contentBounds.width / viewport.width,
      contentBounds.height / viewport.height,
    );
  }
}

/// At the top, let the day card handle a downward pull instead of bouncing the
/// list inside it. Upward scrolling and the bottom edge keep platform physics.
class CalendarDayScrollPhysics extends AlwaysScrollableScrollPhysics {
  const CalendarDayScrollPhysics({super.parent, bool Function()? isHeld})
    : _isHeld = isHeld;
  final bool Function()? _isHeld;

  factory CalendarDayScrollPhysics.forContext(BuildContext context) {
    final state = context.findAncestorStateOfType<_CalendarScreenState>();
    return CalendarDayScrollPhysics(
      isHeld: () =>
          state != null &&
          (state._dragging || state._returning || state._closing),
    );
  }

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) =>
      _isHeld?.call() == true
      ? 0
      : super.applyPhysicsToUserOffset(position, offset);

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) => _isHeld?.call() == true
      ? null
      : super.createBallisticSimulation(position, velocity);
  @override
  CalendarDayScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      CalendarDayScrollPhysics(parent: buildParent(ancestor), isHeld: _isHeld);
  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    if (value < position.minScrollExtent && value < position.pixels) {
      return value - math.min(position.pixels, position.minScrollExtent);
    }
    return super.applyBoundaryConditions(position, value);
  }
}

/// A calendar day is UI state. Recheck at local midnight and after app resume.
class TodayTasks extends StatefulWidget {
  const TodayTasks({
    super.key,
    required this.builder,
    this.now,
    this.onDayChanged,
  });
  final Widget Function(String date) builder;
  final DateTime Function()? now;
  final ValueChanged<String>? onDayChanged;
  @override
  State<TodayTasks> createState() => _TodayTasksState();
}

class _TodayTasksState extends State<TodayTasks> with WidgetsBindingObserver {
  Timer? _timer;
  late String _day;
  DateTime get _now => widget.now?.call() ?? DateTime.now();
  @override
  void initState() {
    super.initState();
    _day = IcareStore.dateKey(_now);
    widget.onDayChanged?.call(_day);
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final now = _now;
    final next = DateTime(now.year, now.month, now.day + 1);
    _timer = Timer(
      next.difference(now) + const Duration(milliseconds: 50),
      _refresh,
    );
  }

  void _refresh() {
    final day = IcareStore.dateKey(_now);
    if (day != _day) {
      widget.onDayChanged?.call(day);
      setState(() => _day = day);
    }
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_day);
}

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({
    super.key,
    required this.store,
    required this.taskListBuilder,
    this.scrollController,
    this.onDayChanged,
    this.onGridOffsetChanged,
    this.onDayTransitionChanged,
    this.dayScrollOffset,
    this.initialDate,
    this.now,
    this.viewState,
  });
  final IcareStore store;
  final Widget Function(String date, Widget header) taskListBuilder;
  final ScrollController? scrollController;
  final ValueChanged<String?>? onDayChanged;
  final ValueChanged<double>? onGridOffsetChanged;
  final ValueChanged<CalendarDayTransition?>? onDayTransitionChanged;
  final double Function(String date)? dayScrollOffset;
  final DateTime? initialDate;
  final DateTime Function()? now;
  final ViewState? viewState;
  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  static const _red = Color(0xFFD63832);
  final _center = GlobalKey();
  final _stage = GlobalKey();
  final _selectedCell = GlobalKey();
  final _todayCell = GlobalKey();
  final _todayDirection = ValueNotifier<int>(0);
  IconData _todayArrowIcon = Icons.arrow_upward_rounded;
  bool _todayUpdatePending = false;
  late final DateTime _origin, _inkOrigin;
  double? _publishedGridOffset;
  static const _monthInsets = EdgeInsets.fromLTRB(22, 22, 22, 18);
  late final ScrollController _scroll;
  late final AnimationController _opening;
  late PageController _dayPages;
  late final AnimationController _settle;
  final _pullChanged = ValueNotifier<int>(0);
  int? _pointer;
  Offset? _pointerStart, _lastPointer, _dragStart;
  Offset _dragOffset = Offset.zero, _returnFrom = Offset.zero;
  VelocityTracker? _velocity;
  bool _dragging = false, _returning = false, _keyboardAtDown = false;
  CalendarDayTransition? _closeFrom;
  double _closeBackground = 1;
  DateTime? _selected;
  Rect? _selectedBounds;
  bool _closing = false;
  bool _switchingDay = false;
  static final _firstDay = DateTime.utc(1);
  static final _dayCount = DateTime.utc(10000).difference(_firstDay).inDays;
  int _dayIndex(DateTime date) => DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(_firstDay).inDays;
  DateTime _dateAt(int index) {
    final utc = DateTime.utc(1, 1, 1 + index);
    return DateTime(utc.year, utc.month, utc.day);
  }

  void _prepareDays(DateTime date) {
    final index = _dayIndex(date);
    for (var i = index - 1; i <= index + 1; i++) {
      if (i >= 0 && i < _dayCount) {
        widget.store.ensureAddRow(IcareStore.dateKey(_dateAt(i)));
      }
    }
  }

  PageController _newDayPages(DateTime date) =>
      PageController(initialPage: _dayIndex(date), keepPage: false)
        ..addListener(_publishDayTransition);
  List<CalendarDayPage> get _visibleDays {
    final position =
        _dayPages.hasClients && _dayPages.position.hasContentDimensions
        ? _dayPages.page!
        : _dayPages.initialPage.toDouble();
    final rounded = position.round();
    final page = (position - rounded).abs() < .00001
        ? rounded.toDouble()
        : position;
    return [
      for (var i = page.floor(); i <= page.ceil(); i++)
        if (i >= 0 && i < _dayCount)
          CalendarDayPage(
            'calendar/${IcareStore.dateKey(_dateAt(i))}',
            i - page,
          ),
    ];
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final savedDay = widget.viewState?.calendarDay;
    _selected = savedDay == null ? null : DateTime.parse(savedDay);
    final date =
        widget.initialDate ??
        widget.viewState?.calendarMonth ??
        _selected ??
        widget.now?.call() ??
        DateTime.now();
    _origin = DateTime(date.year, date.month);
    widget.viewState?.rememberCalendarMonth(_origin);
    _inkOrigin = DateTime.parse(
      widget.store.ensureCalendarGridOrigin(IcareStore.dateKey(_origin)),
    );
    _scroll =
        widget.scrollController ??
        ScrollController(
          initialScrollOffset: widget.viewState?.scrollOffset('calendar') ?? 0,
        );
    _scroll.addListener(_rememberViewport);
    _selectedBounds = _selected == null ? null : Rect.zero;
    if (_selected != null) {
      _prepareDays(_selected!);
    }
    _opening = AnimationController(
      value: _selected == null ? 0 : 1,
      vsync: this,
      duration: const Duration(milliseconds: 560),
      reverseDuration: const Duration(milliseconds: 460),
    )..addListener(_publishDayTransition);
    _dayPages = _newDayPages(_selected ?? date);
    _settle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(_publishDayTransition);
    if (_selected != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreOpenDay());
    }
  }

  void _rememberViewport() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    widget.viewState?.rememberScroll(
      'calendar',
      position.pixels.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _restoreOpenDay() {
    if (!mounted || _selected == null) return;
    final stage = _stage.currentContext?.findRenderObject() as RenderBox?;
    final cell = _selectedCell.currentContext?.findRenderObject() as RenderBox?;
    if (stage == null) return;
    setState(() {
      _selectedBounds = cell == null
          ? Rect.fromCenter(
              center: stage.size.center(Offset.zero),
              width: stage.size.width / 7,
              height: 80,
            )
          : cell.localToGlobal(Offset.zero, ancestor: stage) & cell.size;
    });
    widget.onDayChanged?.call(IcareStore.dateKey(_selected!));
    _publishDayTransition();
  }

  double _monthExtent(
    DateTime month,
    MaterialLocalizations local,
    Size viewport,
  ) {
    final offset = (month.weekday % 7 - local.firstDayOfWeekIndex + 7) % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final weeks = (offset + days + 6) ~/ 7;
    return math.max(
      viewport.height * .8,
      _monthInsets.vertical + 76 + weeks * 64,
    );
  }

  double _monthOffset(
    DateTime date,
    MaterialLocalizations local,
    Size viewport,
  ) {
    final start = _origin.year * 12 + _origin.month - 1;
    final end = date.year * 12 + date.month - 1;
    var distance = 0.0;
    for (
      var month = math.min(start, end);
      month < math.max(start, end);
      month++
    ) {
      distance += _monthExtent(
        DateTime(month ~/ 12, month % 12 + 1),
        local,
        viewport,
      );
    }
    return end < start ? -distance : distance;
  }

  void _updateTodayAfterLayout(String today) {
    if (_todayUpdatePending) return;
    _todayUpdatePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _todayUpdatePending = false;
      if (!mounted || !_scroll.hasClients) return;
      final stage = _stage.currentContext?.findRenderObject() as RenderBox?;
      if (stage == null || !stage.hasSize) return;
      final cell = _todayCell.currentContext?.findRenderObject() as RenderBox?;
      final top = MediaQuery.viewPaddingOf(context).top + 12;
      final bottom =
          stage.size.height - MediaQuery.viewPaddingOf(context).bottom - 56;
      if (cell != null && cell.hasSize) {
        final numberY = cell
            .localToGlobal(const Offset(0, 16), ancestor: stage)
            .dy;
        _todayDirection.value = numberY < top ? -1 : (numberY > bottom ? 1 : 0);
      } else {
        final target = _monthOffset(
          DateTime.parse(today),
          MaterialLocalizations.of(context),
          stage.size,
        );
        _todayDirection.value = target < _scroll.offset ? -1 : 1;
      }
    });
  }

  Future<void> _goToToday(String today) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final date = DateTime.parse(today);
    if (_selected != null) {
      if (_closing || _dragging || _returning) return;
      _prepareDays(date);
      await _dayPages.animateToPage(
        _dayIndex(date),
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeInOutCubic,
      );
      return;
    }
    final stage = _stage.currentContext!.findRenderObject()! as RenderBox;
    final target = _monthOffset(
      date,
      MaterialLocalizations.of(context),
      stage.size,
    );
    await _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 480),
      curve: Curves.easeInOutCubic,
    );
    if (!mounted || _selected != null) return;
    // On short screens the last row can sit below the viewport even with the
    // month heading at the top. Bring the actual day into view in that case.
    final cell = _todayCell.currentContext;
    if (cell != null && cell.mounted && _todayDirection.value != 0) {
      await Scrollable.ensureVisible(
        cell,
        alignment: .5,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _todayButton(String today) => Positioned(
    left: 0,
    right: 0,
    bottom: MediaQuery.viewPaddingOf(context).bottom + 12,
    child: Center(
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _todayDirection,
          _dayPages,
          _opening,
          _settle,
          _pullChanged,
        ]),
        builder: (context, _) {
          final day = _selected;
          final difference = day == null
              ? 0
              : _dayIndex(DateTime.parse(today)) - _dayIndex(day);
          final direction = day == null
              ? _todayDirection.value
              : difference.sign;
          final visible =
              direction != 0 &&
              !_closing &&
              !_dragging &&
              !_returning &&
              (day == null || _opening.status == AnimationStatus.completed);
          final icon = day == null
              ? (direction < 0
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded)
              : (direction < 0
                    ? Icons.arrow_back_rounded
                    : Icons.arrow_forward_rounded);
          // Keep the rendered direction while opacity animates to zero.
          if (visible) _todayArrowIcon = icon;
          return IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: IconButton(
                key: const ValueKey('calendar-today-button'),
                tooltip: 'Today',
                onPressed: visible ? () => _goToToday(today) : null,
                icon: Icon(
                  _todayArrowIcon,
                  size: 24,
                  color: const Color(0xFF62625D),
                ),
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                padding: EdgeInsets.zero,
              ),
            ),
          );
        },
      ),
    ),
  );

  void _publishGridOffset(MaterialLocalizations local, Size viewport) {
    final start = _inkOrigin.year * 12 + _inkOrigin.month - 1;
    final end = _origin.year * 12 + _origin.month - 1;
    var offset = 0.0;
    for (
      var month = math.min(start, end);
      month < math.max(start, end);
      month++
    ) {
      offset += _monthExtent(
        DateTime(month ~/ 12, month % 12 + 1),
        local,
        viewport,
      );
    }
    if (end < start) offset = -offset;
    if (_publishedGridOffset == offset) return;
    _publishedGridOffset = offset;
    // The grid is laid out below the drawing overlay; publish after layout so
    // changing its paint offset never rebuilds a sibling during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _publishedGridOffset == offset) {
        widget.onGridOffsetChanged?.call(offset);
      }
    });
  }

  double get _motion =>
      (_closing
              // The controller runs backwards: easeIn produces an immediate departure
              // and a soft landing, without restarting slowly after the held pull.
              ? (_closeFrom != null
                    ? Curves.easeInCubic
                    : Curves.easeInOutCubic)
              : _dayMotionCurve)
          .transform(_opening.value);
  Offset get _effectiveDrag => _returning
      ? Offset.lerp(
          _returnFrom,
          Offset.zero,
          Curves.easeOutCubic.transform(_settle.value),
        )!
      : _dragOffset;
  double _pullProgress(Size viewport) =>
      (_effectiveDrag.dy / (viewport.height * .45)).clamp(0.0, 1.0);
  double _backgroundProgress(Size viewport) => _dragging || _returning
      ? 1 - .85 * _pullProgress(viewport)
      : _motion * (_closing ? _closeBackground : 1);

  CalendarDayTransition _transition(Size viewport) {
    if (_dragging || _returning) {
      final delta = _effectiveDrag;
      final progress = _pullProgress(viewport);
      final scale = 1 - .4 * progress;
      final rect = Rect.fromCenter(
        center:
            viewport.center(Offset.zero) +
            Offset(delta.dx * .75, delta.dy * .28),
        width: viewport.width * scale,
        height: viewport.height * scale,
      );
      return CalendarDayTransition(
        bounds: rect,
        viewport: viewport,
        opacity: 1,
        cornerRadius: 28 * math.min(1, progress * 3),
        pages: _visibleDays,
      );
    }
    final t = _motion;
    return CalendarDayTransition(
      bounds: Rect.lerp(
        _previewBounds(_selectedBounds!),
        _closeFrom?.bounds ?? (Offset.zero & viewport),
        t,
      )!,
      contentBounds: Rect.lerp(
        _previewBounds(_selectedBounds!),
        _closeFrom?.contentBounds ?? (Offset.zero & viewport),
        t,
      )!,
      viewport: viewport,
      opacity: _dayContentCurve.transform(_opening.value),
      pages: _visibleDays,
      cornerRadius: _closeFrom != null
          ? ui.lerpDouble(4, _closeFrom!.cornerRadius, t)!
          : 4 * (1 - t) + 22 * math.sin(math.pi * t),
    );
  }

  bool get _canPull =>
      !_closing &&
      !_switchingDay &&
      !_returning &&
      _selected != null &&
      _opening.status == AnimationStatus.completed &&
      !_keyboardAtDown;

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _pointerStart = _lastPointer = event.position;
    _keyboardAtDown = MediaQuery.viewInsetsOf(context).bottom > 0;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _lastPointer = event.position;
    _velocity?.addPosition(event.timeStamp, event.position);
    if (_dragging) _updatePull();
  }

  void _updatePull() {
    final offset = _lastPointer! - _dragStart!;
    _dragOffset = Offset(offset.dx, math.max(0, offset.dy));
    _pullChanged.value++;
    _publishDayTransition();
  }

  void _beginPull(double distance) {
    if (!_canPull || _pointer == null || distance <= 0) return;
    _dragStart = _lastPointer! - Offset(0, distance);
    setState(() => _dragging = true);
    FocusManager.instance.primaryFocus?.unfocus();
    _updatePull();
  }

  bool _scrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (!_dragging &&
        notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      _beginPull(-notification.overscroll);
    }
    return false;
  }

  void _pointerEnd(PointerEvent event, {bool cancelled = false}) {
    if (event.pointer != _pointer) return;
    final velocity = _velocity?.getVelocity().pixelsPerSecond ?? Offset.zero;
    _pointer = null;
    _velocity = null;
    if (!_dragging) return;
    final stage = _stage.currentContext!.findRenderObject()! as RenderBox;
    final distance = _dragOffset.dy;
    final dismiss =
        !cancelled &&
        distance > 48 &&
        (distance > math.min(180, stage.size.height * .2) ||
            velocity.dy > 850) &&
        velocity.dy > -250;
    if (dismiss) {
      _closeFrom = _transition(stage.size);
      _closeBackground = _backgroundProgress(stage.size);
      _dragging = false;
      _closeDay();
    } else {
      _restorePulledDay();
    }
  }

  Future<void> _restorePulledDay() async {
    setState(() {
      _returnFrom = _dragOffset;
      _dragging = false;
      _returning = true;
    });
    try {
      await _settle.forward(from: 0).orCancel;
      if (!mounted) return;
      setState(() {
        _returning = false;
        _dragOffset = Offset.zero;
      });
      _publishDayTransition();
    } on TickerCanceled {
      // The calendar may be unmounted during the return animation.
    }
  }

  Rect _previewBounds(Rect cell) => Rect.fromLTRB(
    cell.left + 2,
    cell.top + 30,
    cell.right - 2,
    cell.bottom - 2,
  );

  Widget _preview(
    DateTime date,
    MaterialLocalizations local,
    Map<String, CalendarPreviewDay> previews,
    Size viewport, {
    Key? key,
    bool showDrawings = true,
  }) {
    final day = IcareStore.dateKey(date);
    return CalendarDayPreview(
      key: key,
      day: previews[day] ?? const CalendarPreviewDay(),
      showDrawings: showDrawings,
      viewport: viewport,
      dateLabel: local.formatFullDate(date),
      todayHighlightSeed:
          day == IcareStore.dateKey(widget.now?.call() ?? DateTime.now())
          ? date.year * 10000 + date.month * 100 + date.day
          : null,
      scrollOffset: widget.dayScrollOffset?.call(day) ?? 0,
    );
  }

  void _publishDayTransition() {
    final stage = _stage.currentContext?.findRenderObject() as RenderBox?;
    widget.onDayTransitionChanged?.call(
      _selected != null && stage != null && stage.hasSize
          ? _transition(stage.size)
          : null,
    );
  }

  void _select(DateTime date, BuildContext cellContext) {
    FocusManager.instance.primaryFocus?.unfocus();
    widget.store.ensureAddRow(IcareStore.dateKey(date));
    final cell = cellContext.findRenderObject()! as RenderBox;
    final stage = _stage.currentContext!.findRenderObject()! as RenderBox;
    final bounds = cell.localToGlobal(Offset.zero, ancestor: stage) & cell.size;
    _prepareDays(date);
    _dayPages.dispose();
    _dayPages = _newDayPages(date);
    setState(() {
      _selected = date;
      _selectedBounds = bounds;
      _closeFrom = null;
      _closeBackground = 1;
      _dragOffset = Offset.zero;
    });
    widget.viewState?.rememberCalendarDay(IcareStore.dateKey(date));
    _publishDayTransition();
    widget.onDayChanged?.call(IcareStore.dateKey(date));
    _opening.forward(from: 0);
  }

  Future<void> _closeDay() async {
    if (_closing ||
        _switchingDay ||
        _dragging ||
        _returning ||
        _selected == null) {
      return;
    }
    _closing = true;
    _opening.reverseDuration = Duration(
      milliseconds: _closeFrom == null ? 460 : 360,
    );
    widget.viewState?.rememberCalendarDay(null);
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await _opening.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    setState(() {
      _selected = null;
      _closeFrom = null;
      _dragOffset = Offset.zero;
    });
    _publishDayTransition();
    widget.onDayChanged?.call(null);
    _closing = false;
  }

  void _pageChanged(int index) {
    final date = _dateAt(index);
    if (date == _selected) return;
    _prepareDays(date);
    setState(() => _selected = date);
    final key = IcareStore.dateKey(date);
    widget.viewState?.rememberCalendarDay(key);
    widget.onDayChanged?.call(key);
    _publishDayTransition();
  }

  bool _pageNotification(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      _switchingDay = true;
      FocusManager.instance.primaryFocus?.unfocus();
    } else if (notification is ScrollEndNotification) {
      _finishDaySwipe();
    }
    return false;
  }

  Future<void> _finishDaySwipe() async {
    await _locateSelectedCell();
    if (mounted) _switchingDay = false;
  }

  Widget _dayPager(MaterialLocalizations local) =>
      NotificationListener<ScrollNotification>(
        onNotification: _pageNotification,
        child: PageView.builder(
          key: const ValueKey('calendar-day-pager'),
          controller: _dayPages,
          itemCount: _dayCount,
          onPageChanged: _pageChanged,
          itemBuilder: (_, index) {
            final date = _dateAt(index);
            final key = IcareStore.dateKey(date);
            return KeyedSubtree(
              key: ValueKey(key),
              child: _dayPage(date, local),
            );
          },
        ),
      );

  Future<void> _locateSelectedCell() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _selected == null) return;
    final stage = _stage.currentContext!.findRenderObject()! as RenderBox;
    final top = MediaQuery.viewPaddingOf(context).top;
    if (_selectedCell.currentContext == null) {
      // Crossing into a month outside the sliver cache must still return to
      // that day's actual cell when the list is dismissed.
      final local = MaterialLocalizations.of(context);
      final start = _origin.year * 12 + _origin.month - 1;
      final end = _selected!.year * 12 + _selected!.month - 1;
      var offset = 0.0;
      for (
        var month = math.min(start, end);
        month < math.max(start, end);
        month++
      ) {
        offset += _monthExtent(
          DateTime(month ~/ 12, month % 12 + 1),
          local,
          stage.size,
        );
      }
      _scroll.jumpTo(end < start ? -offset : offset);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final cellContext = _selectedCell.currentContext;
    if (cellContext == null || !cellContext.mounted) return;
    final cell = cellContext.findRenderObject()! as RenderBox;
    var bounds = cell.localToGlobal(Offset.zero, ancestor: stage) & cell.size;
    final adjustment = bounds.top < top
        ? bounds.top - top
        : math.max(0.0, bounds.bottom - stage.size.height);
    if (adjustment != 0) {
      _scroll.jumpTo(_scroll.offset + adjustment);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      bounds = cell.localToGlobal(Offset.zero, ancestor: stage) & cell.size;
    }
    setState(() => _selectedBounds = bounds);
    _publishDayTransition();
  }

  @override
  void dispose() {
    _todayDirection.dispose();
    _pullChanged.dispose();
    _settle.dispose();
    _dayPages.dispose();
    _opening.dispose();
    _scroll.removeListener(_rememberViewport);
    if (widget.scrollController == null) _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final local = MaterialLocalizations.of(context);
    final top = MediaQuery.viewPaddingOf(context).top;
    return TodayTasks(
      now: widget.now,
      builder: (today) => CalendarPreviewDataBuilder(
        store: widget.store,
        builder: (context, previews) => ColoredBox(
          color: Colors.white,
          child: LayoutBuilder(
            builder: (context, bounds) {
              _publishGridOffset(local, bounds.biggest);
              _updateTodayAfterLayout(today);
              final originIndex = (_origin.year - 1) * 12 + _origin.month - 1;
              final calendar = CustomScrollView(
                key: const PageStorageKey('calendar-months'),
                controller: _scroll,
                center: _center,
                anchor: ((top + 20) / bounds.maxHeight).clamp(0.0, 1.0),
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, index) => _month(
                        DateTime(_origin.year, _origin.month - index - 1),
                        local,
                        today,
                        previews,
                        bounds.biggest,
                      ),
                      childCount: originIndex,
                    ),
                  ),
                  SliverList(
                    key: _center,
                    delegate: SliverChildBuilderDelegate(
                      (_, index) => _month(
                        DateTime(_origin.year, _origin.month + index),
                        local,
                        today,
                        previews,
                        bounds.biggest,
                      ),
                      childCount: 9999 * 12 - originIndex,
                    ),
                  ),
                ],
              );
              return Stack(
                key: _stage,
                fit: StackFit.expand,
                children: [
                  AnimatedBuilder(
                    animation: Listenable.merge([
                      _opening,
                      _settle,
                      _pullChanged,
                    ]),
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (_) {
                        _updateTodayAfterLayout(today);
                        return false;
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          calendar,
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: _scroll,
                                builder: (_, _) => CustomPaint(
                                  key: const ValueKey('calendar-grid-ink'),
                                  painter: CalendarInkPainter(
                                    previews['calendar']?.strokes ?? const [],
                                    (_publishedGridOffset ?? 0) +
                                        (_scroll.hasClients
                                            ? _scroll.offset
                                            : _scroll.initialScrollOffset),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    builder: (_, child) {
                      final t = _backgroundProgress(bounds.biggest);
                      return IgnorePointer(
                        ignoring: _selected != null,
                        child: ImageFiltered(
                          enabled: t > 0,
                          imageFilter: ui.ImageFilter.blur(
                            sigmaX: 6 * t,
                            sigmaY: 6 * t,
                          ),
                          child: Opacity(opacity: 1 - .45 * t, child: child),
                        ),
                      );
                    },
                  ),
                  if (_selected case final date?)
                    AnimatedBuilder(
                      animation: Listenable.merge([
                        _opening,
                        _settle,
                        _pullChanged,
                      ]),
                      child: _dayPager(local),
                      builder: (_, child) {
                        final t = _motion;
                        final frame = _transition(bounds.biggest);
                        final rect = frame.bounds;
                        final miniature = _previewBounds(_selectedBounds!);
                        // Follow size rather than animation time, including a
                        // held pull and its handoff into the closing animation.
                        final sizeProgress =
                            ((rect.width - miniature.width) /
                                    (bounds.maxWidth - miniature.width))
                                .clamp(0.0, 1.0);
                        final paperOpacity = Curves.easeOutCubic.transform(
                          sizeProgress,
                        );
                        return Positioned.fromRect(
                          rect: rect,
                          child: ClipRRect(
                            key: const ValueKey('calendar-expanding-cell'),
                            borderRadius: BorderRadius.circular(
                              frame.cornerRadius,
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(
                                  alpha: paperOpacity,
                                ),
                                border: Border.all(
                                  color: const Color(
                                    0xFFCECEC7,
                                  ).withValues(alpha: (1 - t) * paperOpacity),
                                  width: .65,
                                ),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Positioned.fromRect(
                                    rect: frame.contentBounds.shift(
                                      -rect.topLeft,
                                    ),
                                    child: Opacity(
                                      opacity: 1 - frame.opacity,
                                      child: _preview(
                                        date,
                                        local,
                                        previews,
                                        bounds.biggest,
                                        showDrawings: false,
                                      ),
                                    ),
                                  ),
                                  Positioned.fromRect(
                                    rect: frame.contentBounds.shift(
                                      -rect.topLeft,
                                    ),
                                    child: IgnorePointer(
                                      ignoring:
                                          _closing ||
                                          _returning ||
                                          _opening.status !=
                                              AnimationStatus.completed,
                                      child: OverflowBox(
                                        alignment: Alignment.topLeft,
                                        minWidth: bounds.maxWidth,
                                        maxWidth: bounds.maxWidth,
                                        minHeight: bounds.maxHeight,
                                        maxHeight: bounds.maxHeight,
                                        child: Transform.scale(
                                          key: const ValueKey(
                                            'calendar-day-content-transform',
                                          ),
                                          alignment: Alignment.topLeft,
                                          scaleX:
                                              frame.contentBounds.width /
                                              bounds.maxWidth,
                                          scaleY:
                                              frame.contentBounds.height /
                                              bounds.maxHeight,
                                          child: Opacity(
                                            opacity: frame.opacity,
                                            child: child,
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
                      },
                    ),
                  _todayButton(today),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _dayPage(DateTime date, MaterialLocalizations local) => Listener(
    onPointerDown: _pointerDown,
    onPointerMove: _pointerMove,
    onPointerUp: _pointerEnd,
    onPointerCancel: (event) => _pointerEnd(event, cancelled: true),
    child: NotificationListener<ScrollNotification>(
      onNotification: _scrollNotification,
      child: GestureDetector(
        key: const ValueKey('calendar-day-page'),
        behavior: HitTestBehavior.opaque,
        onTap: _closeDay,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragUpdate: (_) {
          if (!_dragging && _lastPointer != null && _pointerStart != null) {
            _beginPull((_lastPointer! - _pointerStart!).dy);
          }
        },
        child: widget.taskListBuilder(
          IcareStore.dateKey(date),
          SizedBox(
            height: dayHeadingExtent,
            child: Padding(
              padding: const EdgeInsets.only(left: 24, right: 24, bottom: 12),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Tooltip(
                  message: 'Back to calendar',
                  child: GestureDetector(
                    onTap: _closeDay,
                    behavior: HitTestBehavior.opaque,
                    child: Semantics(
                      button: true,
                      child: CustomPaint(
                        painter:
                            IcareStore.dateKey(date) ==
                                IcareStore.dateKey(
                                  widget.now?.call() ?? DateTime.now(),
                                )
                            ? TodayHighlightPainter(
                                date.year * 10000 + date.month * 100 + date.day,
                              )
                            : null,
                        child: Text(
                          local.formatFullDate(date),
                          key: const ValueKey('calendar-day-heading'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'Dekko',
                            fontSize: 14,
                            fontWeight: FontWeight.normal,
                            color: Color(0xFF90908A),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _month(
    DateTime month,
    MaterialLocalizations local,
    String today,
    Map<String, CalendarPreviewDay> previews,
    Size viewport,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.store.ensureRepeatingTasks(
        IcareStore.dateKey(month),
        IcareStore.dateKey(DateTime(month.year, month.month + 1, 0)),
      );
    });
    final offset = (month.weekday % 7 - local.firstDayOfWeekIndex + 7) % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final weeks = (offset + days + 6) ~/ 7;
    const insets = _monthInsets;
    return SizedBox(
      key: ValueKey('calendar-month-${month.year}-${month.month}'),
      height: _monthExtent(month, local, viewport),
      child: Padding(
        padding: insets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Text(
                local.formatMonthYear(month),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'CupertinoSystemText',
                  fontFamilyFallback: [],
                  fontSize: 24,
                  fontWeight: FontWeight.w400,
                  letterSpacing: -.3,
                  color: Color(0xFF62625D),
                ),
              ),
            ),
            SizedBox(
              height: 27,
              child: Row(
                children: [
                  for (var weekday = 0; weekday < 7; weekday++)
                    Expanded(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: 30,
                          child: Text(
                            local.narrowWeekdays[(local.firstDayOfWeekIndex +
                                    weekday) %
                                7],
                            key: ValueKey('calendar-weekday-$weekday'),
                            maxLines: 1,
                            softWrap: false,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: 'CupertinoSystemText',
                              fontFamilyFallback: [],
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF969691),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  for (var week = 0; week < weeks; week++)
                    Expanded(
                      child: Row(
                        children: [
                          for (var weekday = 0; weekday < 7; weekday++)
                            Expanded(
                              child: _dayCell(
                                month,
                                week * 7 + weekday - offset + 1,
                                days,
                                local,
                                today,
                                previews,
                                viewport,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dayCell(
    DateTime month,
    int day,
    int days,
    MaterialLocalizations local,
    String today,
    Map<String, CalendarPreviewDay> previews,
    Size viewport,
  ) {
    if (day < 1 || day > days) return const SizedBox.expand();
    final date = DateTime(month.year, month.month, day);
    final key = IcareStore.dateKey(date);
    final isToday = key == today;
    final hasTasks = previews[key]?.hasTasks ?? false;
    return Semantics(
      key: isToday ? _todayCell : null,
      label:
          '${local.formatFullDate(date)}${isToday ? ', today' : ''}${hasTasks ? ', has tasks' : ''}',
      button: true,
      excludeSemantics: true,
      child: Builder(
        key: date == _selected ? _selectedCell : null,
        builder: (cellContext) => GestureDetector(
          key: ValueKey('calendar-day-$key'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _select(date, cellContext),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: .65,
                child: ColoredBox(color: Color(0xFFCECEC7)),
              ),
              Positioned.fill(
                left: 2,
                top: 30,
                right: 2,
                bottom: 2,
                child: Opacity(
                  // The moving card owns this miniature until it lands.
                  opacity: date == _selected ? 0 : 1,
                  child: _preview(
                    date,
                    local,
                    previews,
                    viewport,
                    key: ValueKey('calendar-preview-$key'),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 5,
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CustomPaint(
                      painter: isToday ? _TodayRingPainter(key, _red) : null,
                      child: Center(
                        child: Text(
                          '$day',
                          style: const TextStyle(
                            fontFamily: 'CupertinoSystemText',
                            fontFamilyFallback: [],
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                            color: Color(0xFF343430),
                          ),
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
}

/// Date-seeded pen wobble: stable through rebuilds, different each local day.
class _TodayRingPainter extends CustomPainter {
  const _TodayRingPainter(this.date, this.color);
  final String date;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(int.parse(date.replaceAll('-', '')));
    final radiusX = size.width / 2 - 1.4 + (random.nextDouble() - .5);
    final radiusY = size.height / 2 - 1.4 + (random.nextDouble() - .5);
    final rotation = (random.nextDouble() - .5) * .2;
    final points = List.generate(12, (i) {
      final angle = 2 * math.pi * i / 12 + rotation;
      final wobble = (random.nextDouble() - .5) * 1.2;
      return Offset(
        size.width / 2 + (radiusX + wobble) * math.cos(angle),
        size.height / 2 + (radiusY + wobble) * math.sin(angle),
      );
    });
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length; i++) {
      final before = points[(i + 11) % 12];
      final start = points[i];
      final end = points[(i + 1) % 12];
      final after = points[(i + 2) % 12];
      final c1 = start + (end - before) / 6;
      final c2 = end - (after - start) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
    }
    canvas.drawPath(
      path..close(),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TodayRingPainter oldDelegate) =>
      date != oldDelegate.date || color != oldDelegate.color;
}
