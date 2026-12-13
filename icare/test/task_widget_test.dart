import 'dart:io';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/task_actions.dart';
import 'package:flutter/material.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/shared.dart'
    as friends;
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

void main() {
  testWidgets(
    'each edit publishes immediately while caret and composing state survive query echoes',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-live-edit-');
      final store = IcareStore(
        dir.path,
        'live-edit',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final id = store.addTask('Original');
      final published = <String>[];
      final observer = store.database.subscribe(
        DatafriendQuery([
          (QueryClause(id, Attribute.title, const QueryVariable(0)), true),
        ]),
      );
      observer.onChanged = () =>
          published.add(store.read(id, 'title') as String);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: tasks.task_row(store, id, 0) as Widget),
          ),
        );
        await tester.tap(find.byType(TaskActionTextField));
        await tester.pump();
        final controller = tester
            .widget<TextField>(find.byType(TextField))
            .controller;
        const values = [
          TextEditingValue(
            text: 'OOriginal',
            selection: TextSelection.collapsed(offset: 1),
          ),
          TextEditingValue(
            text: 'OñOriginal',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 1, end: 2),
          ),
          TextEditingValue(
            text: '',
            selection: TextSelection.collapsed(offset: 0),
          ),
          TextEditingValue(
            text: 'Replacement',
            selection: TextSelection.collapsed(offset: 3),
          ),
        ];
        for (final value in values) {
          tester.testTextInput.updateEditingValue(value);
          expect(store.read(id, 'title'), value.text);
          expect(store.read(id, 'kind'), 'task');
          await tester.pump();
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller,
            same(controller),
          );
          expect(controller!.value, value);
          expect(tester.testTextInput.isVisible, isTrue);
        }
        expect(published, values.map((v) => v.text).toList());
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        observer.close();
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'adder drafts publish per character and restore without creating tasks until Return',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-live-draft-');
      final store = IcareStore(
        dir.path,
        'live-draft',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final date = IcareStore.today();
      final id = store.ensureAddRow(date);
      Widget app() => MaterialApp(
        home: Scaffold(body: tasks.add_row(store, date, id, 0) as Widget),
      );
      try {
        await tester.pumpWidget(app());
        const draft = 'New task';
        for (var i = 1; i <= draft.length; i++) {
          await tester.enterText(find.byType(TextField), draft.substring(0, i));
          expect(store.read(id, 'title'), draft.substring(0, i));
          expect(store.ids(store.tasksQuery()), isEmpty);
          await tester.pump();
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(app());
        expect(find.text(draft), findsOneWidget);
        await tester.showKeyboard(find.byType(TextField));
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(store.read(id, 'title'), '');
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '',
        );
        expect(
          store.read(store.ids(store.tasksQuery()).single, 'title'),
          draft,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'iOS taps position the cursor in task, input, calendar and name fields',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-cursor-');
      final store = IcareStore(
        dir.path,
        'cursor',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      const title = 'One two';
      final date = IcareStore.today();
      store.addTask(title, date);
      final input = store.ensureAddRow(date);
      final name = TextEditingController(text: title);
      try {
        for (final body in <Widget>[
          tasks.day_view(store, date, false) as Widget,
          tasks.day_view(store, date, true) as Widget,
          tasks.add_row(store, date, input, 1) as Widget,
          GestureDetector(
            onHorizontalDragStart: (_) {},
            child: SizedBox(
              width: 200,
              child:
                  friends.home_icon_title(controller: name, enabled: true)
                      as Widget,
            ),
          ),
        ]) {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
          await tester.pump();
          final field = find.byType(TextField).first;
          final editable = find.descendant(
            of: field,
            matching: find.byType(EditableText),
          );
          final controller = tester.widget<EditableText>(editable).controller;
          if (controller.text.isEmpty) {
            await tester.enterText(field, title);
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pump();
          }
          for (final offset in [0, 4, title.length]) {
            final render = tester
                .state<EditableTextState>(editable)
                .renderEditable;
            final caret = render.getLocalRectForCaret(
              TextPosition(offset: offset),
            );
            final point = render.localToGlobal(caret.center);
            await tester.tapAt(point);
            await tester.pump(const Duration(milliseconds: 350));
            expect(
              controller.selection.baseOffset,
              offset,
              reason: 'Tap should position the caret at $offset',
            );
            expect(controller.selection.isCollapsed, isTrue);
          }
          final render = tester
              .state<EditableTextState>(editable)
              .renderEditable;
          final point = render.localToGlobal(
            render.getLocalRectForCaret(const TextPosition(offset: 4)).center,
          );
          await tester.longPressAt(point);
          await tester.pump();
          expect(controller.selection.isValid, isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        name.dispose();
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'real ClojureDart task row edits, reacts to native updates and unmounts',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-row-');
      final store = IcareStore(
        dir.path,
        'test',
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final id = store.addTask('Original');
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: tasks.task_row(store, id, 0) as Widget),
          ),
        );
        expect(find.text('Original'), findsOneWidget);
        final taskStyle = tester
            .widget<TextField>(find.byType(TextField))
            .style!;
        expect(taskStyle.fontFamily, 'CupertinoSystemText');
        expect(taskStyle.fontFamilyFallback, isEmpty);
        await tester.tap(find.byType(IconButton));
        await tester.pump();
        expect(store.read(id, 'done'), true);
        expect(
          tester.widget<TaskCheckbox>(find.byType(TaskCheckbox)).checked,
          isTrue,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).style!.color,
          Colors.black,
        );
        store.editTask(id, 'Changed remotely');
        await tester.pump();
        expect(find.text('Changed remotely'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Edited in UI');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(store.read(id, 'title'), 'Edited in UI');
        await tester.pumpWidget(const SizedBox());
        store.editTask(id, 'After unmount');
        await tester.pump();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        store.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
