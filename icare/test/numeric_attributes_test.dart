import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/datafriend_widgets.dart' as df;

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';

void main() {
  test(
    'unknown uint32 attributes survive reads, both exports, imports and reopen',
    () {
      final dir = Directory.systemTemp.createTempSync('numeric-attributes-');
      var store = NativeStore.open('${dir.path}/owner', libraryPath: library);
      final replica = NativeStore.open(
        '${dir.path}/replica',
        libraryPath: library,
      );
      const unknown = 0xffffffff;
      try {
        final view = store.subscribe(
          const DatafriendQuery([
            (QueryClause(QueryVariable(0), unknown, QueryVariable(1)), true),
          ]),
        );
        final result = view.result();
        try {
          var notifications = 0;
          view.onChanged = () => notifications++;
          store.edit(
            add: [Triple(1, unknown, 42), Triple(1, Attribute.title, 'Known')],
          );
          expect(notifications, 1);
          expect(result.changes.attributes, contains(unknown));
          expect(result.attributes(1), [unknown]);
          expect(result.value(1, unknown), 42);
          expect(view.single.attribute, unknown);
          expect(view.get(1, unknown)!.value, 42);
          expect(result.findEntity(unknown, 42), 1);
          expect(result.countWhere(unknown, 42), 1);
          final ordered = result.entities(orderBy: unknown);
          expect(ordered.toList(), [1]);
          ordered.close();
          replica.importEntities(store.exportEntities());
          expect(replica.read(1, unknown), 42);
          expect(replica.read(1, Attribute.title), 'Known');
          replica.importFacts(store.exportFacts());
          expect(replica.read(1, unknown), 42);
          replica.deleteEntity(1);
          expect(replica.read(1, unknown), isNull);
        } finally {
          result.close();
          view.close();
        }
        store.close();
        store = NativeStore.open('${dir.path}/owner', libraryPath: library);
        expect(store.read(1, unknown), 42);
        expect(() => store.edit(add: [Triple(1, 0, true)]), throwsArgumentError);
        expect(
          () => store.edit(add: [Triple(1, 0x100000000, true)]),
          throwsArgumentError,
        );
      } finally {
        store.close();
        replica.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'widget queries and change invalidation accept attributes outside the enum',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('numeric-widget-');
      final store = IcareStore(dir.path, 'test', libraryPath: library);
      const field = 0x81234567;
      try {
        store.database.edit(add: [Triple(1, field, 'before')]);
        await tester.pumpWidget(
          MaterialApp(
            home: df.widget(store, [
              [const QueryVariable(0), field, const QueryVariable(1)],
            ], (rows) => Text('${rows.single[field]}')),
          ),
        );
        expect(find.text('before'), findsOneWidget);
        store.database.edit(add: [Triple(1, field, 'after')]);
        await tester.pump();
        expect(find.text('after'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
