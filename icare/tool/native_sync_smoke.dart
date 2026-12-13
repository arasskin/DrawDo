import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:native_datafriend/icare_store.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    throw ArgumentError('Usage: native_sync_smoke.dart LIBRARY HOST PORT');
  }
  final directory = Directory.systemTemp.createTempSync('icare-sync-');
  final identity = LittlebearIdentity.ephemeralForTesting(libraryPath: args[0]);
  final owner = IcareStore(
    '${directory.path}/owner',
    identity.namespace,
    libraryPath: args[0],
  );
  final replica = IcareStore(
    '${directory.path}/replica',
    identity.namespace,
    libraryPath: args[0],
  );
  final view = replica.database.subscribe(replica.tasksQuery());
  var publications = 0;
  view.onChanged = () => publications++;
  Future<void> until(bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!ready()) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          'Native sync timed out: ${owner.database.network?.lastError}; ${replica.database.network?.lastError}',
        );
      }
      owner.database.network?.pump();
      replica.database.network?.pump();
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
  }

  try {
    final task = owner.addTask('Native sync fixture', '2028-02-29');
    const unknown = 0xffffffff;
    owner.database.edit(add: [Triple(task, unknown, 'opaque')]);
    owner.push(identity, args[1], int.parse(args[2]));
    replica.follow(args[1], int.parse(args[2]));
    // Exercise the same explicit pump used by the Flutter frame ticker.
    owner.database.network!.setAutomaticPump(false);
    replica.database.network!.setAutomaticPump(false);
    await until(
      () =>
          replica.read(task, 'done') == false &&
          replica.read(task, 'scheduledDate') == '2028-02-29' &&
          replica.database.read(task, unknown) == 'opaque',
    );
    owner.toggleTask(task);
    owner.database.edit(add: [Triple(task, unknown, 'changed')]);
    await until(
      () =>
          replica.read(task, 'done') == true &&
          replica.database.read(task, unknown) == 'changed',
    );
    // Each edit is visible to a separate native replica before submission.
    for (final title in ['L', 'Li', 'Liv', 'Live', '', 'Live again']) {
      owner.editTask(task, title, deleteWhenEmpty: false);
      await until(() => replica.read(task, 'title') == title);
      if (replica.read(task, 'kind') != 'task') {
        throw StateError('Clearing an active editor deleted the task');
      }
    }
    // An unfinished insertion row is visible before it becomes a real task.
    final adder = owner.ensureAddRow('2028-02-29');
    owner.ensureMainListDay('2028-02-29');
    for (final text in ['D', 'Dr', 'Draft', 'Draf', '', 'Still typing']) {
      owner.set(adder, 'title', text);
      await until(() => replica.read(adder, 'title') == text);
      if (replica.read(adder, 'group') != 'add' ||
          replica.ids(replica.tasksQuery()).contains(adder) ||
          !replica.ids(replica.mainListRowsQuery()).contains(adder)) {
        throw StateError(
          'A streamed draft must remain a visible insertion row',
        );
      }
    }
    owner.set(adder, 'title', '');
    // Presence uses the same fact stream; no separate server or slower clock.
    for (final delta in [0.0, 8.0, 24.0, -12.0]) {
      final wire = jsonEncode({
        'task': task,
        'time': DateTime.now().millisecondsSinceEpoch,
        'x': delta,
        'y': delta * 3,
      });
      owner.set(0, 'taskDrag', wire);
      await until(() => replica.read(0, 'taskDrag') == wire);
    }
    owner.set(0, 'taskDrag', '');
    await until(() => replica.read(0, 'taskDrag') == '');
    // Build up a real server-fed backlog while this receiver is paused.
    final burstA = owner.addTask('Before A', '2028-02-29');
    final burstB = owner.addTask('Before B', '2028-02-29');
    await until(() => replica.read(burstB, 'title') == 'Before B');
    final titles = replica.database.subscribe(
      DatafriendQuery([
        (const QueryClause(QueryVariable(0), Attribute.kind, 'task'), false),
        (
          const QueryClause(
            QueryVariable(0),
            Attribute.title,
            QueryVariable(1),
          ),
          true,
        ),
      ]),
    );
    final cachedTitles = <int, Object?>{
      burstA: replica.read(burstA, 'title'),
      burstB: replica.read(burstB, 'title'),
    };
    titles.onChanged = () {
      final changes = titles.changes;
      for (final id in changes.reset ? [burstA, burstB] : changes.entities) {
        cachedTitles[id] = replica.read(id, 'title');
      }
    };
    try {
      final sender = owner.database.network!;
      final receiver = replica.database.network!;
      for (var i = 0; i < 20; i++) {
        final sentBefore = sender.statistics['sent']!;
        owner.editTask(i.isEven ? burstA : burstB, 'Burst $i');
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (sender.statistics['sent'] == sentBefore) {
          sender.pump();
          if (DateTime.now().isAfter(deadline)) {
            throw StateError('Burst upload timed out');
          }
          await Future<void>.delayed(const Duration(milliseconds: 8));
        }
        // Only the sender runs; each delta is sent separately while the slow
        // receiver accumulates updates in its socket, without losing ordering.
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      var pumps = 0, largestBatch = 0, queuedPeak = 0;
      final catchUp = Stopwatch()..start();
      while (replica.read(burstB, 'title') != 'Burst 19') {
        final before = receiver.statistics['optimistic_publications']!;
        receiver.pump();
        final stats = receiver.statistics;
        final batch = stats['optimistic_publications']! - before;
        if (batch > largestBatch) largestBatch = batch;
        if (stats['queued_updates']! > queuedPeak) {
          queuedPeak = stats['queued_updates']!;
        }
        if (++pumps > 100) throw StateError('Slow receiver failed to catch up');
        await Future<void>.delayed(const Duration(milliseconds: 33));
      }
      if (cachedTitles[burstA] != 'Burst 18' ||
          cachedTitles[burstB] != 'Burst 19') {
        throw StateError(
          'Batched query change summaries lost an earlier update: $cachedTitles',
        );
      }
      if (largestBatch < 2) throw StateError('No multi-update pump exercised');
      // ignore: avoid_print
      print(
        'Paused receiver caught 20 ordered updates in $pumps pumps / ${catchUp.elapsedMilliseconds}ms at a simulated 30fps; largest batch=$largestBatch, sampled queue peak=$queuedPeak. ${receiver.statistics}',
      );
    } finally {
      titles.close();
    }
    owner.editTask(burstA, '');
    owner.editTask(burstB, '');
    await until(
      () =>
          replica.read(burstA, 'title') == null &&
          replica.read(burstB, 'title') == null,
    );
    final writer = owner.beginStroke('home', 'red', .1, 100);
    final expectedPoints = <double>[.1, 100];
    final writeTimes = <int>[];
    for (var i = 1; i <= 260; i++) {
      final x = .1 + i / 10000, y = 100 + i / 10;
      final watch = Stopwatch()..start();
      writer.append(x, y);
      writeTimes.add(watch.elapsedMicroseconds);
      expectedPoints.addAll([x, y]);
      await Future<void>.delayed(const Duration(milliseconds: 8));
      if (i == 80) {
        await until(() => replica.strokePoints(writer.id).length >= 100);
      }
    }
    // A long stroke crosses chunk boundaries and reaches the replica while
    // still active. Finishing does not create another stroke or copy its data.
    await until(
      () => replica.strokePoints(writer.id).length == expectedPoints.length,
    );
    final received = replica.strokePoints(writer.id);
    for (var i = 0; i < received.length; i++) {
      if (received[i] != expectedPoints[i]) {
        throw StateError('Lost/reordered point $i');
      }
    }
    writer.finish();
    for (var step = 1; step <= 3; step++) {
      final transformed = [
        for (var i = 0; i < expectedPoints.length; i++)
          expectedPoints[i] + (i.isEven ? step * .01 : step * 4.0),
      ];
      owner.updateStrokePoints(writer.id, transformed);
      await until(() {
        final points = replica.strokePoints(writer.id);
        return points.length == transformed.length &&
            List.generate(
              points.length,
              (i) => points[i] == transformed[i],
            ).every((same) => same);
      });
    }
    writeTimes.sort();
    // ignore: avoid_print
    print(
      '260 immediate native stroke writes: p50=${writeTimes[130]}us, p95=${writeTimes[247]}us, max=${writeTimes.last}us (host-side database time, not UI frame timing).',
    );
    owner.eraseStrokes([writer.id]);
    await until(() => replica.ids(replica.strokesQuery()).isEmpty);
    owner.editTask(task, '');
    await until(
      () =>
          replica.read(task, 'title') == null &&
          replica.database.read(task, unknown) == null,
    );
    if (publications < 2) throw StateError('Missing native query publications');
    // ignore: avoid_print
    print(
      'Native signed sync passed: per-character edits, active stroke streaming, live transforms with explicit pumping, and typed/unknown-attribute create, update, delete; $publications query publications.',
    );
  } finally {
    view.close();
    replica.close();
    owner.close();
    identity.close();
    directory.deleteSync(recursive: true);
  }
}
