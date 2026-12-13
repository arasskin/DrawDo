// Local integration harness: ephemeral identities and disposable stores only.
import 'dart:io';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/push_notifications.dart';

Future<void> main(List<String> args) async {
  final dir = Directory.systemTemp.createTempSync('push-native-smoke-');
  final a = LittlebearIdentity.ephemeralForTesting(libraryPath: args[2]);
  final b = LittlebearIdentity.ephemeralForTesting(libraryPath: args[2]);
  final mine = IcareStore('${dir.path}/a', a.namespace, libraryPath: args[2]);
  final theirs = IcareStore('${dir.path}/b', b.namespace, libraryPath: args[2]);
  final endpoint = Uri.parse(args[0]), port = int.parse(args[1]);
  final sender = PushNotifications(
    endpoint,
    a,
    mine,
    allowLoopbackForTesting: true,
  );
  final recipient = PushNotifications(
    endpoint,
    b,
    theirs,
    allowLoopbackForTesting: true,
  );
  try {
    mine.database.edit(add: IcareStore.settingsFacts());
    theirs.database.edit(add: IcareStore.settingsFacts());
    final task = mine.addTask('Native signed completion 🌳');
    mine.toggleTask(task);
    theirs.toggleLike(mine.read(task, 'id') as String, a.namespace);
    final friend = theirs.addFriend(a.namespace);
    theirs.renameFriend(friend, 'My friend');
    await recipient.registerInstallation('native-smoke-token');
    mine.push(a, '127.0.0.1', port);
    theirs.push(b, '127.0.0.1', port);
    Future<void> check(int expected) async {
      for (var i = 0; i < 60; i++) {
        mine.database.network!.pump();
        theirs.database.network!.pump();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        try {
          // Direct recipient store stands in for A's synced replica of B.
          final result = await sender.notifyTaskCompleted(task, {
            b.namespace: theirs,
          });
          final outcomes = result['results'] as List;
          if (outcomes.length == 1 && outcomes.single['status'] == expected) {
            return;
          }
          if (i == 59) throw StateError('Unexpected result: $result');
        } on PushNotificationException catch (e) {
          if (i == 59 || ![403, 409, 503].contains(e.status)) rethrow;
        }
      }
      throw StateError('Notification did not reach expected state');
    }

    await check(200);
    await check(208);
    stdout.writeln(
      'PASS: Dart identity -> C endpoint -> real Littlebear facts -> FCM fixture; duplicate suppressed',
    );
  } finally {
    mine.close();
    theirs.close();
    a.close();
    b.close();
    dir.deleteSync(recursive: true);
  }
}
