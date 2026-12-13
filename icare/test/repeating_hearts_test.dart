import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:cljd_icare/friend_view_overlay.dart';
import 'package:cljd_icare/cljd-out/icare/ui/screens/pages/queridos/todo-list.dart'
    as friends;

const library = '/tmp/icare-native-datafriend/libdatafriend.dylib';
const day = '2031-04-17';
void main() {
  late Directory dir;
  late IcareStore owner, viewer;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('icare-hearts-');
    owner = IcareStore('${dir.path}/owner', 'owner', libraryPath: library);
    viewer = IcareStore('${dir.path}/viewer', 'viewer', libraryPath: library);
  });
  tearDown(() {
    owner.close();
    viewer.close();
    dir.deleteSync(recursive: true);
  });
  int repeat() {
    final task = owner.addTask('Walk', day);
    owner.setRepeatWeekdays(task, 127, todayDate: day);
    owner.ensureRepeatingTasks(day, '2031-04-20');
    return task;
  }

  int occurrence(String date) => owner.ids(owner.tasksQuery(date)).single;

  test('hearts stay on one occurrence, while Tomorrow preserves that task', () {
    final task = repeat();
    final key = owner.heartKey(task);
    viewer.toggleLike(key, 'owner');
    final next = occurrence('2031-04-18');
    expect(owner.heartKey(next), isNot(key));
    expect(viewer.likedTaskHint('owner', owner.heartKey(next)), isNull);
    owner.ensureMainListDay('2031-04-18');
    expect(viewer.likedTaskHint('owner', owner.heartKey(next)), isNull);
    owner.setRepeatWeekdays(next, 31, todayDate: day);
    expect(owner.heartKey(next), isNot(key));
    owner.taskTomorrow(task, fromDate: day);
    expect(owner.read(task, 'scheduledDate'), '2031-04-18');
    expect(owner.heartKey(task), key);
    expect(owner.read(task, 'heartKey'), key);
    expect(viewer.likedTaskHint('owner', key), isNotNull);
    final copy = owner.taskTomorrow(
      task,
      keepToday: true,
      fromDate: '2031-04-18',
    );
    expect(viewer.likedTaskHint('owner', owner.heartKey(copy)), isNull);
  });

  test(
    'v8 shared hearts stop propagating without changing task identities or ranks',
    () {
      final first = repeat(), next = occurrence('2031-04-18');
      final original = owner.read(first, 'id') as String;
      final nextKey = owner.read(next, 'id') as String;
      final ranks = owner.ids(owner.tasksQuery(), 'order');
      final series = owner.read(first, 'repeatSeries') as int;
      owner.database.edit(
        add: [
          Triple(0, Attribute.schemaVersion, 8),
          Triple(series, Attribute.heartKey, original),
          for (final id in ranks) Triple(id, Attribute.heartKey, original),
        ],
      );
      viewer.toggleLike(original, 'owner');
      owner.upgradeCalendar(day);
      expect(owner.version, IcareStore.currentVersion);
      expect(owner.ids(owner.tasksQuery(), 'order'), ranks);
      expect(owner.read(series, 'heartKey'), isNull);
      expect(owner.read(next, 'id'), nextKey);
      for (final id in ranks) {
        expect(owner.read(id, 'heartKey'), owner.read(id, 'id'));
      }
      final revision = owner.database.revision;
      viewer.migrateFriendHearts('owner', owner);
      expect(owner.database.revision, revision);
      expect(viewer.likedTaskHint('owner', original), isNotNull);
      expect(viewer.likedTaskHint('owner', nextKey), isNull);
      viewer.toggleLike(nextKey, 'owner');
      viewer.migrateFriendHearts('owner', owner);
      expect(viewer.likedTaskHint('owner', nextKey), isNotNull);
      viewer.toggleLike(nextKey, 'owner');
      viewer.migrateFriendHearts('owner', owner);
      expect(viewer.likedTaskHint('owner', nextKey), isNull);
      viewer.flush();
      viewer.close();
      viewer = IcareStore('${dir.path}/viewer', 'viewer', libraryPath: library);
      expect(viewer.likedTaskHint('owner', nextKey), isNull);
    },
  );

  test('v7 occurrence hearts remain independent when remote facts arrive', () {
    final first = repeat(), next = occurrence('2031-04-18');
    final nextKey = owner.read(next, 'id') as String;
    owner.database.edit(
      remove: owner.facts().where((t) => t.attribute == 'heartKey'),
      add: [Triple(0, Attribute.schemaVersion, 7)],
    );
    viewer.database.edit(
      add: viewer.preferenceFacts(100, nextKey, 'owner', true, 2),
    );
    viewer.migrateFriendHearts('owner', owner);
    owner.upgradeCalendar(day);
    viewer.migrateFriendHearts('owner', owner);
    expect(viewer.likedTaskHint('owner', owner.heartKey(first)), isNull);
    expect(viewer.likedTaskHint('owner', nextKey), 100);
    expect(viewer.read(100, 'order'), 2);
  });

  testWidgets(
    'read-only friend rows heart repeating occurrences independently',
    (tester) async {
      repeat();
      final first = occurrence(day), next = occurrence('2031-04-18');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverList.builder(
                  itemCount: 2,
                  itemBuilder: (_, index) {
                    final id = [first, next][index];
                    return friends.task_view(
                          viewer,
                          owner,
                          'owner',
                          id,
                          owner.read(id, 'id'),
                        )
                        as Widget;
                  },
                ),
              ],
            ),
          ),
        ),
      );
      List<bool> hearts() => tester
          .widgetList<FriendHeartButton>(find.byType(FriendHeartButton))
          .map((w) => w.liked)
          .toList();
      expect(tester.takeException(), isNull);
      expect(find.text('Walk'), findsNWidgets(2));
      expect(hearts(), [false, false]);
      await tester.tap(find.byType(FriendHeartButton).last);
      await tester.pump();
      expect(hearts(), [false, true]);
      await tester.tap(find.byType(FriendHeartButton).first);
      await tester.pump();
      expect(hearts(), [true, true]);
      owner.taskTomorrow(next, fromDate: '2031-04-18');
      await tester.pump();
      expect(hearts(), [true, true]);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
