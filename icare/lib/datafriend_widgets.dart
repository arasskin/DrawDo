import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';
import 'package:native_datafriend/datafriend_session.dart';

import 'package:native_datafriend/icare_store.dart';
import 'cljd-out/cljd/core.dart' as clj;

export 'package:native_datafriend/native_store.dart'
    show Attribute, DatafriendQuery, QueryClause, QueryVariable, Entity;

/// One network pump at the start of each Flutter frame, before widgets build.
/// The app lifecycle owns the ticker, not the visibility of an individual page.
class DatafriendFramePump extends StatefulWidget {
  const DatafriendFramePump({
    super.key,
    required this.session,
    required this.child,
  });
  final DataFriend session;
  final Widget child;
  @override
  State<DatafriendFramePump> createState() => _DatafriendFramePumpState();
}

class _DatafriendFramePumpState extends State<DatafriendFramePump>
    with WidgetsBindingObserver {
  late final Ticker _ticker;
  @override
  void initState() {
    super.initState();
    this.widget.session.setFrameDriven(true);
    _ticker = Ticker((_) => this.widget.session.pump());
    WidgetsBinding.instance.addObserver(this);
    if (WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(DatafriendFramePump oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, this.widget.session)) {
      oldWidget.session.setFrameDriven(false);
      this.widget.session.setFrameDriven(true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    this.widget.session.setFrameDriven(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => this.widget.child;
}

/// One native query and a widget callback. Flutter owns the subscription lifetime.
Widget widget(
  IcareStore store,
  Object patterns,
  Widget Function(DatafriendRows) build, {
  Object? orderBy,
  Object? thenBy,
}) => DatafriendBuilder(
  database: store.database,
  query: query(patterns),
  orderBy: orderBy,
  thenBy: thenBy,
  builder: (_, rows) => build(rows),
);

Object? field(DatafriendEntity? row, Object attribute) => row?[attribute];
int entityId(DatafriendEntity row) => row.id;

/// Pack [entity, Attribute or uint32 ID, value, include?] clauses for the native engine.
/// ClojureDart quoted ?symbols name variables; each quoted _ is a fresh variable.
/// Strings remain literal values. Existing native queries pass through unchanged.
DatafriendQuery query(Object patterns) {
  if (patterns is DatafriendQuery) return patterns;
  if (patterns is! Iterable) throw ArgumentError('Expected query clauses');
  final clauses = <List<Object?>>[];
  final used = <int>{};
  for (final raw in patterns) {
    if (raw is! Iterable) throw ArgumentError('Expected a query clause');
    final row = raw.toList().cast<Object?>();
    if (row.length != 3 && row.length != 4) {
      throw ArgumentError('Expected [entity, Attribute, value, include?]');
    }
    if (row[1] is! Attribute &&
        !(row[1] is int &&
            (row[1] as int) > 0 &&
            (row[1] as int) <= 0xffffffff)) {
      throw ArgumentError(
        'Query attributes must use the local Attribute enum or a nonzero uint32 ID',
      );
    }
    if (row.length == 4 && row[3] is! bool) {
      throw ArgumentError('The projection flag must be true or false');
    }
    for (final term in [row[0], row[2]]) {
      if (term is QueryVariable) used.add(term.index);
    }
    clauses.add(row);
  }
  final variables = <String, QueryVariable>{};
  QueryVariable fresh() {
    for (var id = 0; id < 64; id++) {
      if (used.add(id)) return QueryVariable(id);
    }
    throw ArgumentError('Native queries support at most 64 variables');
  }

  Object? term(Object? value) {
    if (value is! clj.Symbol) return value;
    final name = value.toString();
    if (name == '_') return fresh();
    if (!name.startsWith('?')) {
      throw ArgumentError('Query variables must start with ? (or use _)');
    }
    return variables.putIfAbsent(name, fresh);
  }

  final compiled = <(QueryClause, bool)>[
    for (final row in clauses)
      (
        QueryClause(term(row[0]) as Object, row[1] as Object, term(row[2])),
        row.length == 3 || row[3] as bool,
      ),
  ];
  if (compiled.isEmpty || !compiled.any((clause) => clause.$2)) {
    throw ArgumentError('A query must project at least one clause');
  }
  return DatafriendQuery(compiled);
}

Object? _fieldName(Object? attribute) => switch (attribute) {
  null => null,
  Attribute a => a.wireName,
  int id when id > 0 && id <= 0xffffffff => attributeNames[id] ?? id,
  String name => name,
  _ => throw ArgumentError('Expected Attribute, name, or nonzero uint32 ID'),
};

/// Owns a query subscription for this widget's lifetime. Equivalent inline query
/// descriptions reuse the subscription. Edits belong in event callbacks, never
/// in [builder]; notifications invalidate caches and schedule a Flutter rebuild.
class DatafriendBuilder extends StatefulWidget {
  const DatafriendBuilder({
    super.key,
    required this.database,
    required this.query,
    required this.builder,
    this.orderBy,
    this.thenBy,
  });

  final NativeStore database;
  final DatafriendQuery query;
  final Object? orderBy, thenBy;
  final Widget Function(BuildContext context, DatafriendRows view) builder;

  @override
  State<DatafriendBuilder> createState() => _DatafriendBuilderState();
}

class _DatafriendBuilderState extends State<DatafriendBuilder> {
  late DatafriendQuery _query;
  DatafriendView? _subscription;
  DatafriendRows? _rows;

  void _subscribe() {
    _query = _copyQuery(this.widget.query);
    final subscription = this.widget.database.subscribe(
      _query,
      onChanged: _changed,
    );
    try {
      _rows = DatafriendRows._(
        this.widget.database,
        subscription.result(),
        _fieldName(this.widget.orderBy),
        _fieldName(this.widget.thenBy),
      );
      _subscription = subscription;
    } catch (_) {
      subscription.close();
      rethrow;
    }
  }

  void _changed() {
    final changes = _subscription!.changes;
    if (!changes.reset &&
        !changes.membershipChanged &&
        changes.entities.isEmpty &&
        changes.attributes.isEmpty) {
      return;
    }
    _rows!._invalidate(changes);
    setState(() {});
  }

  void _release() {
    _subscription?.onChanged = null;
    _rows?._close();
    _subscription?.close();
    _rows = null;
    _subscription = null;
  }

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(DatafriendBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(this.widget.database, oldWidget.database) ||
        !_sameQuery(_query, this.widget.query)) {
      _release();
      _subscribe();
    } else if (this.widget.orderBy != oldWidget.orderBy ||
        this.widget.thenBy != oldWidget.thenBy) {
      _rows!._sort(
        _fieldName(this.widget.orderBy),
        _fieldName(this.widget.thenBy),
      );
    }
  }

  @override
  Widget build(BuildContext context) => this.widget.builder(context, _rows!);

  @override
  void dispose() {
    _release();
    super.dispose();
  }
}

/// Read-only, live entity accessors into a shared native query result. Owned by
/// DatafriendBuilder; do not retain the view after unmount or a query change.
/// Missing sort fields come last; entity ID breaks ties. Only projected fields
/// are readable. Values decode lazily and are cached until their entity changes.
final class DatafriendRows extends ListBase<DatafriendEntity> {
  DatafriendRows._(this._database, this._result, this._orderBy, this._thenBy);

  final NativeStore _database;
  final DatafriendResult _result;
  Object? _orderBy, _thenBy;
  DatafriendEntityIds? _ids;
  final Map<int, DatafriendEntity> _entities = {};
  bool _closed = false;

  void _check() {
    if (_closed) throw StateError('Datafriend builder view is closed');
  }

  DatafriendEntityIds get _ordered {
    _check();
    return _ids ??= _result.entities(orderBy: _orderBy, thenBy: _thenBy);
  }

  void _dropOrdering() {
    _ids?.close();
    _ids = null;
  }

  void _sort(Object? orderBy, Object? thenBy) {
    _orderBy = orderBy;
    _thenBy = thenBy;
    _dropOrdering();
  }

  void _invalidate(DatafriendChanges changes) {
    if (changes.reset) {
      for (final entity in _entities.values) {
        entity._values.clear();
      }
      _entities.clear();
    } else {
      for (final id in changes.entities) {
        _entities.remove(id)?._values.clear();
      }
    }
    if (changes.reset ||
        changes.membershipChanged ||
        changes.attributes.contains(_orderBy) ||
        changes.attributes.contains(_thenBy)) {
      _dropOrdering();
    }
  }

  @override
  int get length => _ordered.length;
  @override
  set length(int value) => throw UnsupportedError('Read-only query view');

  /// Count in the native result without decoding every row in Dart.
  int countWhere(Object attribute, Object? value) {
    _check();
    return _result.countWhere(attribute, value);
  }

  @override
  DatafriendEntity operator [](int index) {
    final id = _ordered[index];
    return _entities.putIfAbsent(id, () => DatafriendEntity._(this, id));
  }

  @override
  void operator []=(int index, DatafriendEntity value) =>
      throw UnsupportedError('Read-only query view');

  void _close() {
    _closed = true;
    _dropOrdering();
    _entities.clear();
    _result.close();
  }
}

/// An entity ID and lazy field access, not a copied entity map. Accessors belong
/// to their builder view. Treat decoded byte arrays as read-only.
final class DatafriendEntity {
  DatafriendEntity._(this._view, this.id);
  final DatafriendRows _view;
  final int id;
  final Map<Object, Object?> _values = {};

  /// Names currently visible in this query, including attributes storing null.
  List<Object> get attributes {
    _view._check();
    return _view._result.attributes(id);
  }

  /// Owned triples for the currently projected fields. For selective retraction:
  /// `database.edit(remove: entity.triples)`. Unprojected fields are not included.
  List<Triple> get triples => List.unmodifiable([
    for (final attribute in attributes) Triple(id, attribute, this[attribute]),
  ]);

  /// Delete this whole database entity, including fields outside this query.
  /// Like every edit, blocks until affected results and notifications are current.
  void delete() {
    _view._check();
    _view._database.deleteEntity(id);
  }

  Object? field(Object attribute) => this[attribute];

  Object? operator [](Object attribute) {
    final name = _fieldName(attribute)!;
    _view._check();
    // A retained accessor always uses the current cache for this entity.
    final current = _view._entities.putIfAbsent(id, () => this);
    return current._values.putIfAbsent(
      name,
      () => _view._result.value(id, name),
    );
  }
}

// Capture mutable lists/byte literals so inline query comparison is structural,
// including when callers rebuild or mutate a description in place.
DatafriendQuery _copyQuery(DatafriendQuery query) => query.all
    ? const DatafriendQuery.all()
    : DatafriendQuery(
        List.unmodifiable([
          for (final (clause, include) in query.clauses)
            (
              QueryClause(
                clause.entity is int
                    ? Entity(clause.entity as int)
                    : clause.entity,
                clause.attribute,
                clause.value is Uint8List
                    ? Uint8List.fromList(clause.value as Uint8List)
                    : clause.value,
              ),
              include,
            ),
        ]),
      );

bool _sameTerm(Object? a, Object? b) => a is QueryVariable && b is QueryVariable
    ? a.index == b.index
    : a is Uint8List && b is Uint8List
    ? listEquals(a, b)
    : a == b;

bool _sameQuery(DatafriendQuery a, DatafriendQuery b) {
  if (a.all != b.all || a.clauses.length != b.clauses.length) {
    return false;
  }
  for (var i = 0; i < a.clauses.length; i++) {
    final (x, includeX) = a.clauses[i];
    final (y, includeY) = b.clauses[i];
    final entityY = y.entity is int ? Entity(y.entity as int) : y.entity;
    if (includeX != includeY ||
        !_sameTerm(x.entity, entityY) ||
        x.attribute != y.attribute ||
        !_sameTerm(x.value, y.value)) {
      return false;
    }
  }
  return true;
}
