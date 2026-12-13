// Upgrade-only reader for the short-lived EDN record format. Never used by UI,
// editing or sync. Keep the original native database as a rollback backup.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'icare_store.dart';

final class V2Import {
  V2Import(this.target, String ownerDirectory) {
    if (target.version > 2) throw StateError('Already migrated');
    old = target.facts();
    target.flush();
    final backup = Directory('$ownerDirectory-v2-backup');
    if (!backup.existsSync()) {
      backup.createSync(recursive: true);
      File('$ownerDirectory/data.mdb').copySync('${backup.path}/data.mdb');
    }
  }
  final IcareStore target;
  late final List<Triple> old;
  final List<Triple> _add = [];
  final Map<String, int> _ids = {};
  String records() {
    final rows = <int, Map<Object, Object?>>{};
    for (final t in old) {
      (rows[t.entity] ??= {})[t.attribute] = t.value;
    }
    final records = <String, Map<int, Uint8List>>{};
    for (final row in rows.values) {
      if (row['kind'] != 'icare/entity-v1') continue;
      (records[row['id'] as String] ??= {})[row['part'] as int] =
          row['document/state'] as Uint8List;
    }
    final entries = <String>[];
    for (final record in records.entries) {
      final bytes = BytesBuilder();
      for (var i = 0; i < record.value.length; i++) {
        final chunk = record.value[i];
        if (chunk == null) throw const FormatException('Incomplete old record');
        bytes.add(chunk);
      }
      entries.add('${record.key} ${utf8.decode(bytes.takeBytes())}');
    }
    return '{${entries.join(' ')}}';
  }

  int _id(String key) => _ids.putIfAbsent(key, target.database.newEntity);
  void task(String key, String title, bool done, int order, bool addRow) {
    _add.addAll(
      IcareStore.taskFacts(_id(key), key, title, done, order, addRow),
    );
  }

  void friend(
    String key,
    String name,
    String asset,
    String owner,
    double x,
    double y,
  ) => _add.addAll(
    IcareStore.friendFacts(_id(key), key, name, asset, owner, x, y),
  );
  void stroke(
    String key,
    String screen,
    String color,
    Iterable<dynamic> points,
  ) => _add.addAll(
    target.strokeFacts(
      _id(key),
      key,
      screen == 'my-list' ? 'calendar/${IcareStore.today()}' : screen,
      color,
      points,
    ),
  );
  void preference(String key, String owner, bool liked, int order) =>
      _add.addAll(
        target.preferenceFacts(
          _id('preference:$key'),
          key,
          owner,
          liked,
          order,
        ),
      );
  void finish(String color, String? expandedKey, Iterable<dynamic> assets) {
    _add.addAll(
      IcareStore.settingsFacts(
        color: color,
        expanded: expandedKey == null ? 0 : _ids[expandedKey] ?? 0,
      ),
    );
    _add.addAll(target.assetFacts(assets.cast<String>()));
    target.database.edit(remove: old, add: _add);
    target.flush();
  }
}
