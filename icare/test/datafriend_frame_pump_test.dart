import 'dart:async';
import 'dart:io';
import 'package:cljd_icare/datafriend_widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/datafriend_session.dart';
import 'package:native_datafriend/icare_store.dart';

void main() {
  testWidgets(
    'frame pump replaces the network timer and follows app lifecycle',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('icare-frame-pump-');
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
      );
      final session = DataFriend(
        IcareStore(
          '${dir.path}/owner',
          identity.namespace,
          libraryPath: '/tmp/icare-native-datafriend/libdatafriend.dylib',
        ),
        identity,
        dir.path,
        host: '127.0.0.1',
        port: 9,
      );
      final networkTimers = <Timer>[];
      try {
        await runZoned(
          () async {
            session.start();
            expect(
              networkTimers.where((timer) => timer.isActive),
              hasLength(1),
            );
            await tester.pumpWidget(
              DatafriendFramePump(session: session, child: const SizedBox()),
            );
            expect(networkTimers.where((timer) => timer.isActive), isEmpty);
            expect(session.friend(session.myId), same(session.mine));
            expect(networkTimers.where((timer) => timer.isActive), isEmpty);
            for (var i = 0; i < 3; i++) {
              await tester.pump(const Duration(milliseconds: 8));
              expect(tester.binding.transientCallbackCount, 1);
            }
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            await tester.pump(const Duration(milliseconds: 200));
            expect(tester.binding.transientCallbackCount, 0);
            expect(networkTimers.where((timer) => timer.isActive), isEmpty);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            expect(tester.binding.transientCallbackCount, 1);
            await tester.pumpWidget(const SizedBox());
            expect(tester.binding.transientCallbackCount, 0);
            expect(
              networkTimers.where((timer) => timer.isActive),
              hasLength(1),
            );
            session.close();
            session.pump();
            expect(networkTimers.where((timer) => timer.isActive), isEmpty);
          },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer: (self, parent, zone, duration, callback) {
              final timer = parent.createPeriodicTimer(
                zone,
                duration,
                callback,
              );
              if (duration == const Duration(milliseconds: 50)) {
                networkTimers.add(timer);
              }
              return timer;
            },
          ),
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        session.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
