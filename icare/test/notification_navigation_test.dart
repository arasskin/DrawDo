import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cljd_icare/notification_navigation.dart';
import 'package:cljd_icare/view_state.dart';
import 'package:cljd_icare/friend_editor.dart';
import 'package:cljd_icare/cljd-out/icare/ui/drawing.dart' as drawing;
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/base.dart'
    as home;
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/datafriend_session.dart';

void main() {
  RemoteMessage message(String id, String sender) => RemoteMessage(
    messageId: id,
    data: {'type': 'task_completed', 'sender': sender},
  );

  test(
    'cold launch and later OS taps open once; repeated start is harmless',
    () async {
      final taps = StreamController<RemoteMessage>.broadcast(sync: true);
      final opened = <String>[];
      final handler = NotificationTapHandler(
        initialMessage: () async => message('launch', 'alice'),
        openedMessages: taps.stream,
        onOpen: (data) => opened.add(data['sender'] as String),
      );
      await handler.start();
      await handler.start();
      taps.add(message('launch', 'alice'));
      taps.add(message('next', 'bob'));
      expect(opened, ['alice', 'bob']);
      handler.dispose();
      taps.add(message('disposed', 'carol'));
      expect(opened, ['alice', 'bob']);
      await taps.close();
    },
  );

  test('a newer tap wins over delayed cold-launch lookup', () async {
    final initial = Completer<RemoteMessage?>();
    final taps = StreamController<RemoteMessage>.broadcast(sync: true);
    final opened = <String>[];
    final handler = NotificationTapHandler(
      initialMessage: () => initial.future,
      openedMessages: taps.stream,
      onOpen: (data) => opened.add(data['sender'] as String),
    );
    final start = handler.start();
    taps.add(message('new', 'bob'));
    initial.complete(message('old', 'alice'));
    await start;
    expect(opened, ['bob']);
    handler.dispose();
    await taps.close();
  });

  testWidgets(
    'notification opens the actual friend view from calendar and preserves scroll',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
      final dir = Directory.systemTemp.createTempSync(
        'icare-notification-open-',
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
      store.database.edit(add: store.assetFacts(['star.gif']));
      for (var i = 0; i < 20; i++) {
        store.addTask('Task $i', '2031-04-17');
      }
      store.ensureMainListDay('2031-04-17');
      final friend = store.addFriend(session.myId);
      store.renameFriend(friend, 'Sam');
      viewState.load('${dir.path}/view.json');
      viewState.rememberPage(2);
      viewState.rememberScroll(session.myId, 180);
      drawing.restore_navigation$BANG_();
      final pages = drawing.page_controller();
      final navigation = NotificationFriendNavigation(
        store: store,
        pages: pages,
        navigation: viewState,
        beforeOpen: () => Navigator.of(
          tester.element(find.byType(PageView).first),
        ).popUntil((route) => route.isFirst),
      );
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      try {
        // A launch tap can arrive before the PageView is mounted.
        expect(
          navigation.open({
            'type': 'task_completed',
            'sender': session.myId,
            'task': 'obsolete-task',
          }),
          true,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NotificationFriendScope(
                navigation: navigation,
                child: PageView(
                  controller: pages,
                  children: [
                    home.view(session) as Widget,
                    const SizedBox(),
                    const SizedBox(),
                  ],
                ),
              ),
            ),
          ),
        );
        await settle();
        expect(pages.page, 0);
        expect(store.expandedId, friend);
        expect(viewState.friendId, friend);
        expect(viewState.page, 0);
        expect(find.byKey(const ValueKey('friend-task-page')), findsOneWidget);
        expect(
          drawing.scroll_controller_for(session.myId).offset,
          closeTo(180, 1),
        );
        expect(tester.takeException(), isNull);

        // Open the real inline editor from the home canvas.
        await tester.tapAt(const Offset(360, 650));
        await settle();
        final anchor = find.byType(FriendEditorAnchor);
        await tester.longPress(anchor.first);
        await settle();
        expect(find.byType(FriendEditor), findsOneWidget);
        navigation.open({'type': 'task_completed', 'sender': session.myId});
        await settle();
        expect(find.byType(FriendEditor), findsNothing);
        expect(store.expandedId, friend);

        // A notification can reopen a list while its dismissal is in flight.
        await tester.tapAt(const Offset(360, 650));
        await tester.pump(const Duration(milliseconds: 80));
        navigation.open({'type': 'task_completed', 'sender': session.myId});
        await settle();
        expect(store.expandedId, friend);
        expect(find.byKey(const ValueKey('friend-task-page')), findsOneWidget);
        expect(tester.takeException(), isNull);

        expect(
          navigation.open({'type': 'other', 'sender': session.myId}),
          false,
        );
        expect(
          navigation.open({'type': 'task_completed', 'sender': 42}),
          false,
        );
        expect(
          navigation.open({'type': 'task_completed', 'sender': 'f' * 64}),
          false,
        );
        store.removeFriend(friend);
        expect(
          navigation.open({'type': 'task_completed', 'sender': session.myId}),
          false,
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        navigation.dispose();
        viewState.close();
        drawing.restore_navigation$BANG_();
        session.close();
        identity.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
