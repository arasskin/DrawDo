import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:cljd_icare/friend_view_overlay.dart';
import 'package:cljd_icare/friend_editor.dart';
import 'package:cljd_icare/friend_icons.dart';
import 'package:cljd_icare/instrument_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/datafriend_session.dart';
import 'package:cljd_icare/task_checkbox.dart';
import 'package:cljd_icare/view_state.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/cljd/flutter.dart' as clj;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/todo-list.dart'
    as friends;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/base.dart'
    as home;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/list/base.dart'
    as tasks;

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
dynamic cljMap(Map<String, dynamic> values) =>
    core.apply.$_invoke$2(core.hash_map, [
      for (final entry in values.entries) ...[
        core.keyword.$_invoke$1(entry.key),
        entry.value,
      ],
    ]);

void main() {
  testWidgets(
    'friend panel dismisses on page changes and background taps preserve controls',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetViewInsets);
      var haptics = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') haptics++;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final dir = Directory.systemTemp.createTempSync(
        'icare-friend-navigation-',
      );
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final store = IcareStore(
        '${dir.path}/mine',
        identity.namespace,
        libraryPath: library,
      );
      final session = DataFriend(store, identity, dir.path);
      store.database.edit(add: IcareStore.settingsFacts());
      store.database.edit(
        add: store.assetFacts([
          'star.gif',
          'heart.gif',
          'penguin.webp',
          'fish.webp',
        ]),
      );
      viewState.load('${dir.path}/navigation.json');
      drawing.restore_navigation$BANG_();
      final pages = drawing.page_controller();
      final task = store.addTask('A shared task', IcareStore.today());
      store.ensureMainListDay();
      final friend = store.addFriend(session.myId);
      expect(store.read(friend, 'name'), 'long press');
      store.renameFriend(friend, 'Sam');
      Future<void> settle() async {
        // The friend canvas and animated icons keep ticking while mounted.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: CursorTapSurface(
                child: Stack(
                  children: [
                    PageView(
                      controller: pages,
                      children: [
                        home.view(session) as Widget,
                        const ColoredBox(color: Colors.white),
                      ],
                    ),
                    IgnorePointer(
                      child:
                          drawing.view_for_date(store, IcareStore.today())
                              as Widget,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await settle();
        // The home icon collision layer also consumes drawing geometry. Cover
        // its first streamed point, updates and deletion with the full page.
        final homeInk = store.beginStroke('home', 'blue', .05, 720);
        await tester.pump();
        expect(tester.takeException(), isNull);
        homeInk.append(.1, 735);
        await tester.pump();
        expect(tester.takeException(), isNull);
        homeInk.finish();
        store.eraseStrokes([homeInk.id]);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.dragFrom(const Offset(350, 450), const Offset(0, 150));
        await settle();
        final input = find.byKey(const ValueKey('friend-id-input'));
        expect(input.hitTestable(), findsOneWidget);
        await tester.tap(input);
        await tester.pump();
        expect(tester.testTextInput.isVisible, true);
        tester.view.viewInsets = const FakeViewPadding(bottom: 350);
        await settle();
        await tester.tap(find.text('copy your id'));
        tester.view.viewInsets = const FakeViewPadding();
        await settle();
        expect(tester.testTextInput.isVisible, false);
        expect(input.hitTestable(), findsOneWidget);
        await tester.tap(input);
        await tester.enterText(input, 'unfinished-id');
        await tester.dragFrom(const Offset(350, 700), const Offset(-300, 0));
        await settle();
        expect(pages.page, closeTo(1, .001));
        expect(tester.testTextInput.isVisible, false);
        await tester.dragFrom(const Offset(40, 700), const Offset(300, 0));
        await settle();
        expect(input.hitTestable(), findsNothing);
        await tester.dragFrom(const Offset(350, 450), const Offset(0, 150));
        await settle();
        expect(
          tester.widget<TextField>(input).controller!.text,
          'unfinished-id',
        );
        await tester.tapAt(const Offset(350, 700));
        await settle();
        // Hearts still work, while the expanded name and image are display-only.
        await tester.tapAt(const Offset(150, 280));
        await settle();
        expect(store.expandedId, friend);
        await tester.tap(find.byIcon(Icons.favorite_border));
        await settle();
        expect(store.expandedId, friend);
        expect(find.byIcon(Icons.favorite), findsOneWidget);
        expect(store.read(task, 'done'), false);
        await tester.tapAt(tester.getCenter(find.text('Sam')));
        await settle();
        expect(store.expandedId, 0);
        expect(tester.testTextInput.isVisible, false);

        Finder icon(String asset) => find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is AssetImage &&
              (w.image as AssetImage).assetName == 'assets/animated/$asset',
        );
        await tester.tap(icon('star.gif'));
        await settle();
        expect(store.expandedId, friend);
        await tester.dragFrom(const Offset(350, 550), const Offset(-320, 0));
        await settle();
        expect(store.expandedId, 0);
        expect(find.byKey(const ValueKey('friend-calendar')), findsNothing);
        await tester.tap(icon('star.gif'));
        await settle();
        expect(store.expandedId, friend);
        await tester.tapAt(tester.getCenter(icon('star.gif')));
        await settle();
        expect(store.expandedId, 0);
        expect(find.byType(FriendEditor), findsNothing);

        final homeNameRect = tester.getRect(find.text('Sam'));
        final homeIconRect = tester.getRect(icon('star.gif'));
        final beforeHold = haptics;
        await tester.longPress(icon('star.gif'));
        expect(haptics, beforeHold + 1);
        await tester.pump();
        final openingRibbon = find.byKey(const ValueKey('friend-icon-ribbon'));
        Finder openingIcon(String asset) => find
            .descendant(of: openingRibbon, matching: icon(asset))
            .hitTestable()
            .first;
        await tester.pump(const Duration(milliseconds: 60));
        final openingHeart = tester.getCenter(openingIcon('heart.gif'));
        final openingAnimal = tester.getCenter(openingIcon('penguin.webp'));
        expect(
          tester.getRect(openingIcon('star.gif')),
          rectMoreOrLessEquals(homeIconRect),
        );
        await settle();
        expect(
          tester.getCenter(openingIcon('heart.gif')).dy,
          lessThan(openingHeart.dy),
        );
        expect(
          tester.getCenter(openingIcon('penguin.webp')).dx,
          greaterThan(openingAnimal.dx),
        );
        expect(store.expandedId, 0);
        expect(find.byType(FriendEditor), findsOneWidget);
        expect(tester.testTextInput.isVisible, false);
        final name = find.byKey(const ValueKey('friend-editor-name'));
        final ribbon = find.byKey(const ValueKey('friend-icon-ribbon'));
        final selected = find
            .descendant(of: ribbon, matching: icon('star.gif'))
            .hitTestable();
        expect(tester.getRect(selected), rectMoreOrLessEquals(homeIconRect));
        expect(
          tester.getTopLeft(name),
          offsetMoreOrLessEquals(homeNameRect.topLeft),
        );
        final nameRect = tester.getRect(name);
        double visibleNameBottom() {
          final field = tester.widget<TextField>(name);
          final editable = tester
              .state<EditableTextState>(
                find.descendant(of: name, matching: find.byType(EditableText)),
              )
              .renderEditable;
          final boxes = editable.getBoxesForSelection(
            TextSelection(
              baseOffset: 0,
              extentOffset: field.controller!.text.length,
            ),
          );
          return boxes
              .map(
                (box) =>
                    editable.localToGlobal(Offset(box.left, box.bottom)).dy,
              )
              .reduce(math.max);
        }

        void checkNameGlyphs() {
          final field = tester.widget<TextField>(name);
          final value = field.controller!.text;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byWidgetPredicate((w) => w is Text && w.data == value),
              matching: find.byType(RichText),
            ),
          );
          final editable = tester
              .state<EditableTextState>(
                find.descendant(of: name, matching: find.byType(EditableText)),
              )
              .renderEditable;
          final selection = TextSelection(
            baseOffset: 0,
            extentOffset: value.length,
          );
          final labelBoxes = paragraph.getBoxesForSelection(
            selection,
            boxHeightStyle: editable.selectionHeightStyle,
            boxWidthStyle: editable.selectionWidthStyle,
          );
          final editBoxes = editable.getBoxesForSelection(selection);
          expect(editBoxes.length, labelBoxes.length);
          for (var i = 0; i < labelBoxes.length; i++) {
            expect(
              editBoxes[i].toRect().shift(editable.localToGlobal(Offset.zero)),
              rectMoreOrLessEquals(
                labelBoxes[i].toRect().shift(
                  paragraph.localToGlobal(Offset.zero),
                ),
              ),
              reason: 'Letters must keep their position, spacing and height',
            );
          }
        }

        checkNameGlyphs();
        Future<void> checkEditorHandoff() async {
          for (var frame = 0; frame < 18; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (find.byType(FriendEditor).evaluate().isNotEmpty) {
              checkNameGlyphs();
            }
            final sourceOpacity = tester.widget<Opacity>(
              find
                  .descendant(
                    of: find.byType(FriendEditorAnchor),
                    matching: find.byType(Opacity),
                  )
                  .first,
            );
            // Only one copy of the name/icon may paint during dismissal.
            expect(
              sourceOpacity.opacity,
              find.byType(FriendEditor).evaluate().isEmpty ? 1 : 0,
              reason: 'Editor/source handoff at frame $frame',
            );
          }
        }

        expect(tester.widget<TextField>(name).textAlign, TextAlign.center);
        // Selecting a neighbor scrolls it through the original icon position.
        await tester.tap(
          find
              .descendant(of: ribbon, matching: icon('heart.gif'))
              .hitTestable(),
        );
        await settle();
        expect(store.read(friend, 'asset'), 'heart.gif');
        expect(
          tester.getRect(
            find
                .descendant(of: ribbon, matching: icon('heart.gif'))
                .hitTestable(),
          ),
          rectMoreOrLessEquals(homeIconRect),
        );
        await tester.drag(
          find.byKey(const ValueKey('friend-icon-variants-objects')),
          const Offset(0, -100),
        );
        await settle();
        expect(store.read(friend, 'asset'), 'star.gif');
        expect(store.expandedId, 0);

        await tester.tap(name);
        await tester.pump();
        expect(tester.testTextInput.isVisible, true);
        tester.binding.handleMetricsChanged();
        await tester.pump();
        expect(tester.widget<TextField>(name).focusNode!.hasFocus, true);
        for (final inset in [100.0, 250.0, 350.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 50));
        }
        await settle();
        // A friend already above the keyboard does not move.
        expect(tester.getRect(name), rectMoreOrLessEquals(nameRect));
        await tester.enterText(name, 'Samantha');
        await settle();
        expect(store.read(friend, 'name'), 'Samantha');
        checkNameGlyphs();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        tester.view.viewInsets = const FakeViewPadding();
        await checkEditorHandoff();
        await settle();
        expect(find.byType(FriendEditor), findsNothing);
        expect(find.text('Samantha'), findsOneWidget);
        expect(tester.testTextInput.isVisible, false);

        // Move the friend low enough that the keyboard would cover it.
        await tester.drag(icon('star.gif'), const Offset(0, 340));
        await settle();
        final lowName = tester.getRect(find.text('Samantha'));
        expect(lowName.top, greaterThan(550));
        final homeScroll = drawing.scroll_controller_for(
          core.keyword.$_invoke$1('home'),
        );
        final beforeScroll = homeScroll.offset;
        await tester.longPress(find.text('Samantha'));
        await settle();
        expect(find.byType(FriendEditor), findsOneWidget);
        expect(
          tester.getTopLeft(name),
          offsetMoreOrLessEquals(lowName.topLeft),
        );
        expect(tester.widget<TextField>(name).controller!.text, 'Samantha');
        // Ink shares exactly the same content-space scroll as the friend.
        store.addStroke('home', 'blue', [.05, 500.0, .1, 500.0]);
        await tester.pump();
        Future<void> checkInkAtOffset(double offset) async {
          final painter = tester
              .widget<CustomPaint>(find.byKey(const ValueKey('page-ink')))
              .painter!;
          final recorder = ui.PictureRecorder();
          painter.paint(ui.Canvas(recorder), const Size(400, 900));
          final picture = recorder.endRecording();
          final image = picture.toImageSync(400, 900);
          final bytes = (await tester.runAsync(() => image.toByteData()))!;
          expect(
            bytes.getUint8(((500 - offset).round() * 400 + 30) * 4 + 3),
            255,
          );
          image.dispose();
          picture.dispose();
        }

        store.setColor('text-regular');
        await tester.pump();
        final toolBeforeScroll = tester.getCenter(
          find.byKey(const ValueKey('coloring-pen')),
        );
        await tester.tap(name);
        // Empty room below a one-line name is not keyboard obstruction.
        final clearInset = 900 - visibleNameBottom() - 30;
        tester.view.viewInsets = FakeViewPadding(bottom: clearInset);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump();
        expect(
          homeScroll.offset,
          beforeScroll,
          reason: 'Do not scroll for the empty portion of the 70-point label',
        );
        for (final inset in [100.0, 180.0, 250.0, 310.0, 350.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump();
          // No extra 250 ms scroll animation trails the keyboard frame.
          expect(visibleNameBottom(), lessThanOrEqualTo(900 - inset - 15.5));
          await checkInkAtOffset(homeScroll.offset);
          expect(
            tester.getCenter(find.byKey(const ValueKey('coloring-pen'))),
            offsetMoreOrLessEquals(
              toolBeforeScroll - Offset(0, homeScroll.offset - beforeScroll),
            ),
          );
        }
        await settle();
        expect(homeScroll.offset, greaterThan(beforeScroll));
        expect(visibleNameBottom(), lessThanOrEqualTo(534.5));
        final movedIcon = tester.getRect(
          find.descendant(of: ribbon, matching: icon('star.gif')).hitTestable(),
        );
        expect(movedIcon.bottom, lessThan(tester.getTopLeft(name).dy + 1));
        expect(tester.getTopLeft(name).dx, closeTo(lowName.left, .01));
        // The editor follows the canvas; it is not independently translated.
        final sourceName = tester.getRect(
          find.byWidgetPredicate((w) => w is Text && w.data == 'Samantha'),
        );
        expect(
          tester.getTopLeft(name),
          offsetMoreOrLessEquals(sourceName.topLeft),
        );
        await tester.enterText(name, 'Sam again');
        expect(store.read(friend, 'name'), 'Sam again');
        final retainedScroll = homeScroll.offset;
        final retainedNameTop = tester.getTopLeft(name);
        await tester.tapAt(const Offset(350, 100));
        for (final inset in [280.0, 200.0, 100.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump();
          expect(homeScroll.offset, closeTo(retainedScroll, .01));
          await checkInkAtOffset(retainedScroll);
        }
        await checkEditorHandoff();
        await settle();
        expect(find.byType(FriendEditor), findsNothing);
        expect(tester.testTextInput.isVisible, false);
        expect(find.text('Sam again'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Sam again')),
          offsetMoreOrLessEquals(retainedNameTop),
        );
        expect(homeScroll.offset, closeTo(retainedScroll, .01));
        // Subsequent manual scrolling still carries ink with the canvas.
        homeScroll.jumpTo(retainedScroll - 40);
        await tester.pump();
        await checkInkAtOffset(retainedScroll - 40);
        // Sets move horizontally; icons/colors within a set move vertically.
        await tester.longPress(find.text('Sam again'));
        await settle();
        await tester.drag(ribbon, const Offset(90, 0));
        await settle();
        expect(find.text('Squares'), findsOneWidget);
        expect(store.read(friend, 'asset'), 'square:red');
        await tester.drag(
          find.byKey(const ValueKey('friend-icon-variants-squares')),
          const Offset(0, -90),
        );
        await settle();
        expect(store.read(friend, 'asset'), 'square:yellow');
        Finder square() => find.byWidgetPredicate(
          (w) => w is FriendIcon && w.asset == 'square:yellow',
        );
        final selectedSquare = square().hitTestable();
        final restingSquare = tester.getCenter(selectedSquare);
        final redNeighbor = find
            .descendant(
              of: ribbon,
              matching: find.byWidgetPredicate(
                (w) => w is FriendIcon && w.asset == 'square:red',
              ),
            )
            .first;
        final redBefore = tester.getCenter(redNeighbor);
        await tester.tap(selectedSquare);
        await tester.pump();
        expect(find.byType(FriendEditor), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.getCenter(redNeighbor).dy, greaterThan(redBefore.dy));
        expect(
          tester.getCenter(square().hitTestable()),
          offsetMoreOrLessEquals(restingSquare),
        );
        await checkEditorHandoff();
        await settle();
        expect(find.byType(FriendEditor), findsNothing);
        expect(store.expandedId, 0);
        expect(store.read(friend, 'asset'), 'square:yellow');
        expect(square(), findsOneWidget);
        await tester.tap(square());
        await settle();
        expect(store.expandedId, friend);
        expect(square(), findsOneWidget);
        await tester.tapAt(const Offset(350, 550));
        await settle();
        await tester.longPress(find.text('Sam again'));
        await settle();
        expect(find.text('Squares'), findsOneWidget);
        expect(store.read(friend, 'asset'), 'square:yellow');
        await tester.drag(ribbon, const Offset(-90, 0));
        await settle();
        expect(find.text('Objects'), findsOneWidget);
        await tester.drag(ribbon, const Offset(-90, 0));
        await settle();
        expect(find.text('Animals'), findsOneWidget);
        expect(store.read(friend, 'asset'), 'penguin.webp');
        await tester.drag(
          find.byKey(const ValueKey('friend-icon-variants-animals')),
          const Offset(0, -90),
        );
        await settle();
        expect(store.read(friend, 'asset'), 'fish.webp');
        await tester.tapAt(const Offset(350, 100));
        await settle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        drawing.restore_navigation$BANG_();
        viewState.close();
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'self-friend mirrors explicit main-list membership, matching rows and hearts',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-friends-');
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final store = IcareStore(
        '${dir.path}/mine',
        identity.namespace,
        libraryPath: library,
      );
      final session = DataFriend(store, identity, dir.path);
      final transition = AnimationController(vsync: tester, value: 1);
      const date = '2031-04-17';
      final first = store.addTask('First task', date);
      final second = store.addTask('Second task', date);
      final otherDay = store.addTask('Another day', '2031-04-18');
      for (var day = 1; day <= 20; day++) {
        store.ensureAddRow('2031-04-${day.toString().padLeft(2, '0')}');
      }
      store.ensureMainListDay(date);
      store.reorderMainListRows(2, 1);
      final friend = store.addFriend(session.myId);
      try {
        expect(session.friend(session.myId), same(store));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
          ),
        );
        await tester.pump();
        final ownCheckbox = tester.getRect(find.byType(TaskCheckbox).first);
        final ownText = tester.getRect(find.byType(EditableText).first);
        final ownSpacing =
            tester.getTopLeft(find.byType(TaskCheckbox).at(2)).dy -
            ownCheckbox.top;
        await tester.pumpWidget(const SizedBox());
        // Old viewer-specific ordering must not override the owner's layout.
        store.reorderFriendTasks(
          session.myId,
          [store.read(first, 'id'), store.read(second, 'id')],
          0,
          2,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: clj.InheritedBindings(
                cljMap({
                  'icon-transition-controller': transition,
                  'expanded-icon-atom': core.atom.$_invoke$1(
                    cljMap({
                      'image-coords': cljMap({
                        'position': const Offset(300, 600),
                        'size': const Size(80, 80),
                      }),
                      'text-coords': cljMap({
                        'position': const Offset(280, 690),
                        'size': const Size(100, 60),
                      }),
                    }),
                  ),
                }),
                friends.view(session, friend) as Widget,
              ),
            ),
          ),
        );
        await tester.pump();
        final realCheckboxes = find.byWidgetPredicate(
          (w) => w is TaskCheckbox && !w.placeholder,
        );
        expect(realCheckboxes, findsNWidgets(2));
        expect(find.text('Add task'), findsNothing);
        expect(
          find.byWidgetPredicate((w) => w is TaskCheckbox && w.placeholder),
          findsOneWidget,
        );
        final adder = store.ensureAddRow(date);
        store.set(adder, 'title', 'Live draft');
        await tester.pump();
        expect(find.text('Live draft'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        store.set(adder, 'title', '');
        await tester.pump();
        expect(find.text('Live draft'), findsNothing);
        expect(find.byType(ReorderableDragStartListener), findsNothing);
        // Flutter replays the author's drag, but offers no local drag handles.
        expect(find.byType(SliverReorderableList), findsOneWidget);
        expect(find.text('Another day'), findsNothing);
        expect(find.text('First task'), findsOneWidget);
        expect(find.byIcon(Icons.favorite_border), findsNWidgets(2));
        expect(tester.getRect(find.byType(TaskCheckbox).first), ownCheckbox);
        expect(
          tester.getRect(find.text('First task')).topLeft,
          ownText.topLeft,
        );
        expect(
          tester.getTopLeft(realCheckboxes.at(1)).dy - ownCheckbox.top,
          ownSpacing,
        );
        final orderBefore = store.ids(store.mainListRowsQuery(), 'order');
        await tester.drag(realCheckboxes.first, const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(store.ids(store.mainListRowsQuery(), 'order'), orderBefore);
        // Scroll the read-only list back to its initial position before liking.
        drawing.scroll_controller_for(session.myId).jumpTo(0);
        await tester.pump();
        await tester.tap(find.byIcon(Icons.favorite_border).first);
        await tester.pump();
        expect(find.byIcon(Icons.favorite), findsOneWidget);
        expect(store.read(first, 'done'), false);
        store.editTask(first, 'Live update');
        await tester.pump();
        expect(find.text('Live update'), findsOneWidget);
        expect(realCheckboxes, findsNWidgets(2));
        // Membership, not this device's date, controls both presentations.
        store.set(otherDay, 'inMainList', true);
        store.set(first, 'inMainList', false);
        await tester.pump();
        expect(find.text('Another day'), findsOneWidget);
        expect(find.text('Live update'), findsNothing);
        expect(realCheckboxes, findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: tasks.day_view(store, date, false) as Widget),
          ),
        );
        await tester.pump();
        expect(find.text('Another day'), findsOneWidget);
        expect(find.text('Live update'), findsNothing);

        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        transition.dispose();
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'friend content and ink fit different phone sizes without stretching',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-friend-scale-');
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final store = IcareStore(
        dir.path,
        identity.namespace,
        libraryPath: library,
      );
      final session = DataFriend(store, identity, dir.path);
      final transition = AnimationController(vsync: tester, value: 1);
      core.reset$BANG_(drawing.expand_transition, transition);
      const day = '2031-04-17';
      for (var i = 0; i < 12; i++) {
        store.addTask(
          i == 1 ? 'Short task' : 'Task $i with enough words to wrap',
          day,
        );
      }
      store.ensureMainListDay(day);
      final friend = store.addFriend(session.myId);
      final scroll = drawing.scroll_controller_for(session.myId);
      final capture = GlobalKey();
      Widget app(Widget child, Size size, double top, double textScale) =>
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                viewPadding: EdgeInsets.only(top: top),
                textScaler: TextScaler.linear(textScale),
              ),
              child: Scaffold(resizeToAvoidBottomInset: false, body: child),
            ),
          );
      try {
        for (final sourceWidth in [320.0, 390.0, 430.0]) {
          store.publishMainListLayout(sourceWidth, 59, 1.0);
          store.eraseStrokes(store.ids(store.strokesQuery()));
          tester.view.physicalSize = Size(sourceWidth, 844);
          await tester.pumpWidget(
            app(
              tasks.day_view(store, day, false) as Widget,
              Size(sourceWidth, 844),
              59,
              1.0,
            ),
          );
          await tester.pump();
          final ownBox = tester.getRect(find.byType(TaskCheckbox).first);
          final ownText = tester.getRect(find.byType(EditableText).first);
          final ownSecond = tester.getRect(find.byType(TaskCheckbox).at(1));
          final ownThird = tester.getRect(find.byType(TaskCheckbox).at(2));
          final inkPoint = Offset(ownBox.center.dx + 16, ownBox.center.dy);
          store.addStroke('calendar/$day', 'red', [
            inkPoint.dx / sourceWidth,
            inkPoint.dy,
          ]);
          await tester.pumpWidget(const SizedBox());
          for (final size in [
            const Size(320, 568),
            const Size(375, 812),
            const Size(430, 932),
          ]) {
            tester.view.physicalSize = size;
            const top = 47.0;
            final scale = math.min(
              size.width / sourceWidth,
              (size.width - 44) / (288 + taskTextGap),
            );
            final origin = top - 59 * scale;
            Offset mapped(Offset point, [double offset = 0]) =>
                Offset(point.dx * scale, (point.dy - offset) * scale + origin);
            await tester.pumpWidget(
              app(
                RepaintBoundary(
                  key: capture,
                  child: Stack(
                    children: [
                      clj.InheritedBindings(
                        cljMap({
                          'icon-transition-controller': transition,
                          'expanded-icon-atom': core.atom.$_invoke$1(
                            cljMap({
                              'image-coords': cljMap({
                                'position': const Offset(270, 650),
                                'size': const Size(80, 80),
                              }),
                              'text-coords': cljMap({
                                'position': const Offset(260, 740),
                                'size': const Size(100, 60),
                              }),
                            }),
                          ),
                        }),
                        friends.view(session, friend) as Widget,
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child:
                              drawing.friend_ink_view(store, session.myId)
                                  as Widget,
                        ),
                      ),
                    ],
                  ),
                ),
                size,
                top,
                1.6,
              ),
            ); // Viewer font scaling must not reflow the author's list.
            await tester.pump();
            scroll.jumpTo(0);
            await tester.pump();
            void checkRows(double offset) {
              expect(
                (tester.getTopLeft(find.byType(TaskCheckbox).first) -
                        mapped(ownBox.topLeft, offset))
                    .distance,
                lessThan(.01),
              );
              expect(
                (tester.getTopLeft(find.byType(TaskCheckbox).at(1)) -
                        mapped(ownSecond.topLeft, offset))
                    .distance,
                lessThan(.01),
              );
              expect(
                (tester.getTopLeft(
                          find.text('Task 0 with enough words to wrap'),
                        ) -
                        mapped(ownText.topLeft, offset))
                    .distance,
                lessThan(.01),
              );
              expect(
                (tester.getTopLeft(find.byType(TaskCheckbox).at(2)) -
                        mapped(ownThird.topLeft, offset))
                    .distance,
                lessThan(.01),
              );
              final heart = tester
                  .getRect(find.byType(FriendHeartButton).first)
                  .size;
              expect(heart.width, closeTo(44, .01));
              expect(heart.height, closeTo(44, .01));
            }

            Future<void> checkInk(double offset) async {
              final image =
                  (capture.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImageSync();
              final bytes = (await tester.runAsync(() => image.toByteData()))!;
              final p = mapped(inkPoint, offset);
              final pixel =
                  (p.dy.round() * size.width.toInt() + p.dx.round()) * 4;
              // Thin ink can only partially cover the nearest pixel when
              // scaled. Check its color independently of that coverage.
              final alpha = bytes.getUint8(pixel + 3);
              expect(alpha, greaterThan(80));
              expect(bytes.getUint8(pixel) / alpha, greaterThan(.9));
              expect(bytes.getUint8(pixel + 1) / alpha, lessThan(.35));
              image.dispose();
            }

            checkRows(0);
            await checkInk(0);
            await tester.tap(find.byType(FriendHeartButton).first);
            await tester.pump();
            expect(find.byIcon(Icons.favorite), findsOneWidget);
            await tester.tap(find.byType(FriendHeartButton).first);
            await tester.pump();
            scroll.jumpTo(30);
            await tester.pump();
            checkRows(30);
            await checkInk(30);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          }
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        core.reset$BANG_(drawing.expand_transition, null);
        transition.dispose();
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'friend ink follows remote main-list membership, updates and scroll',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-friend-ink-');
      final remote = IcareStore(dir.path, 'friend', libraryPath: library);
      final transition = AnimationController(vsync: tester, value: 1);
      core.reset$BANG_(drawing.expand_transition, transition);
      final scroll = drawing.scroll_controller_for('ink-test-friend');
      remote.addStroke('calendar/2031-04-17', 'red', [.5, 300.0]);
      final otherInk = remote.addStroke('calendar/2031-04-18', 'blue', [
        .5,
        400.0,
      ]);
      remote.addStroke('home', 'green', [.5, 500.0]);
      remote.ensureMainListDay('2031-04-17');
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<int> alphaAt(int y) async {
        final painter = tester
            .widget<CustomPaint>(find.byKey(const ValueKey('friend-ink')))
            .painter!;
        final recorder = ui.PictureRecorder();
        painter.paint(ui.Canvas(recorder), const Size(400, 900));
        final picture = recorder.endRecording();
        final image = picture.toImageSync(400, 900);
        final bytes = (await tester.runAsync(() => image.toByteData()))!;
        final alpha = bytes.getUint8((y * 400 + 200) * 4 + 3);
        image.dispose();
        picture.dispose();
        return alpha;
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  ListView(
                    controller: scroll,
                    children: const [SizedBox(height: 1800)],
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child:
                          drawing.friend_ink_view(remote, 'ink-test-friend')
                              as Widget,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        expect(await alphaAt(300), 255);
        expect(await alphaAt(400), 0);
        expect(await alphaAt(500), 0);
        remote.set(otherInk, 'inMainList', true);
        await tester.pump();
        expect(await alphaAt(400), 255);
        remote.set(otherInk, 'inMainList', false);
        await tester.pump();
        expect(await alphaAt(400), 0);
        remote.addStroke('calendar/2031-04-17', 'blue', [.5, 600.0]);
        await tester.pump();
        expect(await alphaAt(600), 255);
        scroll.jumpTo(100);
        await tester.pump();
        expect(await alphaAt(200), 255);
        expect(await alphaAt(300), 0);
        expect(await alphaAt(500), 255);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        core.reset$BANG_(drawing.expand_transition, null);
        transition.dispose();
        remote.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
