import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/v2_import.dart';
import 'package:cljd_icare/cljd-out/icare/migrate-v2.dart' as migration;

const library = String.fromEnvironment(
  'DATAFRIEND_LIBRARY',
  defaultValue: '/tmp/icare-native-datafriend/libdatafriend.dylib',
);

void main() {
  late Directory dir;
  late IcareStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-native-');
    store = IcareStore('${dir.path}/owner', 'test', libraryPath: library);
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });
  DatafriendQuery ofKind(String kind) => DatafriendQuery([
    (QueryClause(const QueryVariable(0), Attribute.kind, kind), true),
  ]);
  DatafriendQuery preference(String key) => DatafriendQuery([
    (const QueryClause(QueryVariable(0), Attribute.kind, 'preference'), false),
    (QueryClause(const QueryVariable(0), Attribute.id, key), true),
  ]);
  DatafriendQuery preferencesFor(String owner) => DatafriendQuery([
    (const QueryClause(QueryVariable(0), Attribute.kind, 'preference'), false),
    (QueryClause(const QueryVariable(0), Attribute.owner, owner), true),
  ]);
  void reopen() {
    store.close();
    store = IcareStore('${dir.path}/owner', 'test', libraryPath: library);
  }

  test(
    'live stroke appends publish every point with bounded chunks and survive reopen',
    () {
      final writer = store.beginStroke('home', 'highlighter-yellow', .1, 10);
      final expected = <double>[.1, 10];
      expect(store.strokePoints(writer.id), expected);
      final parts = store.database.subscribe(
        DatafriendQuery([
          (
            const QueryClause(QueryVariable(0), Attribute.kind, 'stroke-part'),
            false,
          ),
          (
            QueryClause(const QueryVariable(0), Attribute.parent, writer.id),
            false,
          ),
          (
            const QueryClause(
              QueryVariable(0),
              Attribute.points,
              QueryVariable(1),
            ),
            true,
          ),
        ]),
      );
      var updates = 0;
      parts.onChanged = () => updates++;
      for (var i = 1; i <= 300; i++) {
        final x = .1 + i / 10000, y = 10 + i / 10;
        writer.append(x, y);
        expected.addAll([x, y]);
        expect(store.strokePoints(writer.id), expected);
      }
      expect(updates, 300);
      writer.finish();
      expect(store.ids(store.strokesQuery()), [writer.id]);
      final blobs = store
          .facts()
          .where((t) => t.attribute == 'points')
          .map((t) => t.value as Uint8List);
      expect(blobs, hasLength(3));
      expect(blobs.every((blob) => blob.length <= 2048), isTrue);
      parts.close();
      reopen();
      expect(store.strokePoints(writer.id), expected);
      store.eraseStrokes([writer.id]);
      expect(store.ids(ofKind('stroke-part')), isEmpty);
    },
  );

  test(
    'transforms publish all chunks atomically and preserve stroke identity',
    () {
      final writer = store.beginStroke('home', 'red', .1, 10);
      for (var i = 1; i < 300; i++) {
        writer.append(.1 + i / 1000, 10 + i.toDouble());
      }
      writer.finish();
      final original = store.strokePoints(writer.id);
      final ids = store.ids(ofKind('stroke-part')).toSet();
      final moved = [
        for (var i = 0; i < original.length; i++)
          original[i] + (i.isEven ? .2 : 42.0),
      ];
      final view = store.database.subscribe(
        DatafriendQuery([
          (
            QueryClause(const QueryVariable(0), Attribute.parent, writer.id),
            false,
          ),
          (
            const QueryClause(
              QueryVariable(0),
              Attribute.points,
              QueryVariable(1),
            ),
            true,
          ),
        ]),
      );
      var publications = 0;
      view.onChanged = () {
        publications++;
        expect(store.strokePoints(writer.id), moved);
      };
      store.updateStrokePoints(writer.id, moved);
      expect(publications, 1);
      view.close();
      expect(store.ids(ofKind('stroke-part')).toSet(), ids);
      expect(store.read(writer.id, 'color'), 'red');
      expect(store.read(writer.id, 'page'), 'home');
      expect(
        () => store.updateStrokePoints(writer.id, [1]),
        throwsArgumentError,
      );
      expect(
        () => store.updateStrokePoints(writer.id, [double.nan, 1]),
        throwsArgumentError,
      );
      expect(
        () => store.updateStrokePoints(writer.id, [1, 2]),
        throwsArgumentError,
      );
      expect(store.strokePoints(writer.id), moved);
      reopen();
      expect(store.strokePoints(writer.id), moved);
      store.eraseStrokes([writer.id]);
      store.updateStrokePoints(writer.id, original);
      expect(store.ids(ofKind('stroke-part')), isEmpty);
      expect(store.ids(store.strokesQuery()), isEmpty);
    },
  );

  test(
    'main-list migration and daily policy preserve independent membership',
    () {
      const day = '2031-04-17';
      store.database.edit(add: [Triple(0, Attribute.schemaVersion, 5)]);
      final current = store.addTask('Current', day);
      final other = store.addTask('Other', '2031-04-18');
      final ink = store.addStroke('calendar/$day', 'red', [.5, 200.0]);
      final otherInk = store.addStroke('calendar/2031-04-18', 'blue', [
        .5,
        300.0,
      ]);
      final home = store.addStroke('home', 'green', [.5, 400.0]);
      store.ensureAddRow(day);
      store.upgradeCalendar(day);
      expect(store.version, IcareStore.currentVersion);
      expect(store.read(current, 'inMainList'), true);
      expect(store.read(other, 'inMainList'), false);
      expect(store.read(ink, 'inMainList'), true);
      expect(store.read(otherInk, 'inMainList'), false);
      expect(store.read(home, 'inMainList'), false);
      expect(store.strokePoints(ink), [.5, 200.0]);
      store.set(other, 'inMainList', true);
      store.set(current, 'inMainList', false);
      store.set(otherInk, 'inMainList', true);
      store.ensureMainListDay(day);
      reopen();
      store.ensureMainListDay(day);
      expect(store.read(current, 'inMainList'), false);
      expect(store.read(other, 'inMainList'), true);
      expect(store.read(otherInk, 'inMainList'), true);
      final added = store.addTask('New current', day);
      expect(store.read(added, 'inMainList'), true);
      final later = store.addTask('Later', '2031-04-19');
      expect(store.read(later, 'inMainList'), false);
      store.ensureMainListDay('2031-04-18');
      expect(store.read(added, 'inMainList'), false);
      expect(store.read(other, 'inMainList'), true);
      expect(store.read(ink, 'inMainList'), false);
      expect(store.read(otherInk, 'inMainList'), true);
      expect(store.read(home, 'inMainList'), false);
      expect(store.read(current, 'title'), 'Current');
    },
  );

  test('typed tasks persist, reorder atomically and stay deleted', () {
    store.initialize();
    final a = store.addTask('Walk 🌳');
    final b = store.addTask('Water plants');
    store.toggleTask(a);
    store.editTask(b, 'Water 🌱');
    store.reorderTasks(2, 0);
    expect(store.ids(store.tasksQuery(), 'order').first, b);
    reopen();
    expect(store.version, IcareStore.currentVersion);
    expect(store.read(a, 'done'), true);
    expect(store.read(b, 'title'), 'Water 🌱');
    store.editTask(a, '');
    reopen();
    expect(store.read(a, 'title'), isNull);
    expect(store.ids(store.tasksQuery()).length, 2);
    expect(() => store.initialize(), throwsStateError);
  });

  test('large drawings round-trip across native chunks and erase fully', () {
    store.initialize();
    final points = List<double>.generate(
      30000,
      (i) => i.isEven ? .3125 : 1200.5,
    );
    final stroke = store.addStroke('home', 'red', points);
    expect(store.ids(ofKind('stroke-part')).length, 4);
    reopen();
    expect(store.strokePoints(stroke), points);
    store.eraseStrokes([stroke]);
    expect(store.ids(store.strokesQuery()), isEmpty);
    expect(store.ids(ofKind('stroke-part')), isEmpty);
    expect(store.version, IcareStore.currentVersion);
    expect(() => store.addStroke('home', 'red', [1]), throwsArgumentError);
  });

  test('friend deletion preserves settings and unrelated drawings', () {
    store.initialize();
    final key = List.filled(64, 'a').join();
    final friend = store.addFriend(key);
    store.moveFriends([
      [friend, 42, 89],
    ]);
    store.renameFriend(friend, 'Alice');
    store.chooseAsset(friend, 'heart.gif');
    store.expand(friend);
    store.toggleLike('friend-task', key);
    store.reorderFriendTasks(key, ['friend-task', 'other-task'], 0, 2);
    final pref = store.ids(preference('friend-task')).single;
    expect(store.read(pref, 'liked'), true);
    expect(store.read(pref, 'order'), 1);
    store.addStroke(key, 'blue', [.1, 100, .2, 200]);
    final home = store.addStroke('home', 'black', [.1, 100]);
    reopen();
    expect(store.read(friend, 'x'), 42.0);
    expect(store.read(friend, 'asset'), 'heart.gif');
    store.removeFriend(friend);
    expect(store.expandedId, 0);
    expect(store.version, IcareStore.currentVersion);
    expect(store.ids(store.strokesQuery()), [home]);
    expect(store.ids(preferencesFor(key)), isEmpty);
    expect(store.ids(ofKind('stroke-part')).length, 1);
  });

  test('failed native transaction cannot partially change fields', () {
    store.initialize();
    final task = store.addTask('Keep me');
    expect(
      () => store.database.edit(
        add: [
          Triple(task, 'title', 'Must not commit'),
          Triple(task, 'unknown-icare-attribute', true),
        ],
      ),
      throwsStateError,
    );
    expect(store.read(task, 'title'), 'Keep me');
    expect(
      () => store.database.edit(add: [Triple(task, 'title', Uint8List(70000))]),
      throwsStateError,
    );
    expect(store.read(task, 'title'), 'Keep me');
  });

  test('real ClojureDart importer preserves v2 records and creates backup', () {
    final records = <String, String>{
      ':global/config':
          '{:config/todo-list-order ["t" :add-task-task] :config/current-screen :pages :config/dot-color :red :config/expanded-querido "f" :config/animated-assets ["star.gif" "heart.gif"]}',
      '"t"': '{:task/title "Walk 🌳" :task/completed true}',
      ':add-task-task':
          '{:task/title "" :task/completed false :task/is-add-task? true}',
      '"f"':
          '{:querido/name "Alice" :querido/asset "heart.gif" :querido/pub-key "${List.filled(64, 'a').join()}" :position/x 12.5 :position/y 34.5 :querido/task-order ["remote"]}',
      '"s"':
          '{:stroke/screen :home :stroke/color :blue :stroke/points [0.25 100.5 0.5 200.0]}',
      '"remote"': '{:like/liked true}',
    };
    store.database.edit(
      add: [
        Triple(0, 'app/initialized', true),
        Triple(0, 'document/ack', 2),
        for (final (i, entry) in records.entries.indexed) ...[
          Triple(i + 1, 'kind', 'icare/entity-v1'),
          Triple(i + 1, 'id', entry.key),
          Triple(i + 1, 'part', 0),
          Triple(
            i + 1,
            'document/state',
            Uint8List.fromList(utf8.encode(entry.value)),
          ),
        ],
      ],
    );
    migration.import$BANG_(store, '${dir.path}/owner');
    expect(store.version, IcareStore.currentVersion);
    expect(File('${dir.path}/owner-v2-backup/data.mdb').existsSync(), true);
    expect(store.facts().any((t) => t.attribute == 'document/state'), false);
    final tasks = store.ids(store.tasksQuery(), 'order');
    expect(tasks.length, 1);
    expect(store.read(tasks.first, 'title'), 'Walk 🌳');
    expect(store.read(tasks.first, 'done'), true);
    final friend = store.ids(store.friendsQuery()).single;
    expect(store.read(friend, 'x'), 12.5);
    expect(store.expandedId, friend);
    expect(store.strokePoints(store.ids(store.strokesQuery()).single), [
      .25,
      100.5,
      .5,
      200.0,
    ]);
    final pref = store.ids(preference('remote')).single;
    expect(store.read(pref, 'liked'), true);
    expect(store.read(pref, 'order'), 0);
    expect(store.penColor, 'red');
    expect(store.ids(store.assetsQuery()).length, 2);
    reopen();
    expect(store.read(tasks.first, 'title'), 'Walk 🌳');
    expect(() => V2Import(store, '${dir.path}/owner'), throwsStateError);
  });

  test('incomplete legacy chunks fail without changing committed data', () {
    store.database.edit(
      add: [
        Triple(0, 'app/initialized', true),
        Triple(1, 'kind', 'icare/entity-v1'),
        Triple(1, 'id', '"broken"'),
        Triple(1, 'part', 1),
        Triple(1, 'document/state', Uint8List.fromList([123, 125])),
      ],
    );
    expect(store.version, 1);
    expect(
      () => migration.import$BANG_(store, '${dir.path}/owner'),
      throwsFormatException,
    );
    expect(store.version, 1);
    expect(store.read(1, 'part'), 1);
  });
}
