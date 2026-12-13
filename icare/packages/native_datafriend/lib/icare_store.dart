import 'dart:math';
import 'dart:typed_data';
import 'native_store.dart';
export 'native_store.dart';

/// iCare's native fact schema and atomic domain edits. There is no EDN model,
/// AST, widget registry, query selector or application-wide snapshot here.
final class IcareStore {
  IcareStore(String directory, String namespace, {String? libraryPath})
    : database = NativeStore.open(
        directory,
        namespace: namespace,
        libraryPath: libraryPath,
      );
  final NativeStore database;
  static const currentVersion = 9;
  int get version =>
      (database.read(0, Attribute.schemaVersion) as int?) ??
      (database.read(0, 'document/ack') as int?) ??
      (database.read(0, 'app/initialized') == true ? 1 : 0);
  Object? read(int entity, String field) => database.read(entity, field);
  int get expandedId => (read(0, 'parent') as int?) ?? 0;
  String? get expandedScreen =>
      expandedId == 0 ? null : read(expandedId, 'owner') as String?;
  String get penColor => read(0, 'color') as String? ?? 'black';
  static const _pencilColors = {
    'black',
    'red',
    'orange',
    'green',
    'blue',
    'purple',
  };
  String get pencilColor => _pencilColors.contains(penColor)
      ? penColor
      : read(0, 'pencilColor') as String? ?? 'black';

  DatafriendQuery _kind(String kind, Iterable<Attribute> fields) =>
      DatafriendQuery([
        (QueryClause(const QueryVariable(0), Attribute.kind, kind), false),
        for (final (i, field) in fields.indexed)
          (
            QueryClause(const QueryVariable(0), field, QueryVariable(i + 1)),
            true,
          ),
      ]);
  static String dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  static String today() => dateKey(DateTime.now());
  static String validateDate(String date) {
    final parsed = DateTime.tryParse(date);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        parsed == null ||
        parsed.year < 1 ||
        dateKey(parsed) != date) {
      throw ArgumentError.value(
        date,
        'date',
        'Expected a valid YYYY-MM-DD calendar date',
      );
    }
    return date;
  }

  DatafriendQuery tasksQuery([String? date]) => DatafriendQuery([
    ...taskRowsQuery(date).clauses,
    (const QueryClause(QueryVariable(0), Attribute.group, 'item'), false),
  ]);

  DatafriendQuery taskRowsQuery([String? date]) => DatafriendQuery([
    ..._kind('task', [Attribute.order, Attribute.group, Attribute.id]).clauses,
    if (date != null)
      (
        QueryClause(
          const QueryVariable(0),
          Attribute.scheduledDate,
          validateDate(date),
        ),
        false,
      ),
  ]);

  DatafriendQuery mainListRowsQuery() => DatafriendQuery([
    ...taskRowsQuery().clauses,
    (const QueryClause(QueryVariable(0), Attribute.inMainList, true), false),
  ]);

  /// Membership is published data; the daily switch is just the current policy.
  /// Rebuilding during the same day preserves explicit membership changes.
  void ensureMainListDay([String? date]) {
    final day = validateDate(date ?? today());
    ensureRepeatingTasks(day, day);
    if (read(0, 'mainListDay') == day) return;
    final updates = <Triple>[];
    for (final id in ids(taskRowsQuery())) {
      updates.add(
        Triple(id, Attribute.inMainList, read(id, 'scheduledDate') == day),
      );
    }
    for (final id in ids(strokesQuery())) {
      updates.add(
        Triple(id, Attribute.inMainList, read(id, 'page') == 'calendar/$day'),
      );
    }
    database.edit(add: [...updates, Triple(0, Attribute.mainListDay, day)]);
  }

  /// Keep grid ink in one permanent calendar coordinate space. The original
  /// grid shipped in November 2026 without recording its origin; retain that
  /// origin for legacy ink rather than rewriting or shifting its saved points.
  String ensureCalendarGridOrigin(String visibleDate) {
    final existing = read(0, 'calendarGridOrigin') as String?;
    if (existing != null) return validateDate(existing);
    final date = DateTime.parse(validateDate(visibleDate));
    final hasLegacyInk = ids(
      strokesQuery(),
    ).any((id) => read(id, 'page') == 'calendar');
    final origin = hasLegacyInk
        ? '2026-11-01'
        : dateKey(DateTime(date.year, date.month));
    set(0, 'calendarGridOrigin', origin);
    return origin;
  }

  /// Publish layout coordinates so replicas can fit content and ink together.
  void publishMainListLayout(double width, double topInset, double textScale) {
    final values = {
      Attribute.mainListWidth: width,
      Attribute.mainListTopInset: topInset,
      Attribute.mainListTextScale: textScale,
    };
    if (!width.isFinite ||
        width <= 0 ||
        !topInset.isFinite ||
        topInset < 0 ||
        !textScale.isFinite ||
        textScale <= 0) {
      return;
    }
    final updates = [
      for (final entry in values.entries)
        if (database.read(0, entry.key) != entry.value)
          Triple(0, entry.key, entry.value),
    ];
    if (updates.isNotEmpty) database.edit(add: updates);
  }

  /// Date existing tasks, preserving the input row and its insertion position.
  void upgradeCalendar([String? date]) {
    if (version == currentVersion) return;
    if (version == 7 || version == 8) {
      upgradeHearts();
      return;
    }
    if (version == 6) {
      upgradeNotifications();
      return;
    }
    if (version == 5) {
      ensureMainListDay(date);
      upgradeNotifications();
      return;
    }
    if (version != 3 && version != 4) {
      throw StateError('Expected version 3 or 4 before calendar upgrade');
    }
    final day = validateDate(date ?? today());
    final all = facts();
    final tasks = {
      for (final t in all)
        if (t.attribute == 'kind' && t.value == 'task') t.entity,
    };
    final dayStrokes = {
      for (final id in ids(strokesQuery()))
        if ((read(id, 'page') as String).startsWith('calendar/')) id,
    };
    // The old calendar heading occupied 72px above the task rows. Its new
    // heading uses the existing top margin, keeping both list layouts equal.
    final movedParts = <Triple>[];
    for (final t in all) {
      if (t.attribute == 'points' &&
          dayStrokes.contains(read(t.entity, 'parent'))) {
        final bytes = Uint8List.fromList(t.value as Uint8List);
        final data = ByteData.sublistView(bytes);
        for (var offset = 8; offset < data.lengthInBytes; offset += 16) {
          data.setFloat64(
            offset,
            data.getFloat64(offset, Endian.little) - 72,
            Endian.little,
          );
        }
        movedParts.add(Triple(t.entity, 'points', bytes));
      }
    }
    database.edit(
      remove: all.where((t) => t.entity == 0 && t.attribute == 'document/ack'),
      add: [
        for (final id in tasks)
          if (database.read(id, Attribute.scheduledDate) == null)
            Triple(id, Attribute.scheduledDate, day),
        for (final id in ids(strokesQuery()))
          if (read(id, 'page') == 'my-list')
            Triple(id, 'page', 'calendar/$day'),
        ...movedParts,
        Triple(0, Attribute.schemaVersion, 6),
      ],
    );
    ensureMainListDay(day);
    upgradeNotifications();
  }

  /// Owner-only migration. Never mutate a friend's replicated namespace.
  void upgradeNotifications() {
    final all = facts();
    final preferences = {
      for (final t in all)
        if (t.attribute == 'kind' && t.value == 'preference') t.entity,
    };
    database.edit(
      remove: all.where(
        (t) => preferences.contains(t.entity) && t.attribute == 'done',
      ),
      add: [
        for (final id in preferences)
          if (read(id, 'liked') == null)
            Triple(id, Attribute.liked, read(id, 'done') == true),
        for (final id in ids(tasksQuery()))
          if (read(id, 'done') == true && read(id, 'completionId') == null)
            Triple(id, Attribute.completionId, newKey()),
        Triple(0, Attribute.schemaVersion, 7),
      ],
    );
    upgradeHearts();
  }

  /// Hearts belong to one occurrence. Explicitly moving it preserves its ID.
  String heartKey(int task) => read(task, 'id') as String;

  /// Preserve occurrence IDs and ranks; old series subscriptions become a
  /// heart only on the occurrence that originally owned their key.
  void upgradeHearts() {
    final rules = ids(repeatSchedulesQuery()).toSet();
    database.edit(
      remove: facts().where(
        (t) => rules.contains(t.entity) && t.attribute == 'heartKey',
      ),
      add: [
        for (final task in ids(tasksQuery()))
          Triple(task, Attribute.heartKey, heartKey(task)),
        Triple(0, Attribute.schemaVersion, currentVersion),
      ],
    );
    flush();
  }

  /// A narrow subscription lets migration follow late-arriving friend data.
  DatafriendQuery heartKeysQuery() => _kind('task', [Attribute.id]);

  /// Normalize legacy markers without copying a like to another occurrence.
  /// Only our preference records are edited; the friend's replica is read-only.
  void migrateFriendHearts(String owner, IcareStore friend) {
    final keys = {
      for (final task in friend.ids(friend.heartKeysQuery()))
        friend.heartKey(task),
    };
    final updates = <Triple>[];
    for (final preference in ids(
      _kind('preference', [Attribute.id, Attribute.owner]),
    )) {
      final key = read(preference, 'id') as String;
      if (read(preference, 'owner') == owner &&
          keys.contains(key) &&
          read(preference, 'heartKey') != key) {
        updates.add(Triple(preference, Attribute.heartKey, key));
      }
    }
    if (updates.isNotEmpty) database.edit(add: updates);
  }

  /// Entity IDs are hints only; the service checks their current recipient-owned facts.
  int? likedTaskHint(String owner, String taskKey) {
    final matches = ids(
      DatafriendQuery([
        (
          const QueryClause(QueryVariable(0), Attribute.kind, 'preference'),
          false,
        ),
        (QueryClause(const QueryVariable(0), Attribute.owner, owner), false),
        (QueryClause(const QueryVariable(0), Attribute.id, taskKey), false),
        (const QueryClause(QueryVariable(0), Attribute.liked, true), true),
      ]),
    );
    return matches.isEmpty ? null : matches.first;
  }

  DatafriendQuery friendsQuery() => _kind('friend', [Attribute.x, Attribute.y]);

  /// Look up a friend record for client-side notification wording.
  int? friendEntity(String owner) {
    final matches = ids(
      DatafriendQuery([
        (const QueryClause(QueryVariable(0), Attribute.kind, 'friend'), false),
        (QueryClause(const QueryVariable(0), Attribute.owner, owner), true),
      ]),
    );
    return matches.isEmpty ? null : matches.first;
  }

  DatafriendQuery assetsQuery() =>
      _kind('asset', [Attribute.asset, Attribute.order]);
  DatafriendQuery strokesQuery() =>
      _kind('stroke', [Attribute.page, Attribute.color]);
  DatafriendQuery strokeStylesQuery() => _kind('stroke', [
    Attribute.title,
    Attribute.drawingTextWidth,
    Attribute.drawingScale,
  ]);
  List<int> ids(DatafriendQuery query, [String? orderBy]) {
    final view = database.subscribe(query);
    final result = view.result();
    try {
      final ids = result.entities(orderBy: orderBy);
      try {
        return ids.toList(growable: true);
      } finally {
        ids.close();
      }
    } finally {
      result.close();
      view.close();
    }
  }

  List<Triple> facts() {
    final view = database.subscribe(const DatafriendQuery.all());
    try {
      return view.toList();
    } finally {
      view.close();
    }
  }

  void set(int entity, String attribute, Object value) =>
      database.edit(add: [Triple(entity, attribute, value)]);
  void expand(int friend) => set(0, 'parent', friend);
  void setColor(String color) => database.edit(
    add: [
      Triple(0, Attribute.color, color),
      Triple(
        0,
        Attribute.pencilColor,
        _pencilColors.contains(color) ? color : pencilColor,
      ),
    ],
  );

  static final _random = Random.secure();
  static String newKey() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  static List<Triple> taskFacts(
    int id,
    String key,
    String title,
    bool done,
    int order,
    bool addRow, [
    String? date,
    bool? inMainList,
  ]) => [
    Triple(id, 'kind', 'task'),
    Triple(id, 'id', key),
    if (!addRow) Triple(id, Attribute.heartKey, key),
    Triple(id, 'title', title),
    Triple(id, 'done', done),
    if (done && !addRow) Triple(id, Attribute.completionId, newKey()),
    Triple(id, 'order', order),
    Triple(id, 'group', addRow ? 'add' : 'item'),
    Triple(id, Attribute.scheduledDate, validateDate(date ?? today())),
    Triple(
      id,
      Attribute.inMainList,
      inMainList ?? (date ?? today()) == today(),
    ),
  ];
  static List<Triple> friendFacts(
    int id,
    String key,
    String name,
    String asset,
    String owner,
    double x,
    double y,
  ) => [
    Triple(id, 'kind', 'friend'),
    Triple(id, 'id', key),
    Triple(id, 'name', name),
    Triple(id, 'asset', asset),
    Triple(id, 'owner', owner),
    Triple(id, 'x', x),
    Triple(id, 'y', y),
  ];
  static List<Triple> settingsFacts({
    String color = 'black',
    int expanded = 0,
  }) => [
    Triple(0, 'kind', 'settings'),
    Triple(0, 'color', color),
    Triple(0, 'parent', expanded),
    Triple(0, 'app/initialized', true),
    Triple(0, Attribute.schemaVersion, currentVersion),
    Triple(0, Attribute.mainListDay, today()),
  ];
  List<Triple> assetFacts(Iterable<String> assets) => [
    for (final (order, asset) in assets.indexed) ...[
      ..._asset(database.newEntity(), asset, order),
    ],
  ];
  List<Triple> _asset(int id, String asset, int order) => [
    Triple(id, 'kind', 'asset'),
    Triple(id, 'asset', asset),
    Triple(id, 'order', order),
  ];
  void initialize() {
    if (version != 0 || facts().isNotEmpty) {
      throw StateError('Refusing to overwrite an existing database');
    }
    database.edit(
      add: [
        ...settingsFacts(),
        ...taskFacts(
          database.newEntity(),
          newKey(),
          'Example task',
          false,
          0,
          false,
        ),
        ...friendFacts(
          database.newEntity(),
          newKey(),
          'claude',
          'star.gif',
          '2597afb70fd3ff7eccbf52c5f0360c730f7327b552b14c6602a234b6c3a25ce6',
          130,
          260,
        ),
        ...assetFacts([
          'penguin.webp',
          'fish.webp',
          'heart.gif',
          'star.gif',
          'movies.gif',
          'dancing.gif',
          'settings-slow.gif',
        ]),
      ],
    );
  }

  int ensureAddRow(String date) {
    final day = validateDate(date);
    ensureRepeatingTasks(day, day);
    final ordered = ids(taskRowsQuery(day), 'order');
    for (final id in ordered) {
      if (read(id, 'group') == 'add') return id;
    }
    final id = database.newEntity();
    database.edit(
      add: [
        ...taskFacts(
          id,
          newKey(),
          '',
          false,
          ordered.length,
          true,
          day,
          day == (read(0, 'mainListDay') ?? today()),
        ),
        ..._ranks([...ordered, id]),
      ],
    );
    return id;
  }

  int addTask(String title, [String? date]) {
    if (title.trim().isEmpty) return 0;
    final day = validateDate(date ?? today());
    final ordered = ids(taskRowsQuery(day), 'order');
    final input = ordered.indexWhere((id) => read(id, 'group') == 'add');
    // At the top, keep the input first. Else insert immediately above it.
    final insertion = input < 0
        ? ordered.length
        : (input == 0 && ordered.length > 1 ? 1 : input);
    final id = database.newEntity();
    ordered.insert(insertion, id);
    database.edit(
      add: [
        ...taskFacts(
          id,
          newKey(),
          title,
          false,
          insertion,
          false,
          day,
          day == (read(0, 'mainListDay') ?? today()),
        ),
        ..._ranks(ordered),
      ],
    );
    return id;
  }

  void editTask(int id, String title, {bool deleteWhenEmpty = true}) {
    if (title.isEmpty && deleteWhenEmpty) {
      eraseTask(id);
    } else {
      if (read(id, 'title') == title) return;
      final series = read(id, 'repeatSeries') as int?;
      final template = series == null ? null : read(series, 'title');
      final now = today();
      database.edit(
        add: [
          Triple(id, Attribute.title, title),
          if (series != null) ...[
            Triple(series, Attribute.title, title),
            for (final occurrence in ids(tasksQuery()))
              if (occurrence != id &&
                  read(occurrence, 'repeatSeries') == series &&
                  read(occurrence, 'title') == template &&
                  read(occurrence, 'done') != true &&
                  (read(occurrence, 'scheduledDate') as String).compareTo(now) >
                      0 &&
                  read(occurrence, 'scheduledDate') ==
                      read(occurrence, 'repeatDate'))
                Triple(occurrence, Attribute.title, title),
          ],
        ],
      );
    }
  }

  bool _isTask(int id) =>
      read(id, 'kind') == 'task' && read(id, 'group') == 'item';

  /// Erase this occurrence only. A skip marker prevents a repeat from returning.
  void eraseTask(int id) {
    if (!_isTask(id)) return;
    final series = read(id, 'repeatSeries');
    final date = read(id, 'repeatDate');
    database.edit(
      remove: facts().where((fact) => fact.entity == id),
      add: [
        if (series != null && date != null) ...[
          Triple(id, Attribute.kind, 'task-repeat-skip'),
          Triple(id, Attribute.repeatSeries, series),
          Triple(id, Attribute.repeatDate, date),
        ],
      ],
    );
  }

  /// Calendar arithmetic deliberately avoids 24-hour durations across DST.
  static String followingDay(String date) {
    final day = DateTime.parse(validateDate(date));
    return dateKey(DateTime(day.year, day.month, day.day + 1));
  }

  int taskTomorrow(int id, {bool keepToday = false, String? fromDate}) {
    if (!_isTask(id)) return 0;
    final day = followingDay(fromDate ?? today());
    if (keepToday) return addTask(read(id, 'title') as String, day);
    final ordered = ids(taskRowsQuery(day), 'order');
    final input = ordered.indexWhere((row) => read(row, 'group') == 'add');
    final insertion = input < 0
        ? ordered.length
        : (input == 0 && ordered.length > 1 ? 1 : input);
    ordered.insert(insertion, id);
    database.edit(
      add: [
        Triple(id, Attribute.scheduledDate, day),
        Triple(
          id,
          Attribute.inMainList,
          day == (read(0, 'mainListDay') ?? today()),
        ),
        ..._ranks(ordered),
      ],
    );
    return id;
  }

  DatafriendQuery taskRepeatLinksQuery([int? taskId]) => DatafriendQuery([
    (
      QueryClause(taskId ?? const QueryVariable(0), Attribute.kind, 'task'),
      false,
    ),
    (
      QueryClause(
        taskId ?? const QueryVariable(0),
        Attribute.repeatSeries,
        const QueryVariable(1),
      ),
      true,
    ),
  ]);

  DatafriendQuery repeatSchedulesQuery() =>
      _kind('task-repeat', [Attribute.repeatWeekdays]);

  int repeatWeekdays(int id) {
    final series = read(id, 'repeatSeries') as int?;
    return series == null ? 0 : (read(series, 'repeatWeekdays') as int? ?? 0);
  }

  // Only requested dates are materialized, so recurrence has no arbitrary end
  // date and opening the calendar does not create years of unused task rows.
  final _repeatRanges = <(String, String)>{};

  /// Bits 0..6 are Monday..Sunday. Changes start on this occurrence's date.
  /// Closed schedule segments retain earlier days' rules, including dates that
  /// have not yet been visited/materialized. End dates are exclusive.
  void setRepeatWeekdays(int id, int weekdays, {String? todayDate}) {
    if (!_isTask(id)) return;
    if (weekdays < 0 || weekdays > 127) {
      throw ArgumentError.value(weekdays, 'weekdays');
    }
    final day = read(id, 'scheduledDate') as String;
    final now = validateDate(todayDate ?? today());
    final existing = read(id, 'repeatSeries') as int?;
    if (existing == null && weekdays == 0) return;
    final tasks = ids(tasksQuery());
    final root = existing == null
        ? null
        : read(existing, 'repeatRoot') as int? ?? existing;
    final rules = root == null
        ? <int>[]
        : ids(repeatSchedulesQuery())
              .where((rule) => (read(rule, 'repeatRoot') ?? rule) == root)
              .toList();
    final family = rules.toSet();
    // Reuse the segment while editing the same date (e.g. several weekday
    // taps). Never overwrite a rule still referenced by an earlier task.
    final reuse =
        existing != null &&
        read(existing, 'repeatStartDate') == day &&
        !tasks.any(
          (task) =>
              read(task, 'repeatSeries') == existing &&
              (read(task, 'scheduledDate') as String).compareTo(day) < 0,
        );
    final series = reuse ? existing : database.newEntity();
    final additions = <Triple>[];
    final removals = <Triple>[];
    final removedTasks = <int>{};
    for (final rule in rules) {
      final start = read(rule, 'repeatStartDate') as String;
      final end = read(rule, 'repeatEndDate') as String?;
      if (rule == series) {
        if (end != null) {
          removals.add(Triple(rule, Attribute.repeatEndDate, end));
        }
      } else if (end == null || end.compareTo(day) > 0) {
        additions.add(
          Triple(
            rule,
            Attribute.repeatEndDate,
            start.compareTo(day) < 0 ? day : start,
          ),
        );
      }
    }
    void skip(int rule, String date) {
      final marker = database.newEntity();
      additions.addAll([
        Triple(marker, Attribute.kind, 'task-repeat-skip'),
        Triple(marker, Attribute.repeatSeries, rule),
        Triple(marker, Attribute.repeatDate, date),
      ]);
    }

    for (final task in tasks) {
      final oldRule = read(task, 'repeatSeries') as int?;
      if (task != id && !family.contains(oldRule)) continue;
      final date = read(task, 'scheduledDate') as String;
      if (date.compareTo(day) < 0) continue;
      final original = read(task, 'repeatDate') as String? ?? date;
      final moved = original != date;
      if (task != id &&
          !moved &&
          read(task, 'done') != true &&
          weekdays & (1 << (DateTime.parse(date).weekday - 1)) == 0) {
        removedTasks.add(task);
        continue;
      }
      // Keep the old slot suppressed when a moved task crosses the cutoff.
      if (oldRule != null && oldRule != series && original.compareTo(day) < 0) {
        skip(oldRule, original);
      }
      if (task == id && moved && original.compareTo(day) >= 0) {
        skip(series, original);
      }
      additions.addAll([
        Triple(task, Attribute.repeatSeries, series),
        Triple(task, Attribute.repeatDate, task == id ? day : original),
      ]);
    }
    for (final marker in ids(
      _kind('task-repeat-skip', [Attribute.repeatDate, Attribute.repeatSeries]),
    )) {
      if (family.contains(read(marker, 'repeatSeries')) &&
          (read(marker, 'repeatDate') as String).compareTo(day) >= 0) {
        additions.add(Triple(marker, Attribute.repeatSeries, series));
      }
    }
    if (removedTasks.isNotEmpty) {
      removals.addAll(
        facts().where((fact) => removedTasks.contains(fact.entity)),
      );
    }
    database.edit(
      remove: removals,
      add: [
        ...additions,
        Triple(series, Attribute.kind, 'task-repeat'),
        Triple(series, Attribute.title, read(id, 'title')!),
        Triple(series, Attribute.repeatWeekdays, weekdays),
        Triple(series, Attribute.repeatStartDate, day),
        Triple(series, Attribute.repeatRoot, root ?? series),
      ],
    );
    _repeatRanges.add((now, now));
    for (final (start, end) in _repeatRanges.toList()) {
      ensureRepeatingTasks(start, end);
    }
  }

  void ensureRepeatingTasks(String startDate, String endDate) {
    final start = validateDate(startDate), end = validateDate(endDate);
    if (start.compareTo(end) > 0) throw ArgumentError('Reversed date range');
    _repeatRanges.add((start, end));
    final seriesIds = ids(_kind('task-repeat', [Attribute.repeatWeekdays]));
    if (seriesIds.isEmpty) return;
    final occupied = <(int, String)>{};
    for (final id in ids(
      DatafriendQuery([
        (
          const QueryClause(
            QueryVariable(0),
            Attribute.repeatSeries,
            QueryVariable(1),
          ),
          true,
        ),
        (
          const QueryClause(
            QueryVariable(0),
            Attribute.repeatDate,
            QueryVariable(2),
          ),
          true,
        ),
      ]),
    )) {
      occupied.add((
        read(id, 'repeatSeries') as int,
        read(id, 'repeatDate') as String,
      ));
    }
    final additions = <Triple>[];
    final orders = <String, List<int>>{};
    for (final series in seriesIds) {
      final mask = read(series, 'repeatWeekdays') as int;
      if (mask == 0) continue;
      final begins = read(series, 'repeatStartDate') as String;
      final until = read(series, 'repeatEndDate') as String?;
      var date = DateTime.parse(start.compareTo(begins) > 0 ? start : begins);
      while (dateKey(date).compareTo(end) <= 0 &&
          (until == null || dateKey(date).compareTo(until) < 0)) {
        final key = dateKey(date);
        if (mask & (1 << (date.weekday - 1)) != 0 &&
            occupied.add((series, key))) {
          final ordered = orders.putIfAbsent(
            key,
            () => ids(taskRowsQuery(key), 'order'),
          );
          final input = ordered.indexWhere(
            (row) => read(row, 'group') == 'add',
          );
          final insertion = input < 0
              ? ordered.length
              : (input == 0 && ordered.length > 1 ? 1 : input);
          final id = database.newEntity();
          ordered.insert(insertion, id);
          additions.addAll([
            ...taskFacts(
              id,
              newKey(),
              read(series, 'title') as String,
              false,
              insertion,
              false,
              key,
              key == (read(0, 'mainListDay') ?? today()),
            ),
            Triple(id, Attribute.repeatSeries, series),
            Triple(id, Attribute.repeatDate, key),
          ]);
        }
        date = DateTime(date.year, date.month, date.day + 1);
      }
    }
    if (additions.isNotEmpty) {
      database.edit(
        add: [
          ...additions,
          for (final ordered in orders.values) ..._ranks(ordered),
        ],
      );
    }
  }

  /// A check is an ink mark: capture its pencil color when drawn, not on rebuild.
  void toggleTask(int id) {
    final completed = read(id, 'done') != true;
    database.edit(
      add: [
        Triple(id, Attribute.done, completed),
        if (completed) ...[
          Triple(id, Attribute.color, pencilColor),
          Triple(id, Attribute.completionId, newKey()),
        ],
      ],
    );
  }

  /// Erasing a check only clears completion; repeated passes never toggle it on.
  void uncompleteTasks(Iterable<int> taskIds) {
    final changes = [
      for (final id in taskIds.toSet())
        if (_isTask(id) && read(id, 'done') == true)
          Triple(id, Attribute.done, false),
    ];
    if (changes.isNotEmpty) database.edit(add: changes);
  }

  DatafriendQuery taskCheckColorsQuery([int? taskId]) => DatafriendQuery([
    (
      QueryClause(taskId ?? const QueryVariable(0), Attribute.kind, 'task'),
      false,
    ),
    (
      QueryClause(
        taskId ?? const QueryVariable(0),
        Attribute.color,
        const QueryVariable(1),
      ),
      true,
    ),
  ]);
  List<Triple> _ranks(List<int> ids) => [
    for (final (i, id) in ids.indexed) Triple(id, 'order', i),
  ];
  void reorderTasks(int oldIndex, int newIndex, [String? date]) => _reorder(
    ids(tasksQuery(validateDate(date ?? today())), 'order'),
    oldIndex,
    newIndex,
    true,
  );
  void reorderTaskRows(int oldIndex, int newIndex, String date) => _reorder(
    ids(taskRowsQuery(validateDate(date)), 'order'),
    oldIndex,
    newIndex,
    true,
  );
  void reorderMainListRows(int oldIndex, int newIndex) =>
      _reorder(ids(mainListRowsQuery(), 'order'), oldIndex, newIndex, true);
  void reorderAssets(int oldIndex, int newIndex) =>
      _reorder(ids(assetsQuery(), 'order'), oldIndex, newIndex, false);
  void _reorder(List<int> ordered, int oldIndex, int newIndex, bool adjust) {
    if (oldIndex < 0 || oldIndex >= ordered.length) return;
    if (adjust && newIndex > oldIndex) newIndex--;
    final id = ordered.removeAt(oldIndex);
    ordered.insert(newIndex.clamp(0, ordered.length), id);
    database.edit(add: _ranks(ordered));
  }

  int addFriend(String owner) {
    owner = owner.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(owner)) return 0;
    final count = ids(friendsQuery()).length;
    final assets = ids(assetsQuery(), 'order');
    final asset = assets.isEmpty
        ? 'star.gif'
        : read(assets[count % assets.length], 'asset') as String;
    final id = database.newEntity();
    database.edit(
      add: friendFacts(
        id,
        newKey(),
        'long press',
        asset,
        owner,
        150 + 40.0 * (count % 4),
        320 + 40.0 * (count % 3),
      ),
    );
    return id;
  }

  void moveFriends(Iterable<dynamic> positions) {
    database.edit(
      add: [
        for (final raw in positions) ...[
          Triple((raw as List)[0] as int, 'x', (raw[1] as num).toDouble()),
          Triple(raw[0] as int, 'y', (raw[2] as num).toDouble()),
        ],
      ],
    );
  }

  void renameFriend(int id, String name) => set(id, 'name', name);
  void chooseAsset(int id, String asset) => set(id, 'asset', asset);
  void removeFriend(int id) {
    final owner = read(id, 'owner');
    final all = facts();
    final remove = <int>{id};
    for (final t in all) {
      if ((t.attribute == 'page' || t.attribute == 'owner') &&
          t.value == owner) {
        remove.add(t.entity);
      }
    }
    for (final t in all) {
      if (t.entity != 0 &&
          t.attribute == 'parent' &&
          remove.contains(t.value)) {
        remove.add(t.entity);
      }
    }
    database.edit(
      remove: all.where((t) => remove.contains(t.entity)),
      add: [Triple(0, 'parent', 0)],
    );
  }

  int _preference(String key, String owner) {
    final found = ids(
      DatafriendQuery([
        (const QueryClause(QueryVariable(0), 'kind', 'preference'), false),
        (QueryClause(const QueryVariable(0), 'id', key), true),
        (QueryClause(const QueryVariable(0), 'owner', owner), false),
      ]),
    );
    return found.isEmpty ? database.newEntity() : found.first;
  }

  List<Triple> preferenceFacts(
    int id,
    String key,
    String owner,
    bool liked,
    int order,
  ) => [
    Triple(id, 'kind', 'preference'),
    Triple(id, 'id', key),
    Triple(id, 'owner', owner),
    Triple(id, Attribute.liked, liked),
    Triple(id, 'order', order),
  ];
  void toggleLike(String key, String owner) {
    final id = _preference(key, owner);
    database.edit(
      add: [
        ...preferenceFacts(
          id,
          key,
          owner,
          read(id, 'liked') != true,
          (read(id, 'order') as int?) ?? -1,
        ),
        Triple(id, Attribute.heartKey, key),
      ],
    );
  }

  void reorderFriendTasks(
    String owner,
    Iterable<dynamic> keys,
    int oldIndex,
    int newIndex,
  ) {
    final order = keys.cast<String>().toList();
    if (newIndex > oldIndex) newIndex--;
    order.insert(newIndex, order.removeAt(oldIndex));
    database.edit(
      add: [
        for (final (i, key) in order.indexed)
          ..._orderedPreference(key, owner, i),
      ],
    );
  }

  List<Triple> _orderedPreference(String key, String owner, int order) {
    final id = _preference(key, owner);
    return preferenceFacts(id, key, owner, read(id, 'liked') == true, order);
  }

  List<Triple> strokeFacts(
    int id,
    String key,
    String screen,
    String color,
    Iterable<dynamic> points,
  ) {
    final numbers = points.map((n) => (n as num).toDouble()).toList();
    if (numbers.length.isOdd || numbers.any((n) => !n.isFinite)) {
      throw ArgumentError('Invalid drawing points');
    }
    final bytes = ByteData(numbers.length * 8);
    for (var i = 0; i < numbers.length; i++) {
      bytes.setFloat64(i * 8, numbers[i], Endian.little);
    }
    return [
      ..._strokeHeader(id, key, screen, color),
      for (var start = 0; start < bytes.lengthInBytes; start += 60000)
        ..._strokePart(
          database.newEntity(),
          id,
          start ~/ 60000,
          Uint8List.sublistView(
            bytes,
            start,
            min(start + 60000, bytes.lengthInBytes),
          ),
        ),
    ];
  }

  List<Triple> _strokeHeader(int id, String key, String screen, String color) =>
      [
        Triple(id, 'kind', 'stroke'),
        Triple(id, 'id', key),
        Triple(id, 'page', screen),
        Triple(id, 'color', color),
        Triple(id, Attribute.title, ''),
        Triple(id, Attribute.drawingTextWidth, 240.0),
        Triple(id, Attribute.drawingScale, 1.0),
        Triple(
          id,
          Attribute.inMainList,
          screen == 'calendar/${read(0, 'mainListDay') ?? today()}',
        ),
      ];

  List<Triple> _strokePart(int id, int stroke, int part, Uint8List points) => [
    Triple(id, 'kind', 'stroke-part'),
    Triple(id, 'parent', stroke),
    Triple(id, 'part', part),
    Triple(id, 'points', points),
  ];
  int addStroke(String screen, String color, Iterable<dynamic> points) {
    final id = database.newEntity();
    database.edit(add: strokeFacts(id, newKey(), screen, color, points));
    return id;
  }

  int addTextDrawing(
    String screen,
    String instrument,
    double x,
    double y,
    double canvasWidth,
    double textWidth,
  ) {
    final id = database.newEntity();
    database.edit(
      add: [
        ...strokeFacts(id, newKey(), screen, instrument, [
          x,
          y,
          x + 20 / canvasWidth,
          y,
          x,
          y + 20,
        ]).where((fact) => fact.attribute != 'drawingTextWidth'),
        Triple(id, Attribute.drawingTextWidth, textWidth),
      ],
    );
    return id;
  }

  /// Publish the first point immediately, then append each incoming move.
  StrokeWriter beginStroke(String screen, String color, double x, double y) {
    final writer = StrokeWriter._(this, database.newEntity(), screen, color);
    writer.append(x, y);
    return writer;
  }

  List<double> strokePoints(int stroke) {
    final parts = ids(
      DatafriendQuery([
        (const QueryClause(QueryVariable(0), 'kind', 'stroke-part'), false),
        (QueryClause(const QueryVariable(0), 'parent', stroke), false),
        (const QueryClause(QueryVariable(0), 'part', QueryVariable(1)), true),
      ]),
      'part',
    );
    final points = <double>[];
    for (final id in parts) {
      final bytes = ByteData.sublistView(read(id, 'points') as Uint8List);
      if (bytes.lengthInBytes % 8 != 0) {
        throw const FormatException('Invalid drawing chunk');
      }
      for (var i = 0; i < bytes.lengthInBytes; i += 8) {
        points.add(bytes.getFloat64(i, Endian.little));
      }
    }
    return points;
  }

  void eraseStrokes(Iterable<dynamic> strokes) {
    final ids = strokes.cast<int>().toSet();
    final all = facts();
    for (final t in all) {
      if (t.attribute == 'parent' && ids.contains(t.value)) ids.add(t.entity);
    }
    database.edit(remove: all.where((t) => ids.contains(t.entity)));
  }

  /// Replace geometry atomically while preserving the stroke and chunk IDs.
  /// Moving and rotating retain page membership, color, and replication identity.
  void updateStrokePoints(
    int stroke,
    Iterable<double> points, {
    double? scale,
  }) {
    final numbers = points.toList();
    if (numbers.length.isOdd || numbers.any((n) => !n.isFinite)) {
      throw ArgumentError('Invalid drawing points');
    }
    if (read(stroke, 'kind') != 'stroke') return;
    final parts = ids(
      DatafriendQuery([
        (const QueryClause(QueryVariable(0), 'kind', 'stroke-part'), false),
        (QueryClause(const QueryVariable(0), 'parent', stroke), false),
        (const QueryClause(QueryVariable(0), 'part', QueryVariable(1)), true),
      ]),
      'part',
    );
    final existing = [
      for (final part in parts) (read(part, 'points') as Uint8List).length ~/ 8,
    ];
    if (existing.fold(0, (total, count) => total + count) != numbers.length) {
      throw ArgumentError('A drawing transform must preserve its point count');
    }
    var offset = 0;
    final updates = <Triple>[
      if (scale != null) ...[
        Triple(stroke, Attribute.drawingScale, scale.clamp(.1, 10.0)),
        Triple(stroke, Attribute.title, read(stroke, 'title') as String? ?? ''),
        Triple(
          stroke,
          Attribute.drawingTextWidth,
          (read(stroke, 'drawingTextWidth') as num?)?.toDouble() ?? 240.0,
        ),
      ],
    ];
    for (var part = 0; part < parts.length; part++) {
      final bytes = ByteData(existing[part] * 8);
      for (var i = 0; i < existing[part]; i++) {
        bytes.setFloat64(i * 8, numbers[offset++], Endian.little);
      }
      updates.add(Triple(parts[part], 'points', bytes.buffer.asUint8List()));
    }
    if (updates.isNotEmpty) database.edit(add: updates);
  }

  void follow(String host, int port) =>
      database.sync.subscribe(LittlebearConfig(host: host, port: port));
  void push(LittlebearIdentity identity, String host, int port) =>
      database.sync.push(
        LittlebearConfig(host: host, port: port),
        identity: identity,
      );
  void flush() => database.flush();
  void close() => database.close();
}

/// A stroke keeps its identity while only its current small chunk is rewritten.
/// Existing readers concatenate these same ordered stroke-part facts.
final class StrokeWriter {
  StrokeWriter._(this._store, this.id, String screen, String color)
    : _header = _store._strokeHeader(id, IcareStore.newKey(), screen, color);

  final IcareStore _store;
  final int id;
  List<Triple> _header;
  final _buffer = ByteData(2048); // 128 points; bounded cost per pointer event.
  int _length = 0, _part = 0, _index = 0;
  bool _finished = false;

  void append(double x, double y) {
    if (_finished) throw StateError('Stroke already finished');
    if (!x.isFinite || !y.isFinite) {
      throw ArgumentError('Invalid drawing point');
    }
    if (_length == _buffer.lengthInBytes) {
      _length = 0;
      _part = 0;
      _index++;
    }
    final newPart = _part == 0;
    if (newPart) _part = _store.database.newEntity();
    _buffer.setFloat64(_length, x, Endian.little);
    _buffer.setFloat64(_length + 8, y, Endian.little);
    _length += 16;
    final bytes = Uint8List.sublistView(_buffer, 0, _length);
    _store.database.edit(
      add: [
        ..._header,
        if (newPart)
          ..._store._strokePart(_part, id, _index, bytes)
        else
          Triple(_part, Attribute.points, bytes),
      ],
    );
    _header = const [];
  }

  void finish() => _finished = true;
}
