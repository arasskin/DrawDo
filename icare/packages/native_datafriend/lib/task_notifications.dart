import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'icare_store.dart';
import 'push_notifications.dart';

typedef SendTaskNotification =
    Future<Map<String, dynamic>> Function(
      int task,
      Map<String, IcareStore> friends,
      String notificationId,
    );

/// Local delivery policy. The server verifies facts and deduplicates opaque IDs;
/// it does not know about recurrence or daily limits.
final class TaskNotifications {
  TaskNotifications({
    required this.mine,
    required this.myId,
    required this.friends,
    required this.send,
    required this.file,
    this.retryDelay = const Duration(seconds: 5),
  }) {
    // Restore before subscribing; already-completed tasks are only a baseline.
    // Corrupt state fails closed rather than silently forgetting delivery limits.
    if (file.existsSync()) {
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      if (saved['version'] != 1) {
        throw const FormatException('Unknown notification ledger');
      }
      for (final entry in (saved['jobs'] as Map<String, dynamic>).entries) {
        final data = entry.value as Map<String, dynamic>;
        final taskKey = mine.read(data['task'] as int, 'id');
        final heart = taskKey == null
            ? data['heart'] as String
            : taskKey as String;
        final job = _Job.fromJson({...data, 'heart': heart});
        _jobs['$heart/${job.date}'] = job;
      }
    }
    _view = mine.database.subscribe(_query, onChanged: _changed);
    _seen = _completed();
    retry();
  }
  final IcareStore mine;
  final String myId;
  final Map<String, IcareStore> Function() friends;
  final SendTaskNotification send;
  final File file;
  final Duration retryDelay;
  static const _query = DatafriendQuery([
    (QueryClause(QueryVariable(0), Attribute.kind, 'task'), false),
    (QueryClause(QueryVariable(0), Attribute.group, 'item'), false),
    (QueryClause(QueryVariable(0), Attribute.done, true), false),
    (
      QueryClause(QueryVariable(0), Attribute.completionId, QueryVariable(1)),
      true,
    ),
  ]);
  late final DatafriendView _view;
  late Map<int, String> _seen;
  final Map<String, _Job> _jobs = {};
  Future<void> _saving = Future.value();
  Timer? _timer;
  bool _closed = false, _queued = false, _sending = false;
  int _failures = 0;

  Map<int, String> _completed() => {
    for (final task in mine.ids(_query))
      task: mine.read(task, 'completionId') as String,
  };
  void _changed() {
    if (_closed || _queued) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      if (_closed) return;
      final current = _completed();
      var changed = false;
      for (final entry in current.entries) {
        if (_seen[entry.key] == entry.value) continue;
        final task = entry.key, heart = mine.heartKey(task);
        final date = mine.read(task, 'scheduledDate') as String;
        final key = '$heart/$date';
        final job = _jobs.putIfAbsent(
          key,
          () => _Job(task, heart, date, entry.value, IcareStore.newKey()),
        );
        job.task = task;
        job.completion = entry.value;
        for (final friend in friends().entries) {
          if (friend.key != myId &&
              friend.value.likedTaskHint(myId, heart) != null &&
              job.recipients[friend.key] != 'sent') {
            job.recipients[friend.key] = 'pending';
          }
        }
        changed = true;
      }
      _seen = current;
      for (final job in _jobs.values) {
        if (!_current(job)) {
          for (final recipient in job.recipients.keys.toList()) {
            if (job.recipients[recipient] == 'pending') {
              job.recipients[recipient] = 'cancelled';
              changed = true;
            }
          }
        }
      }
      if (changed) {
        _persist();
        retry();
      }
    });
  }

  bool _current(_Job job) =>
      mine.read(job.task, 'done') == true &&
      mine.read(job.task, 'completionId') == job.completion &&
      mine.read(job.task, 'scheduledDate') == job.date &&
      mine.heartKey(job.task) == job.heart;
  void _persist() {
    final data = jsonEncode({
      'version': 1,
      'jobs': {
        for (final entry in _jobs.entries) entry.key: entry.value.toJson(),
      },
    });
    // Retry a failed disk write using a newer full snapshot. Sends always await
    // the latest save, so a delivery ID cannot be sent before it is durable.
    _saving = _saving.catchError((Object _) {}).then((_) async {
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(data, flush: true);
      await temporary.rename(file.path);
    });
    // Observe errors even when no send is pending; the next retry saves again.
    unawaited(_saving.catchError((Object _) {}));
  }

  void retry() {
    if (_closed) return;
    _timer?.cancel();
    _timer = Timer(Duration.zero, _drain);
  }

  Future<void> _drain() async {
    if (_closed || _sending) return;
    _sending = true;
    try {
      _persist();
      await _saving;
      for (final job in _jobs.values.toList()) {
        if (_closed) return;
        if (!_current(job)) {
          job.recipients.updateAll(
            (_, state) => state == 'pending' ? 'cancelled' : state,
          );
          continue;
        }
        final available = friends();
        final targets = <String, IcareStore>{};
        for (final entry in job.recipients.entries.toList()) {
          if (entry.value != 'pending') continue;
          final friend = available[entry.key];
          if (friend == null) {
            job.recipients[entry.key] = 'cancelled';
            continue;
          }
          if (friend.likedTaskHint(myId, job.heart) == null) {
            // Wait for an unloaded replica, but an actual unlike cancels the
            // pending alert so rehearting later does not send it retroactively.
            if (friend.version > 0) job.recipients[entry.key] = 'cancelled';
            continue;
          }
          targets[entry.key] = friend;
        }
        if (targets.isEmpty) continue;
        // Freeze the attempt's recipients; edits may arrive while HTTP awaits.
        final task = job.task, completion = job.completion;
        _persist();
        await _saving;
        if (_closed) return;
        if (!_current(job) ||
            job.task != task ||
            job.completion != completion) {
          continue;
        }
        final result = await send(task, targets, job.notificationId);
        for (final raw in result['results'] as List) {
          final outcome = raw as Map;
          final recipient = outcome['owner'] as String;
          if (!targets.containsKey(recipient)) continue;
          final status = outcome['status'] as int;
          if (status == 200 || status == 208 || status == 504) {
            job.recipients[recipient] = 'sent';
          } else if (status == 403 || status == 410) {
            job.recipients[recipient] = 'cancelled';
          }
        }
        _persist();
        await _saving;
      }
      _persist();
      await _saving;
    } on PushNotificationException {
      // Sync lag, offline requests and provider failures all retry with the same ID.
    } catch (_) {
      // Network/storage failures never break task editing or forget the ledger.
    } finally {
      _sending = false;
      if (!_closed &&
          _jobs.values.any((job) => job.recipients.containsValue('pending'))) {
        final multiplier = 1 << (_failures < 4 ? _failures++ : 4);
        _timer?.cancel();
        _timer = Timer(retryDelay * multiplier, _drain);
      } else {
        _failures = 0;
      }
    }
  }

  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    _view.close();
    await _saving.catchError((Object _) {});
  }
}

final class _Job {
  _Job(this.task, this.heart, this.date, this.completion, this.notificationId);
  int task;
  final String heart, date, notificationId;
  String completion;
  final Map<String, String> recipients = {};
  factory _Job.fromJson(Map<String, dynamic> data) {
    final job = _Job(
      data['task'] as int,
      data['heart'] as String,
      data['date'] as String,
      data['completion'] as String,
      data['notificationId'] as String,
    );
    job.recipients.addAll((data['recipients'] as Map).cast<String, String>());
    return job;
  }
  Map<String, dynamic> toJson() => {
    'task': task,
    'heart': heart,
    'date': date,
    'completion': completion,
    'notificationId': notificationId,
    'recipients': recipients,
  };
}
