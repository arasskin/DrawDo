import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/task_checkbox.dart';

void main() {
  testWidgets(
    'first repeat selection animates without replacing the checkbox',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync(
        'icare-repeat-transition-',
      );
      final store = IcareStore(
        dir.path,
        'repeat-transition',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final day = IcareStore.today();
      final id = store.addTask('Read', day);
      TaskCheckboxPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<TaskCheckboxPainter>()
          .single;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: StoredTaskCheckbox(
                store: store,
                taskId: id,
                checked: true,
                eraseContext: 'my-list',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final checkbox = tester.element(find.byType(TaskCheckbox));
        expect(painter().repeatProgress, 0);
        expect(painter().progress, 1);
        store.setRepeatWeekdays(id, 127);
        await tester.pump();
        expect(
          identical(tester.element(find.byType(TaskCheckbox)), checkbox),
          isTrue,
        );
        expect(painter().repeatProgress, 0);
        await tester.pump(const Duration(milliseconds: 120));
        final partial = painter().repeatProgress!;
        expect(partial, inExclusiveRange(0, 1));
        expect(painter().progress, 1, reason: 'The tick must stay in place');
        // Changing the weekday selection while repeating must not restart it.
        store.setRepeatWeekdays(id, 31);
        await tester.pump();
        expect(painter().repeatProgress, partial);
        await tester.pump(const Duration(milliseconds: 60));
        expect(painter().repeatProgress!, greaterThan(partial));
        // Reversing mid-transition continues from its current shape.
        final beforeReverse = painter().repeatProgress!;
        store.setRepeatWeekdays(id, 0);
        await tester.pump();
        expect(painter().repeatProgress, beforeReverse);
        await tester.pump(const Duration(milliseconds: 120));
        expect(painter().repeatProgress!, inExclusiveRange(0, beforeReverse));
        await tester.pumpAndSettle();
        expect(painter().repeatProgress, 0);
        expect(painter().progress, 1);
        store.setRepeatWeekdays(id, 127);
        await tester.pumpAndSettle();
        expect(painter().repeatProgress, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'settled repeat icons mount without an entrance and respect reduced motion',
    (tester) async {
      Widget app(bool repeating, {bool reduced = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Center(child: TaskCheckbox(repeating: repeating)),
        ),
      );
      TaskCheckboxPainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<TaskCheckboxPainter>()
          .single;
      await tester.pumpWidget(app(true));
      expect(painter().repeatProgress, 1);
      await tester.pumpWidget(app(false, reduced: true));
      await tester.pump();
      expect(painter().repeatProgress, 0);
      await tester.pumpWidget(app(true, reduced: true));
      await tester.pump();
      expect(painter().repeatProgress, 1);
    },
  );
}
