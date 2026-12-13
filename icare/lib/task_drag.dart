import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;

/// Publish the dragged task ID and X/Y in list coordinates once per frame.
/// Flutter keeps ownership of the gesture and the final saved order.
class TaskDragPublisher extends StatefulWidget {
  const TaskDragPublisher({
    super.key,
    required this.store,
    required this.scrollController,
    required this.builder,
  });
  final IcareStore store;
  final ScrollController scrollController;
  final Widget Function(TaskDragController) builder;
  @override
  State<TaskDragPublisher> createState() => _TaskDragPublisherState();
}

class _TaskDragPublisherState extends State<TaskDragPublisher>
    with WidgetsBindingObserver {
  late final controller = TaskDragController(
    widget.store,
    widget.scrollController,
  );
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) controller.finish();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(controller);
}

class TaskDragController {
  TaskDragController(this.store, this.scrollController);
  final IcareStore store;
  final ScrollController scrollController;
  Timer? _heartbeat;
  final _rows = <_TaskDragRowState>{};
  int? _dragged;
  Offset _origin = Offset.zero;
  Offset _contentOrigin = Offset.zero;
  double _scrollStart = 0, _rootScale = 1;
  String? _lastGeometry, _lastWire;
  int _lastSent = 0;
  bool _disposed = false;
  int _generation = 0;
  double get _scroll =>
      scrollController.hasClients ? scrollController.offset : 0;

  void begin(int id) {
    finish();
    _generation++;
    if (store.read(id, 'inMainList') != true) return;
    final row = _rows
        .where((r) => r.widget.taskId == id && !r._proxy)
        .firstOrNull;
    final box = row?._box;
    if (box == null) return;
    _dragged = id;
    _origin = box.localToGlobal(Offset.zero);
    final scrollable = Scrollable.of(row!.context);
    _contentOrigin =
        box.localToGlobal(
          Offset.zero,
          ancestor: scrollable.context.findRenderObject(),
        ) +
        Offset(0, _scroll);
    _rootScale = (box.localToGlobal(const Offset(1, 0)) - _origin).distance;
    _scrollStart = _scroll;
    _lastGeometry = null;
    _captureNextFrame(_generation);
    _heartbeat = Timer.periodic(const Duration(seconds: 1), (_) {
      SchedulerBinding.instance.scheduleFrame();
    });
  }

  void _captureNextFrame(int generation) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || _dragged == null || generation != _generation) return;
      _publish();
      // Observe app/gesture frames without creating a second frame clock.
      _captureNextFrame(generation);
    });
  }

  void _publish() {
    if (_dragged == null) return;
    final proxy = _rows
        .where((row) => row._proxy && row.widget.taskId == _dragged)
        .firstOrNull
        ?._box;
    if (proxy == null) return;
    final position =
        _contentOrigin +
        (proxy.localToGlobal(Offset.zero) - _origin) / _rootScale +
        Offset(0, _scroll - _scrollStart);
    double rounded(double n) => (n * 1000).round() / 1000;
    final x = rounded(position.dx), y = rounded(position.dy);
    final geometry = '$x,$y';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (geometry == _lastGeometry && now - _lastSent < 1000) return;
    _lastGeometry = geometry;
    _lastSent = now;
    _lastWire = jsonEncode({'task': _dragged, 'x': x, 'y': y, 'time': now});
    store.set(0, 'taskDrag', _lastWire!);
  }

  void finish() {
    if (_disposed) return;
    _heartbeat?.cancel();
    _dragged = null;
    // Another list may have started a new drag before this one's teardown.
    if (_lastWire != null && store.read(0, 'taskDrag') == _lastWire) {
      store.set(0, 'taskDrag', '');
    }
    _lastWire = null;
  }

  void dispose() {
    finish();
    _disposed = true;
  }
}

/// The same child is mounted in Flutter's proxy overlay while dragging.
class TaskDragProxy extends StatefulWidget {
  const TaskDragProxy({
    super.key,
    required this.controller,
    required this.child,
  });
  final TaskDragController controller;
  final Widget child;
  @override
  State<TaskDragProxy> createState() => _TaskDragProxyState();
}

class _TaskDragProxyState extends State<TaskDragProxy> {
  late final int _generation;
  @override
  void initState() {
    super.initState();
    _generation = widget.controller._generation;
  }

  @override
  void dispose() {
    // Includes cancellation and a drop back at the original index, for which
    // Flutter does not call onReorder. Wait until its original row is restored.
    final controller = widget.controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (controller._generation == _generation) controller.finish();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ProxyMarker(child: widget.child);
}

class _ProxyMarker extends InheritedWidget {
  const _ProxyMarker({required super.child});
  @override
  bool updateShouldNotify(_ProxyMarker oldWidget) => false;
}

class TaskDragRow extends StatefulWidget {
  const TaskDragRow({
    super.key,
    required this.controller,
    required this.taskId,
    required this.child,
  });
  final TaskDragController controller;
  final int taskId;
  final Widget child;
  @override
  State<TaskDragRow> createState() => _TaskDragRowState();
}

class _TaskDragRowState extends State<TaskDragRow> {
  final _key = GlobalKey();
  bool _proxy = false;
  RenderBox? get _box {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.attached && box.hasSize ? box : null;
  }

  @override
  void initState() {
    super.initState();
    widget.controller._rows.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _proxy = context.dependOnInheritedWidgetOfExactType<_ProxyMarker>() != null;
  }

  @override
  void dispose() {
    widget.controller._rows.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox(key: _key, child: widget.child);
}

/// One query for the live drag. Task text and hearts keep their own queries.
class FriendTaskDrag extends StatelessWidget {
  const FriendTaskDrag({
    super.key,
    required this.store,
    required this.scrollController,
    required this.dragBuilder,
    required this.child,
  });
  final IcareStore store;
  final ScrollController scrollController;
  final Widget Function(int) dragBuilder;
  final Widget child;
  @override
  Widget build(BuildContext context) => df.widget(
    store,
    [
      [0, Attribute.taskDrag, const QueryVariable(0)],
    ],
    (rows) => _FriendDragSurface(
      wire: rows.isEmpty
          ? null
          : df.field(rows.first, Attribute.taskDrag) as String?,
      scrollController: scrollController,
      dragBuilder: dragBuilder,
      child: child,
    ),
  );
}

class _FriendDragSurface extends StatefulWidget {
  const _FriendDragSurface({
    required this.wire,
    required this.scrollController,
    required this.dragBuilder,
    required this.child,
  });
  final String? wire;
  final ScrollController scrollController;
  final Widget Function(int) dragBuilder;
  final Widget child;
  @override
  State<_FriendDragSurface> createState() => _FriendDragSurfaceState();
}

class _FriendDragSurfaceState extends State<_FriendDragSurface> {
  int? _task;
  int? _floatingTask;
  Offset _position = Offset.zero;
  Timer? _expiry;
  void _read() {
    _expiry?.cancel();
    _task = null;
    try {
      final wire = jsonDecode(widget.wire ?? '') as Map<String, dynamic>;
      final age = DateTime.now().millisecondsSinceEpoch - (wire['time'] as num);
      final x = (wire['x'] as num).toDouble(),
          y = (wire['y'] as num).toDouble();
      if (age.abs() < 5000 && x.isFinite && y.isFinite) {
        _task = wire['task'] as int;
        _floatingTask = _task;
        _position = Offset(x, y);
        // An interrupted connection must not leave a task floating forever.
        _expiry = Timer(const Duration(seconds: 5), () => setState(_end));
      }
    } catch (_) {
      // No active drag: show the normal, durable task order.
    }
    if (_task == null) _end();
  }

  void _end() {
    _task = null;
    if (_floatingTask == null) return;
    _expiry?.cancel();
    // The reorder widget reports the restored row after layout. This is only
    // a fallback if that row was deleted or is outside the viewer's viewport.
    _expiry = Timer(
      const Duration(milliseconds: 100),
      () => setState(() => _floatingTask = null),
    );
  }

  void _settle(int task, Offset position) {
    if (_task != null || _floatingTask != task) return;
    setState(() => _position = position);
    _expiry?.cancel();
    _expiry = Timer(
      const Duration(milliseconds: 90),
      () => setState(() => _floatingTask = null),
    );
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_FriendDragSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.wire != oldWidget.wire) _read();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _FriendDragScope(
    task: _task,
    hiddenTask: _floatingTask,
    position: _position,
    onSettled: _settle,
    child: Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        widget.child,
        if (_floatingTask case final int id)
          AnimatedBuilder(
            animation: widget.scrollController,
            child: IgnorePointer(
              child: TweenAnimationBuilder<Offset>(
                key: ValueKey(id),
                tween: Tween(begin: _position, end: _position),
                duration: const Duration(milliseconds: 70),
                curve: Curves.linear,
                child: widget.dragBuilder(id),
                builder: (context, position, child) => Transform.translate(
                  key: const ValueKey('friend-task-drag-proxy'),
                  offset: position,
                  child: child,
                ),
              ),
            ),
            // Keep the viewer's scrolling independent of the sender's finger.
            builder: (context, child) => Positioned(
              left: 0,
              right: 0,
              top: -(widget.scrollController.hasClients
                  ? widget.scrollController.offset
                  : 0.0),
              child: child!,
            ),
          ),
      ],
    ),
  );
}

class _FriendDragScope extends InheritedWidget {
  const _FriendDragScope({
    required this.task,
    required this.hiddenTask,
    required this.position,
    required this.onSettled,
    required super.child,
  });
  final int? task;
  final int? hiddenTask;
  final Offset position;
  final void Function(int, Offset) onSettled;
  @override
  bool updateShouldNotify(_FriendDragScope oldWidget) =>
      task != oldWidget.task ||
      hiddenTask != oldWidget.hiddenTask ||
      position != oldWidget.position;
}

/// Replay coordinates through Flutter's actual reorder logic. There are no
/// local drag handles and onReorder never writes: only the author saves ranks.
class FriendTaskReorderableList extends StatefulWidget {
  const FriendTaskReorderableList({
    super.key,
    required this.taskIds,
    required this.itemBuilder,
    required this.scrollController,
  });
  final Iterable<dynamic> taskIds;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController scrollController;
  @override
  State<FriendTaskReorderableList> createState() =>
      _FriendTaskReorderableListState();
}

class _FriendTaskReorderableListState extends State<FriendTaskReorderableList> {
  final _list = GlobalKey<SliverReorderableListState>();
  final _rows = <int, GlobalKey>{};
  _FriendDragScope? _remote;
  _ReplayDragRecognizer? _recognizer;
  int? _active;
  int? _settling;
  Offset _last = Offset.zero;
  bool _queued = false;
  @override
  void initState() {
    super.initState();
    widget.scrollController.addListener(_schedule);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _remote = context.dependOnInheritedWidgetOfExactType<_FriendDragScope>();
    // Remove the temporary gap before the authoritative new order lays out.
    if (_active != null && _active != _remote?.task) _stopReplay();
    _schedule();
  }

  @override
  void didUpdateWidget(FriendTaskReorderableList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  void _schedule() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _replay();
    });
  }

  void _replay() {
    final task = _remote?.task;
    if (_active != null && _active != task) _stopReplay();
    if (!widget.scrollController.hasClients) return;
    if (task == null) {
      final settled = _settling;
      _settling = null;
      final row =
          _rows[settled]?.currentContext?.findRenderObject() as RenderBox?;
      if (settled != null && row != null && row.hasSize && row.attached) {
        _remote?.onSettled(
          settled,
          row.localToGlobal(
                Offset.zero,
                ancestor: Scrollable.of(context).context.findRenderObject(),
              ) +
              Offset(0, widget.scrollController.offset),
        );
      }
      return;
    }
    final index = widget.taskIds.toList().indexOf(task);
    if (index < 0) return;
    if (_active == null) {
      final row = _rows[task]?.currentContext?.findRenderObject() as RenderBox?;
      if (row == null || !row.hasSize || !row.attached) return;
      _last = row.localToGlobal(Offset.zero);
      final recognizer = _ReplayDragRecognizer(debugOwner: this);
      _list.currentState!.startItemDragReorder(
        index: index,
        event: PointerDownEvent(position: _last),
        recognizer: recognizer,
      );
      _recognizer = recognizer;
      _active = task;
    }
    final viewport =
        Scrollable.of(context).context.findRenderObject()! as RenderBox;
    final target = viewport.localToGlobal(
      _remote!.position - Offset(0, widget.scrollController.offset),
    );
    _recognizer?.drag?.update(
      DragUpdateDetails(delta: target - _last, globalPosition: target),
    );
    _last = target;
  }

  void _stopReplay() {
    _settling = _active;
    _list.currentState?.cancelReorder();
    _active = null;
    _recognizer = null;
  }

  @override
  void dispose() {
    widget.scrollController.removeListener(_schedule);
    // The SliverReorderableList owns and disposes the recognizer.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ids = widget.taskIds.cast<int>().toList();
    return SliverReorderableList(
      key: _list,
      itemCount: ids.length,
      autoScrollerVelocityScalar: 0,
      onReorder: (_, _) {},
      // The floating copy is painted inside the author's scaled coordinate
      // space by FriendTaskDrag, including its unrestricted X movement.
      proxyDecorator: (_, _, _) => const SizedBox.shrink(),
      itemBuilder: (context, index) => KeyedSubtree(
        key: _rows.putIfAbsent(ids[index], GlobalKey.new),
        child: widget.itemBuilder(context, index),
      ),
    );
  }
}

/// Use Flutter's public drag callback without injecting device pointer events
/// or entering the local viewer's gesture arena.
class _ReplayDragRecognizer extends ImmediateMultiDragGestureRecognizer {
  _ReplayDragRecognizer({super.debugOwner});
  Drag? drag;
  @override
  void addAllowedPointer(PointerDownEvent event) =>
      drag = onStart?.call(event.position);
  @override
  void dispose() {
    drag = null;
    super.dispose();
  }
}

/// Keep the original slot while the lifted task paints above the scroll view,
/// including when that slot is offscreen on a smaller phone.
class FriendTaskDragRow extends StatelessWidget {
  const FriendTaskDragRow({
    super.key,
    required this.taskId,
    required this.child,
  });
  final int taskId;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final dragging =
        context
            .dependOnInheritedWidgetOfExactType<_FriendDragScope>()
            ?.hiddenTask ==
        taskId;
    return IgnorePointer(
      ignoring: dragging,
      child: Opacity(opacity: dragging ? 0 : 1, child: child),
    );
  }
}
