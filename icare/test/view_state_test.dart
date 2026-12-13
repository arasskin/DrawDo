import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cljd_icare/view_state.dart';
import 'package:cljd_icare/friend_view_overlay.dart';
import 'package:cljd_icare/cljd-out/cljd/core.dart' as core;
import 'package:cljd_icare/cljd-out/icare/ui.dart' as app;
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:native_datafriend/datafriend_session.dart';
import 'package:native_datafriend/icare_store.dart';

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'navigation persists locally, flushes on background, and tolerates invalid files',
    () {
      final dir = Directory.systemTemp.createTempSync('icare-view-state-');
      final state = ViewState();
      final otherDevice = ViewState();
      try {
        state.load('${dir.path}/view.json');
        expect(state.page, 0);
        state.rememberPage(2);
        state.rememberCalendarMonth(DateTime(2026, 11));
        state.rememberCalendarDay('2026-12-17');
        state.rememberScroll('calendar', 720);
        state.rememberScroll('calendar/2026-12-17', 345);
        state.didChangeAppLifecycleState(AppLifecycleState.inactive);
        state.close();
        state.load('${dir.path}/view.json');
        expect(state.page, 2);
        expect(state.calendarMonth, DateTime(2026, 11));
        expect(state.calendarDay, '2026-12-17');
        expect(state.scrollOffset('calendar'), 720);
        expect(state.scrollOffset('calendar/2026-12-17'), 345);
        otherDevice.load('${dir.path}/other.json');
        expect(otherDevice.page, 0);
        otherDevice.rememberPage(1);
        expect(state.page, 2);
        state.close();
        File('${dir.path}/view.json').writeAsStringSync('{broken');
        state.load('${dir.path}/view.json');
        expect(state.page, 0);
        expect(state.calendarDay, isNull);
        state.close();
        File('${dir.path}/view.json').writeAsStringSync(
          '{"page":99,"calendarDay":"2026-02-30","scrolls":{"calendar":"bad"}}',
        );
        state.load('${dir.path}/view.json');
        expect(state.page, 0);
        expect(state.calendarDay, isNull);
        expect(state.scrollOffset('calendar'), 0);
      } finally {
        state.close();
        otherDevice.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'fresh launches restore tabs, calendar day and scroll, and friend overlay',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('icare-view-launch-');
      final path = '${dir.path}/view.json';
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final store = IcareStore(
        '${dir.path}/db',
        identity.namespace,
        libraryPath: library,
      );
      final session = DataFriend(store, identity, dir.path);
      store.database.edit(add: IcareStore.settingsFacts());
      final now = DateTime.now();
      final day = IcareStore.dateKey(DateTime(now.year, now.month + 1, 5));
      for (var i = 0; i < 20; i++) {
        store.addTask('Today $i');
        store.addTask('Calendar $i', day);
      }
      final friend = store.addFriend(session.myId);
      viewState.load(path);
      viewState.rememberPage(1);

      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> launch() async {
        drawing.restore_navigation$BANG_();
        // Same startup validation as storage/open!: stale or removed friends fall
        // back to their home screen, while a saved valid friend can reopen.
        final id = viewState.friendId;
        store.expand(
          viewState.page == 0 && store.read(id, 'kind') == 'friend' ? id : 0,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: app.view(session) as Widget,
            ),
          ),
        );
        await settle();
      }

      Future<void> restart() async {
        viewState.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await tester.pumpWidget(const SizedBox());
        viewState.close();
        viewState.load(path);
        await launch();
      }

      ScrollController scroll(String key) => drawing.scroll_controller_for(
        key == 'calendar' || key == 'my-list' || key == 'home'
            ? core.keyword.$_invoke$1(key)
            : key,
      );
      try {
        await launch();
        expect(drawing.page_controller().page, 1);
        expect(core.deref(drawing.page_index), 1);
        scroll('my-list').jumpTo(180);
        await tester.pump();
        await restart();
        expect(drawing.page_controller().page, 1);
        expect(scroll('my-list').offset, 180);
        drawing.page_controller().jumpToPage(2);
        await settle();
        expect(viewState.page, 2);
        scroll('calendar').jumpTo(720);
        await settle();
        final cell = find.byKey(ValueKey('calendar-day-$day'));
        final bounds = tester.getRect(cell);
        await tester.tap(cell);
        await settle();
        expect(viewState.calendarDay, day);
        scroll('calendar/$day').jumpTo(300);
        await tester.pump();
        await restart();
        expect(drawing.page_controller().page, 2);
        expect(find.byKey(const ValueKey('calendar-day-page')), findsOneWidget);
        expect(scroll('calendar/$day').offset, 300);
        expect(scroll('calendar').offset, 720);
        expect(core.deref(drawing.calendar_day), 'calendar/$day');
        // Start clear of the cursor's grab radius so this is day navigation.
        await tester.dragFrom(const Offset(370, 450), const Offset(-260, 0));
        await settle();
        final original = DateTime.parse(day);
        final next = IcareStore.dateKey(
          DateTime(original.year, original.month, original.day + 1),
        );
        expect(viewState.calendarDay, next);
        expect(core.deref(drawing.calendar_day), 'calendar/$next');
        await restart();
        expect(viewState.calendarDay, next);
        expect(core.deref(drawing.calendar_day), 'calendar/$next');
        await tester.dragFrom(const Offset(50, 750), const Offset(260, 0));
        await settle();
        expect(viewState.calendarDay, day);
        expect(scroll('calendar/$day').offset, 300);
        await tester.tapAt(const Offset(380, 750));
        await settle();
        expect(viewState.calendarDay, isNull);
        expect(tester.getRect(cell), bounds);
        await restart();
        expect(find.byKey(const ValueKey('calendar-day-page')), findsNothing);
        expect(scroll('calendar').offset, 720);
        drawing.page_controller().jumpToPage(0);
        await settle();
        await tester.tap(find.byType(Image).first);
        await settle();
        expect(viewState.friendId, friend);
        expect(find.byType(FriendViewOverlay), findsOneWidget);
        scroll(session.myId).jumpTo(200);
        await tester.pump();
        await restart();
        expect(drawing.page_controller().page, 0);
        expect(store.expandedId, friend);
        expect(find.byType(FriendViewOverlay), findsOneWidget);
        expect(scroll(session.myId).offset, 200);
        await tester.dragFrom(const Offset(380, 600), const Offset(-200, 0));
        await settle();
        expect(viewState.friendId, 0);
        await restart();
        expect(find.byType(FriendViewOverlay), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        viewState.close();
        drawing.restore_navigation$BANG_();
        core.reset$BANG_(drawing.expand_transition, null);
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
