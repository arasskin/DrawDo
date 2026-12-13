import 'dart:async';
import 'dart:io';
import 'package:cljd_icare/app_notice.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/base.dart'
    as home;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/datafriend_session.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  testWidgets('notification notice opens on tap and dismisses itself', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: AppNoticeHost(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => AppNotice.show(
                context,
                'Finished task',
                subtitle: 'Sam',
                onTap: () => opens++,
              ),
              child: const Text('notify'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('notify'));
    await tester.pumpAndSettle();
    expect(opens, 0);
    await tester.tap(find.text('Finished task'));
    await tester.pump();
    expect(opens, 1);
    expect(find.byKey(const ValueKey('app-notice')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a long notification title leaves a separate line for its subtitle',
    (tester) async {
      final title = 'A long completed task ' * 30;
      await tester.pumpWidget(
        MaterialApp(
          home: AppNoticeHost(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    AppNotice.show(context, title, subtitle: 'Sam'),
                child: const Text('notify'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('notify'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<Text>(find.text(title)).maxLines, 1);
      expect(tester.widget<Text>(find.text('Sam')).maxLines, 1);
      expect(
        tester.getTopLeft(find.text('Sam')).dy,
        greaterThan(tester.getTopLeft(find.text(title)).dy),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'copy button confirms the full clipboard write with one brief notice',
    (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(top: 60);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);
      final dir = Directory.systemTemp.createTempSync('icare-copy-notice-');
      const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final store = IcareStore(
        '${dir.path}/mine',
        identity.namespace,
        libraryPath: library,
      );
      final session = DataFriend(store, identity, dir.path);
      final copied = <String>[];
      final write = Completer<void>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
            await write.future;
          }
          return null;
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppNoticeHost(
                child: home.add_friend_view(session) as Widget,
              ),
            ),
          ),
        );
        final copy = find.byTooltip('copy your id');
        await tester.tap(copy);
        await tester.pump();
        expect(copied, [session.myId]);
        final notice = find.byKey(const ValueKey('app-notice'));
        expect(notice, findsNothing);
        write.complete();
        await tester.pumpAndSettle();
        final message = 'Copied ${session.myId.substring(0, 12)}…';
        expect(find.text(message), findsOneWidget);
        expect(tester.getTopLeft(notice).dy, 66);
        expect(tester.getCenter(notice).dx, 200);
        expect(tester.getSize(notice).height, lessThan(35));
        expect(
          tester.getSize(notice).width -
              tester.getSize(find.text(message)).width,
          lessThanOrEqualTo(20),
        );
        expect(tester.widget<Material>(notice).shape, isA<StadiumBorder>());
        // Repeat presses replace the notice, rather than building a queue.
        await tester.tap(copy);
        await tester.pumpAndSettle();
        expect(copied, [session.myId, session.myId]);
        expect(notice, findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(notice, findsNothing);
        final input = find.byKey(const ValueKey('friend-id-input'));
        expect(
          tester.widget<TextField>(input).keyboardType,
          TextInputType.text,
        );
        expect(
          tester.widget<TextField>(input).textInputAction,
          TextInputAction.newline,
        );
        await tester.enterText(input, session.myId);
        await tester.testTextInput.receiveAction(TextInputAction.newline);
        await tester.pumpAndSettle();
        expect(store.ids(store.friendsQuery()), hasLength(1));
        expect(tester.widget<TextField>(input).controller!.text, isEmpty);
        expect(tester.testTextInput.isVisible, false);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'clipboard failure uses the shared notice without claiming success',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'unavailable');
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppNoticeHost(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => AppNotice.copyId(context, 'short-id'),
                  child: const Text('Copy'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t copy ID'), findsOneWidget);
      expect(find.text('Copied short-id'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
