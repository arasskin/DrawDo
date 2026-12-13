import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/push_notifications.dart';
import 'package:native_datafriend/task_notifications.dart';

void main() {
  late Directory dir;
  late IcareStore mine, friend;
  TaskNotifications? worker;
  late File ledger;
  final calls = <(int, String)>[];
  bool offline = false;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-outbox-');
    const lib = '/tmp/icare-native-datafriend/libdatafriend.dylib';
    mine = IcareStore('${dir.path}/mine', 'mine', libraryPath: lib);
    friend = IcareStore('${dir.path}/friend', 'friend', libraryPath: lib);
    friend.database.edit(add: IcareStore.settingsFacts());
    ledger = File('${dir.path}/outbox.json');
    calls.clear();
    offline = false;
  });
  tearDown(() async {
    await worker?.dispose();
    worker = null;
    mine.close();
    friend.close();
    dir.deleteSync(recursive: true);
  });
  Future<Map<String, dynamic>> send(
    int task,
    Map<String, IcareStore> recipients,
    String id,
  ) async {
    // The identity must already be on disk before any network request starts.
    expect(ledger.readAsStringSync(), contains(id));
    calls.add((task, id));
    if (offline) throw const PushNotificationException(503);
    return {
      'results': [
        for (final recipient in recipients.keys)
          {'owner': recipient, 'status': 200},
      ],
    };
  }

  void start() {
    worker = TaskNotifications(
      mine: mine,
      myId: 'mine',
      friends: () => {'friend': friend},
      send: send,
      file: ledger,
      retryDelay: const Duration(hours: 1),
    );
  }

  Future<void> until(bool Function() check) async {
    for (var i = 0; i < 200 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(check(), true);
  }

  bool saved(String status) {
    if (!ledger.existsSync()) return false;
    return ledger.readAsStringSync().contains('"friend":"$status"');
  }

  test(
    'one alert per heart and occurrence date, across rechecks and restart',
    () async {
      final task = mine.addTask('Walk', '2031-04-17');
      mine.setRepeatWeekdays(task, 127, todayDate: '2031-04-17');
      mine.ensureRepeatingTasks('2031-04-18', '2031-04-18');
      friend.toggleLike(mine.heartKey(task), 'mine');
      start();
      mine.toggleTask(task);
      await until(() => saved('sent'));
      expect(calls, hasLength(1));
      mine.uncompleteTasks([task]);
      await Future<void>.delayed(Duration.zero);
      mine.toggleTask(task);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, hasLength(1));
      await worker!.dispose();
      start();
      mine.uncompleteTasks([task]);
      await Future<void>.delayed(Duration.zero);
      mine.toggleTask(task);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, hasLength(1));
      final tomorrow = mine.ids(mine.tasksQuery('2031-04-18')).single;
      mine.toggleTask(tomorrow);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, hasLength(1));
      friend.toggleLike(mine.heartKey(tomorrow), 'mine');
      mine.uncompleteTasks([tomorrow]);
      await Future<void>.delayed(Duration.zero);
      mine.toggleTask(tomorrow);
      await until(() => calls.length == 2);
      expect(calls[0].$2, isNot(calls[1].$2));
      await until(
        () => (jsonDecode(ledger.readAsStringSync())['jobs'] as Map).values
            .every((j) => j['recipients']['friend'] == 'sent'),
      );
    },
  );

  test(
    'Tomorrow preserves the heart and notifies for the moved occurrence',
    () async {
      final task = mine.addTask('Move me', '2031-04-17');
      mine.setRepeatWeekdays(task, 127, todayDate: '2031-04-17');
      final key = mine.heartKey(task);
      friend.toggleLike(key, 'mine');
      start();
      mine.taskTomorrow(task, fromDate: '2031-04-17');
      mine.toggleTask(task);
      await until(() => calls.length == 1);
      expect(calls.single.$1, task);
      expect(mine.heartKey(task), key);
      expect(mine.read(task, 'heartKey'), key);
    },
  );

  test(
    'old series delivery history does not resend an already notified occurrence',
    () async {
      final root = mine.addTask('Walk', '2031-04-17');
      mine.setRepeatWeekdays(root, 127, todayDate: '2031-04-17');
      mine.ensureRepeatingTasks('2031-04-18', '2031-04-18');
      final task = mine.ids(mine.tasksQuery('2031-04-18')).single;
      mine.toggleTask(task);
      friend.toggleLike(mine.heartKey(task), 'mine');
      ledger.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'jobs': {
            '${mine.heartKey(root)}/2031-04-18': {
              'task': task,
              'heart': mine.heartKey(root),
              'date': '2031-04-18',
              'completion': mine.read(task, 'completionId'),
              'notificationId': IcareStore.newKey(),
              'recipients': {'friend': 'sent'},
            },
          },
        }),
      );
      start();
      mine.uncompleteTasks([task]);
      await Future<void>.delayed(Duration.zero);
      mine.toggleTask(task);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls, isEmpty);
    },
  );

  test(
    'offline completion survives restart with the same delivery ID',
    () async {
      final task = mine.addTask('Walk');
      friend.toggleLike(mine.heartKey(task), 'mine');
      offline = true;
      start();
      mine.toggleTask(task);
      await until(() => calls.length == 1);
      final id = calls.single.$2;
      await worker!.dispose();
      offline = false;
      start();
      await until(() => saved('sent'));
      expect(calls, [(task, id), (task, id)]);
    },
  );

  test(
    'startup, text edits and retroactive likes send nothing; unchecking cancels',
    () async {
      final task = mine.addTask('Walk');
      mine.toggleTask(task);
      start();
      friend.toggleLike(mine.heartKey(task), 'mine');
      mine.editTask(task, 'Walk slowly');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(calls, isEmpty);
      offline = true;
      mine.uncompleteTasks([task]);
      await Future<void>.delayed(Duration.zero);
      mine.toggleTask(task);
      await until(() => calls.length == 1);
      mine.uncompleteTasks([task]);
      await until(() => saved('cancelled'));
      offline = false;
      worker!.retry();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(calls, hasLength(1));
    },
  );

  test(
    'unhearting a pending alert cancels it without retroactive delivery',
    () async {
      final task = mine.addTask('Walk');
      friend.toggleLike(mine.heartKey(task), 'mine');
      offline = true;
      start();
      mine.toggleTask(task);
      await until(() => calls.length == 1);
      friend.toggleLike(mine.heartKey(task), 'mine');
      offline = false;
      worker!.retry();
      await until(() => saved('cancelled'));
      friend.toggleLike(mine.heartKey(task), 'mine');
      worker!.retry();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(calls, hasLength(1));
    },
  );
}
