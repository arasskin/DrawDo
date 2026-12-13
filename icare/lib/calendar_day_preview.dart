import 'dart:math' as math;
import 'instrument_picker.dart' show instrumentColor, instrumentOpacity;
import 'drawing_cache.dart';
import 'drawing_text.dart';
import 'package:flutter/material.dart';
import 'package:native_datafriend/icare_store.dart';
import 'datafriend_widgets.dart' as df;
import 'task_checkbox.dart';

class CalendarPreviewTask {
  const CalendarPreviewTask(
    this.title,
    this.checked,
    this.isAddRow, {
    this.repeating = false,
    this.checkmarkColor = legacyCheckmarkColor,
  });
  final String title;
  final Color checkmarkColor;
  final bool checked, isAddRow, repeating;
}

class CalendarPreviewStroke {
  CalendarPreviewStroke(this.instrument, List<double> points)
    : geometry = StrokeGeometry(List.unmodifiable(points));
  CalendarPreviewStroke.cached(this.instrument, this.geometry);
  final String instrument;
  final StrokeGeometry geometry;
  List<double> get points => geometry.points;
}

class CalendarPreviewDay {
  const CalendarPreviewDay({this.tasks = const [], this.strokes = const []});
  final List<CalendarPreviewTask> tasks;
  final List<CalendarPreviewStroke> strokes;
  bool get hasTasks => tasks.any((task) => !task.isAddRow);
}

/// Six native subscriptions for the calendar, rather than editable lists or
/// per-cell subscriptions. Building empty dates never creates database rows.
class CalendarPreviewDataBuilder extends StatefulWidget {
  const CalendarPreviewDataBuilder({
    super.key,
    required this.store,
    required this.builder,
  });
  final IcareStore store;
  final Widget Function(BuildContext, Map<String, CalendarPreviewDay>) builder;
  @override
  State<CalendarPreviewDataBuilder> createState() =>
      _CalendarPreviewDataBuilderState();
}

class _CalendarPreviewDataBuilderState
    extends State<CalendarPreviewDataBuilder> {
  late final _ink = StrokeCache(owner: widget.store);
  IcareStore get store => widget.store;
  Widget Function(BuildContext, Map<String, CalendarPreviewDay>) get builder =>
      widget.builder;
  @override
  Widget build(BuildContext context) => df.widget(
    store,
    store.taskCheckColorsQuery(),
    (rows) => _withColors(context, {
      for (final row in rows) row.id: taskCheckmarkColor(row[Attribute.color]),
    }),
  );

  Widget _withColors(BuildContext context, Map<int, Color> colors) =>
      df.widget(store, store.repeatSchedulesQuery(), (schedules) {
        final active = {
          for (final row in schedules)
            if (row[Attribute.repeatWeekdays] != 0) row.id,
        };
        return df.widget(
          store,
          store.taskRepeatLinksQuery(),
          (links) => _buildDays(context, {
            for (final row in links)
              if (active.contains(row[Attribute.repeatSeries])) row.id,
          }, colors),
        );
      });

  Widget _buildDays(
    BuildContext context,
    Set<int> repeating,
    Map<int, Color> colors,
  ) => withStrokeStyles(
    store,
    _ink,
    () => df.widget(
      store,
      [
        [const QueryVariable(0), Attribute.kind, 'task', false],
        for (final (index, attribute) in [
          Attribute.scheduledDate,
          Attribute.title,
          Attribute.done,
          Attribute.group,
          Attribute.order,
        ].indexed)
          [const QueryVariable(0), attribute, QueryVariable(index + 1)],
      ],
      (tasks) => df.widget(
        store,
        store.strokesQuery(),
        (heads) => df.widget(
          store,
          [
            [const QueryVariable(0), Attribute.kind, 'stroke-part', false],
            [const QueryVariable(0), Attribute.parent, const QueryVariable(1)],
            [const QueryVariable(0), Attribute.part, const QueryVariable(2)],
            [const QueryVariable(0), Attribute.points, const QueryVariable(3)],
          ],
          (parts) {
            final byDate = <String, List<CalendarPreviewTask>>{};
            for (final row in tasks) {
              final date = row[Attribute.scheduledDate] as String;
              byDate
                  .putIfAbsent(date, () => [])
                  .add(
                    CalendarPreviewTask(
                      row[Attribute.title] as String,
                      row[Attribute.done] == true,
                      row[Attribute.group] == 'add',
                      repeating: repeating.contains(row.id),
                      checkmarkColor: colors[row.id] ?? legacyCheckmarkColor,
                    ),
                  );
            }
            _ink.sync(parts);
            final dayHeads = {
              for (final head in heads)
                if (head[Attribute.page] == 'calendar' ||
                    (head[Attribute.page] as String).startsWith('calendar/'))
                  head.id: head,
            };
            final ink = <String, List<CalendarPreviewStroke>>{};
            for (final head in dayHeads.values) {
              final page = head[Attribute.page] as String;
              final date = page == 'calendar'
                  ? page
                  : page.substring('calendar/'.length);
              ink
                  .putIfAbsent(date, () => [])
                  .add(
                    CalendarPreviewStroke.cached(
                      head[Attribute.color] as String,
                      _ink.geometry(head.id),
                    ),
                  );
            }
            return builder(context, {
              for (final date in {...byDate.keys, ...ink.keys})
                date: CalendarPreviewDay(
                  tasks: byDate[date] ?? const [],
                  strokes: ink[date] ?? const [],
                ),
            });
          },
          orderBy: Attribute.part,
        ),
      ),
      orderBy: Attribute.order,
    ),
  );
}

/// A non-interactive rendering of the same row dimensions as the editable list.
/// RichText/InputDecorator give the preview its normal wrapping and line height,
/// without text controllers, focus, drag recognizers, or writes to the store.
class CalendarDayPreview extends StatelessWidget {
  const CalendarDayPreview({
    super.key,
    required this.day,
    required this.viewport,
    required this.dateLabel,
    this.scrollOffset = 0,
    this.todayHighlightSeed,
    this.showDrawings = true,
  });
  final CalendarPreviewDay day;
  final Size viewport;
  final String dateLabel;
  final double scrollOffset;
  final int? todayHighlightSeed;
  final bool showDrawings;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge!.merge(
      const TextStyle(
        fontFamily: 'CupertinoSystemText',
        fontFamilyFallback: [],
        fontSize: 20,
        fontWeight: FontWeight.normal,
        color: Colors.black,
      ),
    );
    final rows = day.tasks.any((task) => task.isAddRow)
        ? day.tasks
        : [...day.tasks, const CalendarPreviewTask('', false, true)];
    final top = MediaQuery.viewPaddingOf(context).top;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: viewport.width,
              height: viewport.height,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: top + 4 - scrollOffset,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          height: 36,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              left: 24,
                              right: 24,
                              bottom: 12,
                            ),
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: CustomPaint(
                                painter: todayHighlightSeed == null
                                    ? null
                                    : TodayHighlightPainter(
                                        todayHighlightSeed!,
                                      ),
                                child: RichText(
                                  text: TextSpan(
                                    text: dateLabel,
                                    style: const TextStyle(
                                      fontFamily: 'Dekko',
                                      fontSize: 14,
                                      color: Color(0xFF90908A),
                                    ),
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ),
                        ),
                        for (final task in rows.take(
                          ((viewport.height + scrollOffset) / 80).ceil() + 1,
                        ))
                          Padding(
                            padding: const EdgeInsets.only(
                              left: 40,
                              bottom: 30,
                            ),
                            child: Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Center(
                                      child: SizedBox.square(
                                        dimension: 26,
                                        child: CustomPaint(
                                          painter: TaskCheckboxPainter(
                                            task.checked ? 1 : 0,
                                            repeating: task.repeating,
                                            checkmarkColor: task.checkmarkColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: taskTextGap),
                                SizedBox(
                                  width: 200,
                                  child: InputDecorator(
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                    ),
                                    baseStyle: style,
                                    child: RichText(
                                      text: TextSpan(
                                        text: task.title.isEmpty
                                            ? ' '
                                            : task.title,
                                        style: style,
                                      ),
                                      textScaler: MediaQuery.textScalerOf(
                                        context,
                                      ),
                                      strutStyle: StrutStyle.fromTextStyle(
                                        style,
                                        forceStrutHeight: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (showDrawings)
                    Positioned.fill(
                      child: CustomPaint(
                        painter: CalendarInkPainter(day.strokes, scrollOffset),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CalendarInkPainter extends CustomPainter {
  CalendarInkPainter(this.strokes, this.scrollOffset)
    : super(repaint: activeDrawingText);
  final List<CalendarPreviewStroke> strokes;
  final double scrollOffset;
  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      stroke.geometry.draw(
        canvas,
        size.width,
        scrollOffset,
        stroke.instrument,
        1,
      );
    }
  }

  @override
  bool shouldRepaint(CalendarInkPainter oldDelegate) =>
      strokes != oldDelegate.strokes ||
      scrollOffset != oldDelegate.scrollOffset;
}

/// A single translucent marker pass, stable for this date across rebuilds.
class TodayHighlightPainter extends CustomPainter {
  const TodayHighlightPainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(seed);
    double wobble(double range) => (random.nextDouble() - .5) * range;
    final height = math.min(14.0, size.height * .65);
    final top = size.height * .58 - height / 2;
    final left = -5 + wobble(2);
    final right = size.width + 5 + wobble(2);
    final path = Path()
      ..moveTo(left + 1.5, top + wobble(2))
      ..quadraticBezierTo(
        size.width * .45,
        top + wobble(3),
        right,
        top + wobble(2),
      )
      ..lineTo(right - 1.5 + wobble(1), top + height + wobble(2))
      ..quadraticBezierTo(
        size.width * .55,
        top + height + wobble(3),
        left,
        top + height + wobble(2),
      )
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = instrumentColor(
          'highlighter-pink',
        ).withValues(alpha: instrumentOpacity('highlighter-pink')),
    );
  }

  @override
  bool shouldRepaint(TodayHighlightPainter oldDelegate) =>
      seed != oldDelegate.seed;
}
