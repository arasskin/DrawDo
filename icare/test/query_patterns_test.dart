import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/datafriend_widgets.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as clj;
import 'package:cljd_icare/datafriend_widgets.dart' as df;

dynamic variable(String name) => clj.symbol.$_invoke$1(name);

void main() {
  testWidgets(
    'inline enum query joins entities and reacts to filter membership changes',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-joins-');
      final store = IcareStore(
        dir.path,
        'test',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final db = store.database;
      db.edit(
        add: [
          Triple(1, Attribute.kind, 'task'),
          Triple(1, Attribute.title, 'Alpha'),
          Triple(1, Attribute.done, false),
          Triple(1, Attribute.order, 2),
          Triple(1, Attribute.owner, const Entity(20)),
          Triple(2, Attribute.kind, 'task'),
          Triple(2, Attribute.title, 'Beta'),
          Triple(2, Attribute.done, false),
          Triple(2, Attribute.order, 1),
          Triple(2, Attribute.owner, const Entity(21)),
          Triple(20, Attribute.team, const Entity(30)),
          Triple(21, Attribute.team, const Entity(31)),
          Triple(30, Attribute.name, 'Design'),
          Triple(31, Attribute.name, 'Engineering'),
        ],
      );
      var builds = 0;
      late DatafriendRows current;
      List<List<Object?>> patterns() => [
        [variable('?task'), Attribute.kind, 'task', false],
        [variable('?task'), Attribute.done, false, false],
        [variable('?task'), Attribute.owner, variable('?owner'), false],
        [variable('?owner'), Attribute.team, variable('?team'), false],
        [variable('?team'), Attribute.name, 'Design', false],
        [variable('?task'), Attribute.title, variable('?title')],
        [variable('?task'), Attribute.order, variable('?order')],
      ];
      Future<void> show() => tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: df.widget(store, patterns(), (dynamic rows) {
            current = rows as DatafriendRows;
            builds++;
            return Text(
              current.map((row) => row.field(Attribute.title)).join(','),
            );
          }, orderBy: Attribute.order),
        ),
      );
      try {
        await show();
        expect(find.text('Alpha'), findsOneWidget);
        expect(current.single.attributes, unorderedEquals(['title', 'order']));
        final initial = builds;
        db.edit(add: [Triple(20, Attribute.y, 100)]);
        await tester.pump();
        expect(builds, initial);
        // A join predicate changes even though no projected task field changed.
        db.edit(add: [Triple(21, Attribute.team, const Entity(30))]);
        await tester.pump();
        expect(find.text('Beta,Alpha'), findsOneWidget);
        db.edit(add: [Triple(1, Attribute.done, true)]);
        await tester.pump();
        expect(find.text('Beta'), findsOneWidget);
        final previous = current;
        await show(); // New inline symbols and lists still describe the same query.
        expect(identical(current, previous), true);
        db.edit(add: [Triple(30, Attribute.name, 'Research')]);
        await tester.pump();
        expect(current, isEmpty);
        db.edit(add: [Triple(30, Attribute.name, 'Design')]);
        await tester.pump();
        expect(find.text('Beta'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        expect(() => current.length, throwsStateError);
        db.edit(add: [Triple(2, Attribute.title, 'After unmount')]);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  test(
    'query marshalling preserves variable identities, literals and native query objects',
    () {
      final query = df.query([
        [const QueryVariable(0), Attribute.kind, 'task', false],
        [variable('?task'), Attribute.title, '?literal'],
        [variable('?task'), Attribute.done, variable('_')],
        [variable('?other'), Attribute.done, variable('_')],
      ]);
      final clauses = query.clauses;
      expect((clauses[0].$1.entity as QueryVariable).index, 0);
      final task = (clauses[1].$1.entity as QueryVariable).index;
      expect(task, isNot(0));
      expect((clauses[2].$1.entity as QueryVariable).index, task);
      expect(clauses[1].$1.value, '?literal');
      final wildA = (clauses[2].$1.value as QueryVariable).index;
      final wildB = (clauses[3].$1.value as QueryVariable).index;
      expect(
        {
          0,
          task,
          (clauses[3].$1.entity as QueryVariable).index,
          wildA,
          wildB,
        }.length,
        5,
      );
      expect(identical(df.query(query), query), true);
      expect(
        () => df.query([
          [variable('?task'), 'title', variable('?title')],
        ]),
        throwsArgumentError,
      );
      expect(
        () => df.query([
          [variable('?task'), Attribute.title],
        ]),
        throwsArgumentError,
      );
      expect(
        () => df.query([
          [variable('?task'), Attribute.title, variable('?title'), 'bad'],
        ]),
        throwsArgumentError,
      );
      expect(
        () => df.query([
          [variable('?task'), Attribute.title, variable('?title'), false],
        ]),
        throwsArgumentError,
      );
      expect(
        () => df.query(
          List.generate(65, (i) => [variable('?v$i'), Attribute.title, 'x']),
        ),
        throwsArgumentError,
      );
    },
  );
}
