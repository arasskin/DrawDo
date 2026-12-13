import 'dart:convert';
import 'dart:io';
import 'icare_store.dart';

/// iCare's explicit notification endpoint client. Call after completing a task;
/// callers retry 409/503 after sync catches up, keeping the same completion ID.
/// No FCM credential or raw installation ID is ever included in a notification request.
final class PushNotifications {
  PushNotifications(
    this.endpoint,
    this.identity,
    this.mine, {
    this.audience = 'icare-push-v1',
    bool allowLoopbackForTesting = false,
  }) {
    if (endpoint.scheme != 'https' &&
        !(allowLoopbackForTesting &&
            endpoint.scheme == 'http' &&
            endpoint.host == '127.0.0.1')) {
      throw ArgumentError('Push endpoint must use HTTPS');
    }
    if (endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw ArgumentError('Expected an endpoint origin without credentials');
    }
  }
  final Uri endpoint;
  final LittlebearIdentity identity;
  final IcareStore mine;
  final String audience;

  /// Call for each FCM onRegistered installation ID. Only the encrypted, owner-bound address
  /// is published in shared DataFriend state. Current identity = one device.
  Future<void> registerInstallation(String installationId) async {
    final result = await _post('/v1/register', {'fid': installationId});
    final address = result['address'];
    if (address is! String || address.isEmpty) {
      throw const FormatException('Missing push address');
    }
    mine.set(0, 'pushAddress', address);
  }

  void disable() {
    final address = mine.read(0, 'pushAddress');
    if (address != null) {
      mine.database.edit(remove: [Triple(0, Attribute.pushAddress, address)]);
    }
  }

  /// Supply the existing synced friend stores, keyed by their owner public ID.
  /// They supply heart hints and each recipient's name for the sender.
  /// The service rechecks permission; display text remains a client decision.
  Future<Map<String, dynamic>> notifyTaskCompleted(
    int task,
    Map<String, IcareStore> friends, {
    String? notificationId,
  }) async {
    if (mine.read(task, 'kind') != 'task' ||
        mine.read(task, 'group') != 'item' ||
        mine.read(task, 'done') != true) {
      throw StateError('Expected a completed task');
    }
    final heartKey = mine.heartKey(task);
    final completion = mine.read(task, 'completionId') as String?;
    if (completion == null) throw StateError('Task has no completion ID');
    final recipients = <Map<String, Object>>[];
    for (final friend in friends.entries) {
      final hint = friend.value.likedTaskHint(identity.namespace, heartKey);
      if (hint != null) {
        final friendHint = friend.value.friendEntity(identity.namespace);
        final name = friendHint == null
            ? null
            : friend.value.read(friendHint, 'name');
        final subtitle =
            name is String &&
                name.trim().isNotEmpty &&
                name.trim() != 'long press'
            ? _displayText(name, 120)
            : 'A friend';
        recipients.add({
          'owner': friend.key,
          'preference': hint,
          'subtitle': subtitle.isEmpty ? 'A friend' : subtitle,
          'notification': notificationId ?? completion,
        });
      }
    }
    final title = _displayText(mine.read(task, 'title') as String, 600);
    final results = <dynamic>[];
    for (var i = 0; i < recipients.length; i += 16) {
      final response = await _post('/v1/notify', {
        'task': task,
        'completion': completion,
        'title': title.isEmpty ? 'Completed task' : title,
        'recipients': recipients.skip(i).take(16).toList(),
      });
      results.addAll(response['results'] as List<dynamic>);
    }
    return {'results': results};
  }

  static String _displayText(String text, int maxBytes) {
    final result = StringBuffer();
    var length = 0;
    for (final rune in text.runes) {
      final character = String.fromCharCode(
        rune < 32 || rune == 127 ? 32 : rune,
      );
      final bytes = utf8.encode(character).length;
      if (length + bytes > maxBytes) break;
      result.write(character);
      length += bytes;
    }
    return result.toString().trim();
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, Object> fields,
  ) async {
    final body = utf8.encode(
      jsonEncode({
        'sender': identity.namespace,
        'audience': audience,
        'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'nonce': IcareStore.newKey(),
        ...fields,
      }),
    );
    final signature = identity
        .signMessage('icare.push.v1.POST$path', body)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(endpoint.resolve(path));
      request.followRedirects = false;
      request.headers.set('Content-Type', 'application/json');
      request.headers.set('X-Push-Signature', signature);
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close().timeout(
        const Duration(seconds: 90),
      );
      final chunks = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        chunks.addAll(chunk);
        if (chunks.length > 65536) {
          throw const FormatException('Oversized push reply');
        }
      }
      if (response.statusCode != 200) {
        throw PushNotificationException(response.statusCode);
      }
      return jsonDecode(utf8.decode(chunks)) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}

final class PushNotificationException implements Exception {
  const PushNotificationException(this.status);
  final int status;
  @override
  String toString() => 'Push notification service returned $status';
}
