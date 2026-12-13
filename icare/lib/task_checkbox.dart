import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'instrument_picker.dart' show instrumentColor;

const taskTextGap = 12.0;

const legacyCheckmarkColor = Color(0xFFD63832);
Color taskCheckmarkColor(Object? value) =>
    value is String ? instrumentColor(value) : legacyCheckmarkColor;

const _checkboxScale = 1.2;
Path _checkmarkPath() => Path()
  ..moveTo(8.1, 12.9)
  ..quadraticBezierTo(10.1, 14.5, 11.7, 16.6)
  ..quadraticBezierTo(15.0, 11.8, 18.5, 8.7);

// Each arrow follows one half of the upright frame. The moving tip uses the
// path tangent, so it turns the corner rather than spinning the whole icon.
final _repeatTracks = [
  Path()
    ..moveTo(5.452, 5.652)
    ..quadraticBezierTo(6.7, 4.3, 9.3, 4.3)
    ..lineTo(16.7, 4.3)
    ..quadraticBezierTo(21.7, 4.3, 21.7, 9.3)
    ..lineTo(21.7, 18.2),
  Path()
    ..moveTo(20.548, 20.348)
    ..quadraticBezierTo(19.3, 21.7, 16.7, 21.7)
    ..lineTo(9.3, 21.7)
    ..quadraticBezierTo(4.3, 21.7, 4.3, 16.7)
    ..lineTo(4.3, 7.8),
].map((path) => path.computeMetrics().single).toList(growable: false);

/// The weekday gesture previews the shape before committing its schedule.
/// Null uses the stored state; cancelled gestures return to it automatically.
class TaskRepeatPreview extends InheritedWidget {
  const TaskRepeatPreview({
    super.key,
    required this.repeating,
    required super.child,
  });
  final bool? repeating;
  static bool? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TaskRepeatPreview>()
      ?.repeating;
  @override
  bool updateShouldNotify(TaskRepeatPreview oldWidget) =>
      repeating != oldWidget.repeating;
}

/// A crisp paper square with a restrained inset edge.
class TaskCheckbox extends StatelessWidget {
  const TaskCheckbox({
    super.key,
    this.checked = false,
    this.placeholder = false,
    this.repeating = false,
    this.filled = true,
    this.checkmarkColor = legacyCheckmarkColor,
  });

  final bool checked;
  final bool placeholder;
  final bool repeating;
  final bool filled;
  final Color checkmarkColor;

  @override
  Widget build(BuildContext context) {
    final repeating = TaskRepeatPreview.of(context) ?? this.repeating;
    return Semantics(
      checked: placeholder ? null : checked,
      label: repeating ? 'Repeating task' : null,
      child: SizedBox.square(
        dimension: 26,
        child: TweenAnimationBuilder<double>(
          // Existing repeating tasks mount in their settled shape. Only a change
          // of repeat status runs the transition; weekday edits don't restart it.
          tween: Tween(begin: repeating ? 1 : 0, end: repeating ? 1 : 0),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 360),
          curve: Curves.easeInOutCubic,
          builder: (context, repeatProgress, child) =>
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: checked ? 1 : 0),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                builder: (context, progress, child) => CustomPaint(
                  painter: TaskCheckboxPainter(
                    progress,
                    repeating: repeating,
                    repeatProgress: repeatProgress,
                    filled: filled,
                    checkmarkColor: checkmarkColor,
                  ),
                ),
              ),
        ),
      ),
    );
  }
}

class TaskCheckboxPainter extends CustomPainter {
  const TaskCheckboxPainter(
    this.progress, {
    this.repeating = false,
    this.filled = true,
    this.checkmarkColor = legacyCheckmarkColor,
    this.outlineColor = const Color(0xFF92968E),
    this.repeatProgress,
  });
  final double progress;

  /// Null keeps directly painted calendar miniatures in their settled shape.
  final double? repeatProgress;
  final bool repeating;
  final bool filled;
  final Color checkmarkColor;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Enlarge the drawing inside the existing slot to preserve row alignment.
    const scale = _checkboxScale;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale * size.width / 26);
    canvas.translate(-13, -13);
    const bounds = Rect.fromLTRB(4.3, 4.3, 21.7, 21.7);
    final morph = (repeatProgress ?? (repeating ? 1.0 : 0.0)).clamp(0.0, 1.0);
    if (morph < 1) {
      final frame = RRect.fromRectAndRadius(
        bounds,
        Radius.circular(.55 + 4.45 * morph),
      );
      final frameOpacity =
          1 - Curves.easeOut.transform((morph / .7).clamp(0.0, 1.0));
      Color fade(Color color, double opacity) =>
          color.withValues(alpha: color.a * opacity);
      if (filled) {
        canvas.drawRRect(
          frame,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                fade(Color.lerp(outlineColor, Colors.white, .88)!, 1 - morph),
                fade(const Color(0xFFFEFDF9), 1 - morph),
                fade(Colors.white, 1 - morph),
              ],
              stops: const [0, .2, 1],
            ).createShader(bounds),
        );
      }
      canvas.drawRRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 / scale
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              fade(outlineColor, frameOpacity),
              fade(Color.lerp(outlineColor, Colors.white, .36)!, frameOpacity),
            ],
          ).createShader(bounds),
      );
    }
    if (morph > 0) {
      final repeatScale = 1 + .07 * morph;
      canvas.save();
      canvas.translate(13, 13);
      canvas.scale(repeatScale);
      canvas.translate(-13, -13);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 / (scale * repeatScale)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Color.lerp(
          outlineColor,
          Colors.white,
          .16,
        )!.withValues(alpha: (morph / .25).clamp(0.0, 1.0));
      final headSize =
          2.9 * Curves.easeOut.transform((morph / .5).clamp(0.0, 1.0));
      for (final track in _repeatTracks) {
        final length = track.length * morph;
        canvas.drawPath(track.extractPath(0, length), paint);
        final tip = track.getTangentForOffset(length)!;
        final back = tip.position - tip.vector * headSize;
        final side = Offset(-tip.vector.dy, tip.vector.dx) * headSize;
        canvas.drawPath(
          Path()
            ..moveTo((back + side).dx, (back + side).dy)
            ..lineTo(tip.position.dx, tip.position.dy)
            ..lineTo((back - side).dx, (back - side).dy),
          paint,
        );
      }
      canvas.restore();
    }
    if (progress == 0) {
      canvas.restore();
      return;
    }
    // Both checkbox styles use exactly the same tick geometry and stroke.
    final tick = _checkmarkPath();
    final metric = tick.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * progress),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 1.65 / scale
        ..color = checkmarkColor,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(TaskCheckboxPainter oldDelegate) =>
      progress != oldDelegate.progress ||
      repeating != oldDelegate.repeating ||
      repeatProgress != oldDelegate.repeatProgress ||
      filled != oldDelegate.filled ||
      outlineColor != oldDelegate.outlineColor ||
      checkmarkColor != oldDelegate.checkmarkColor;
}

/// Keep repeat metadata live without rebuilding the row's editable text.
class StoredTaskCheckbox extends StatelessWidget {
  const StoredTaskCheckbox({
    super.key,
    required this.store,
    required this.taskId,
    this.checked = false,
    this.eraseContext,
    this.filled = true,
  });
  final IcareStore store;
  final int taskId;
  final bool checked;
  final bool filled;
  final String? eraseContext;

  @override
  Widget build(BuildContext context) => df.widget(
    store,
    store.taskCheckColorsQuery(taskId),
    (colors) => _withColor(
      taskCheckmarkColor(colors.isEmpty ? null : colors.first[Attribute.color]),
    ),
  );

  Widget _withColor(Color color) =>
      df.widget(store, store.taskRepeatLinksQuery(taskId), (links) {
        // Keep the same subtree when a task first gains a series, so the
        // checkbox's animation survives the query change. A task without a
        // series has no repeatWeekdays fact and therefore returns no rows.
        final series = links.isEmpty
            ? taskId
            : links.first[Attribute.repeatSeries] as int;
        return df.widget(
          store,
          [
            [series, Attribute.repeatWeekdays, const QueryVariable(0)],
          ],
          (rows) => _checkbox(
            color,
            rows.isNotEmpty && rows.first[Attribute.repeatWeekdays] != 0,
          ),
        );
      });
  Widget _checkbox(Color color, bool repeating) {
    final child = TaskCheckbox(
      checked: checked,
      filled: filled,
      repeating: repeating,
      checkmarkColor: color,
    );
    return eraseContext == null
        ? child
        : _CheckmarkTarget(
            store: store,
            taskId: taskId,
            contextName: eraseContext!,
            child: child,
          );
  }
}

// Only editable list checkboxes register. Calendar miniatures and friends' rows
// remain read-only. Geometry comes from the rendered checkbox, never row indexes.
final _checkmarkTargets = <_RenderCheckmarkTarget>{};
final _checkmarkSamples = (() {
  final metric = _checkmarkPath().computeMetrics().first;
  return List<Offset>.generate(
    17,
    (i) => metric.getTangentForOffset(metric.length * i / 16)!.position,
  );
})();

int eraseTaskCheckmarks(
  IcareStore store,
  String contextName,
  Offset position, {
  Offset? previous,
  double radius = 18,
}) {
  final from = previous ?? position;
  final delta = position - from;
  final length = delta.distanceSquared;
  final hits = <int>{};
  for (final target in _checkmarkTargets.toList()) {
    if (!target.attached ||
        !target.hasSize ||
        !identical(target.store, store) ||
        target.contextName != contextName ||
        store.read(target.taskId, 'done') != true) {
      continue;
    }
    for (final sample in _checkmarkSamples) {
      final local =
          target.size.center(Offset.zero) +
          (sample - const Offset(13, 13)) *
              (_checkboxScale * target.size.width / 26);
      final point = target.localToGlobal(local);
      final relative = point - from;
      final t = length == 0
          ? 0.0
          : ((relative.dx * delta.dx + relative.dy * delta.dy) / length).clamp(
              0.0,
              1.0,
            );
      if ((point - (from + delta * t)).distanceSquared <= radius * radius &&
          target.visibleAt(point)) {
        hits.add(target.taskId);
        break;
      }
    }
  }
  store.uncompleteTasks(hits);
  return hits.length;
}

class _CheckmarkTarget extends SingleChildRenderObjectWidget {
  const _CheckmarkTarget({
    required this.store,
    required this.taskId,
    required this.contextName,
    required super.child,
  });
  final IcareStore store;
  final int taskId;
  final String contextName;
  @override
  _RenderCheckmarkTarget createRenderObject(BuildContext context) =>
      _RenderCheckmarkTarget(store, taskId, contextName);
  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCheckmarkTarget renderObject,
  ) {
    renderObject
      ..store = store
      ..taskId = taskId
      ..contextName = contextName;
  }
}

class _RenderCheckmarkTarget extends RenderProxyBox {
  _RenderCheckmarkTarget(this.store, this.taskId, this.contextName);
  IcareStore store;
  int taskId;
  String contextName;
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _checkmarkTargets.add(this);
  }

  @override
  void detach() {
    _checkmarkTargets.remove(this);
    super.detach();
  }

  bool visibleAt(Offset point) {
    RenderObject child = this;
    for (RenderObject? node = parent; node != null; node = node.parent) {
      if (node is RenderOffstage && node.offstage ||
          node is RenderSliverOffstage && node.offstage ||
          node is RenderOpacity && node.opacity <= .01 ||
          node is RenderAnimatedOpacity && node.opacity.value <= .01) {
        return false;
      }
      final clip = node.describeApproximatePaintClip(child);
      if (clip != null) {
        final inverse = node.getTransformTo(null);
        if (inverse.invert() == 0 ||
            !clip.contains(MatrixUtils.transformPoint(inverse, point))) {
          return false;
        }
      }
      child = node;
    }
    return true;
  }
}
