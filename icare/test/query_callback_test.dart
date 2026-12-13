import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/datafriend_widgets.dart';
import 'package:cljd_icare/datafriend_widgets.dart' as df;

void main() {
  testWidgets(
    'query callback builds initially, reacts selectively to imports and releases on unmount',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-callback-');
      const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
      final store = IcareStore(
        '${dir.path}/owner',
        'test',
        libraryPath: library,
      );
      final remote = NativeStore.open(
        '${dir.path}/remote',
        libraryPath: library,
      );
      late DatafriendRows current;
      var builds = 0;
      try {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: df.widget(
              store,
              const DatafriendQuery([
                (QueryClause(1, Attribute.title, QueryVariable(0)), true),
              ]),
              (dynamic rows) {
                current = rows as DatafriendRows;
                builds++;
                return Text(
                  current.isEmpty ? '' : current.single['title'] as String,
                );
              },
            ),
          ),
        );
        final initial = builds;
        expect(initial, 1);
        store.set(2, 'title', 'Unrelated');
        store.set(1, 'done', true);
        await tester.pump();
        expect(builds, initial);
        remote.edit(add: [Triple(1, 'title', 'From a friend')]);
        store.database.importFacts(remote.exportFacts());
        await tester.pump();
        expect(find.text('From a friend'), findsOneWidget);
        expect(builds, initial + 1);
        await tester.pumpWidget(const SizedBox());
        expect(() => current.length, throwsStateError);
        store.set(1, 'title', 'After unmount');
        expect(builds, initial + 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        remote.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
