import 'dart:io';
import 'package:cljd_icare/task_actions.dart';
import 'package:cljd_icare/keyboard_swipe_dismiss.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

void main() {
  for (final calendar in [false, true]) {
    testWidgets(
      'adder saves once on keyboard dismissal (calendar: $calendar)',
      (tester) async {
        tester.view.physicalSize = const Size(400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final dir = Directory.systemTemp.createTempSync('icare-dismiss-add-');
        final store = IcareStore(
          dir.path,
          'dismiss-add',
          libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
        );
        final date = calendar ? '2028-02-29' : IcareStore.today();
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: KeyboardSwipeDismiss(
                  child: Column(
                    children: [
                      const TextField(key: ValueKey('other-editor')),
                      Expanded(
                        child: tasks.day_view(store, date, calendar) as Widget,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final entry = find.descendant(
            of: find.byType(AddTaskTextField),
            matching: find.byType(TextField),
          );
          final addId = store.ensureAddRow(date);
          var count = 0;
          for (final way in ['tap', 'swipe', 'system', 'focus']) {
            await tester.showKeyboard(entry);
            tester.view.viewInsets = const FakeViewPadding(bottom: 300);
            await tester.pump();
            await tester.enterText(entry, 'Saved via $way');
            await tester.pump();
            expect(store.ids(store.tasksQuery(date)), hasLength(count));
            if (way == 'tap') {
              await tester.tapAt(const Offset(350, 600));
            } else if (way == 'swipe') {
              await tester.dragFrom(
                const Offset(350, 500),
                const Offset(0, -45),
              );
            } else if (way == 'system') {
              // Keyboard disappears while the field is still focused.
              expect(
                tester.widget<TextField>(entry).focusNode!.hasFocus,
                isTrue,
              );
              tester.view.viewInsets = const FakeViewPadding();
            } else {
              await tester.tap(find.byKey(const ValueKey('other-editor')));
            }
            await tester.pumpAndSettle();
            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            count++;
            final ids = store.ids(store.tasksQuery(date));
            expect(ids, hasLength(count));
            expect(
              ids.where((id) => store.read(id, 'title') == 'Saved via $way'),
              hasLength(1),
            );
            expect(store.read(addId, 'title'), '');
            expect(tester.widget<TextField>(entry).controller!.text, '');
          }
          await tester.showKeyboard(entry);
          await tester.enterText(entry, '   ');
          await tester.tapAt(const Offset(350, 600));
          await tester.pumpAndSettle();
          expect(store.ids(store.tasksQuery(date)), hasLength(count));
          expect(store.read(addId, 'title'), '');
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          store.close();
          dir.deleteSync(recursive: true);
        }
      },
    );
  }
}
