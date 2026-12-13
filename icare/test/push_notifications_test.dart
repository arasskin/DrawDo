import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/push_notifications.dart';

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
void main() {
  late Directory dir;
  late IcareStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('push-schema-');
    store = IcareStore('${dir.path}/mine', 'mine', libraryPath: library);
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'v6 migration preserves likes and ordering without changing task completion',
    () {
      store.database.edit(
        add: [
          ...IcareStore.settingsFacts(),
          Triple(0, Attribute.schemaVersion, 6),
          ...IcareStore.taskFacts(1, 'task', 'Walk', true, 0, false),
          Triple(2, 'kind', 'preference'),
          Triple(2, 'owner', 'alice'),
          Triple(2, 'id', 'remote'),
          Triple(2, 'done', true),
          Triple(2, 'order', 3),
          Triple(3, 'kind', 'preference'),
          Triple(3, 'done', false),
          Triple(4, 'kind', 'preference'),
          Triple(4, 'done', true),
          Triple(4, 'liked', false),
        ],
      );
      store.upgradeNotifications();
      expect(store.version, IcareStore.currentVersion);
      expect(store.read(1, 'done'), true);
      expect(store.read(1, 'liked'), isNull);
      expect(store.read(1, 'completionId'), hasLength(32));
      expect(store.read(2, 'liked'), true);
      expect(store.read(2, 'done'), isNull);
      expect(store.read(2, 'order'), 3);
      expect(store.read(3, 'liked'), false);
      expect(store.read(4, 'liked'), false);
      final completion = store.read(1, 'completionId');
      store.upgradeNotifications();
      expect(store.read(1, 'completionId'), completion);
      expect(store.likedTaskHint('alice', 'remote'), 2);
      store.close();
      store = IcareStore('${dir.path}/mine', 'mine', libraryPath: library);
      expect(store.likedTaskHint('alice', 'remote'), 2);
    },
  );

  test(
    'same task key in different owner namespaces has independent likes and ranks',
    () {
      store.toggleLike('same-key', 'alice');
      store.toggleLike('same-key', 'bob');
      final a = store.likedTaskHint('alice', 'same-key')!;
      final b = store.likedTaskHint('bob', 'same-key')!;
      expect(a, isNot(b));
      store.reorderFriendTasks('alice', ['same-key', 'another'], 0, 2);
      expect(store.read(a, 'order'), 1);
      expect(store.read(b, 'order'), -1);
      store.toggleLike('same-key', 'alice');
      expect(store.likedTaskHint('alice', 'same-key'), isNull);
      expect(store.likedTaskHint('bob', 'same-key'), b);
      expect(store.read(a, 'done'), isNull);
    },
  );

  test('each new completion gets an ID, editing completed text retains it', () {
    final id = store.addTask('Walk');
    store.toggleTask(id);
    final first = store.read(id, 'completionId');
    expect(first, hasLength(32));
    store.editTask(id, 'Walk slowly');
    expect(store.read(id, 'completionId'), first);
    store.uncompleteTasks([id]);
    store.toggleTask(id);
    expect(store.read(id, 'completionId'), isNot(first));
  });

  test(
    'client publishes only opaque destination and supplies recipient-owned hints',
    () async {
      final identity = LittlebearIdentity.ephemeralForTesting(
        libraryPath: library,
      );
      final friend = IcareStore(
        '${dir.path}/friend',
        'friend',
        libraryPath: library,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Map<String, dynamic>>[];
      final signatures = <String>[];
      final handling = server.listen((request) async {
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        signatures.add(request.headers.value('X-Push-Signature')!);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(
            request.uri.path == '/v1/register'
                ? {'address': 'opaque-destination'}
                : {
                    'results': [
                      {'status': 200},
                    ],
                  },
          ),
        );
        await request.response.close();
      });
      try {
        final client = PushNotifications(
          Uri.parse('http://127.0.0.1:${server.port}'),
          identity,
          store,
          allowLoopbackForTesting: true,
        );
        await client.registerInstallation('secret-fcm-token');
        expect(store.read(0, 'pushAddress'), 'opaque-destination');
        expect(
          store.facts().any((fact) => fact.value == 'secret-fcm-token'),
          false,
        );
        final root = store.addTask('Walk', '2031-04-17');
        store.setRepeatWeekdays(root, 127, todayDate: '2031-04-17');
        store.ensureRepeatingTasks('2031-04-18', '2031-04-18');
        final task = store.ids(store.tasksQuery('2031-04-18')).single;
        store.toggleTask(task);
        final key = store.heartKey(task);
        expect(key, store.read(task, 'id'));
        expect(key, isNot(store.heartKey(root)));
        friend.toggleLike(key, identity.namespace);
        final friendEntity = friend.addFriend(identity.namespace);
        friend.renameFriend(friendEntity, 'My nickname');
        await client.notifyTaskCompleted(task, {'recipient': friend});
        expect(requests.last['task'], task);
        expect(requests.last['title'], 'Walk');
        expect(requests.last['completion'], store.read(task, 'completionId'));
        expect(requests.last['recipients'], [
          {
            'owner': 'recipient',
            'preference': friend.likedTaskHint(identity.namespace, key),
            'subtitle': 'My nickname',
            'notification': store.read(task, 'completionId'),
          },
        ]);
        expect(requests.last.containsKey('token'), false);
        expect(
          (requests.last['recipients'] as List).single['subtitle'],
          'My nickname',
        );
        friend.renameFriend(friendEntity, 'long press');
        await client.notifyTaskCompleted(task, {'recipient': friend});
        expect(
          (requests.last['recipients'] as List).single['subtitle'],
          'A friend',
        );
        expect(friend.friendEntity('unrelated-owner'), isNull);
        expect(requests.first['nonce'], isNot(requests.last['nonce']));
        expect(signatures.every((s) => s.length == 128), true);
        final before = requests.length;
        friend.toggleLike(key, identity.namespace);
        await client.notifyTaskCompleted(task, {'recipient': friend});
        expect(requests.length, before);
        client.disable();
        expect(store.read(0, 'pushAddress'), isNull);
        expect(
          () => PushNotifications(
            Uri.parse('http://example.com'),
            identity,
            store,
          ),
          throwsArgumentError,
        );
      } finally {
        await handling.cancel();
        await server.close(force: true);
        identity.close();
        friend.close();
      }
    },
  );
}
