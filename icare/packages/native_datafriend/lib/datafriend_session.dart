import 'dart:async';
import 'icare_store.dart';

/// Owns native stores/connections, not rendering state or widget identities.
final class DataFriend {
  DataFriend(
    this.mine,
    this.identity,
    this.directory, {
    this.host = '147.182.181.182',
    this.port = 7777,
  });
  final IcareStore mine;
  final LittlebearIdentity identity;
  final String directory, host;
  final int port;
  final Map<String, IcareStore> _replicas = {};
  final Map<String, DatafriendView> _heartMigrations = {};
  final Set<String> _pendingHeartMigrations = {};
  bool _frameDriven = false;
  bool _closed = false;
  String get myId => identity.namespace;
  Map<String, IcareStore> get friendStores => Map.unmodifiable(_replicas);
  IcareStore friend(String key) {
    // A self-friend reads the live local store, without a server round trip.
    if (key == myId) {
      _watchHeartKeys(key, mine);
      return mine;
    }
    return _replicas.putIfAbsent(key, () {
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
        throw ArgumentError('Invalid friend ID');
      }
      final store = IcareStore('$directory/friends/$key', key);
      try {
        store.follow(host, port);
        store.database.network?.setAutomaticPump(!_frameDriven);
        _watchHeartKeys(key, store);
        return store;
      } catch (_) {
        store.close();
        rethrow;
      }
    });
  }

  void _watchHeartKeys(String owner, IcareStore store) {
    if (_heartMigrations.containsKey(owner)) return;
    void migrate() {
      if (_closed || !_pendingHeartMigrations.add(owner)) return;
      // Native query callbacks cannot edit a store while it publishes results.
      scheduleMicrotask(() {
        _pendingHeartMigrations.remove(owner);
        if (!_closed) mine.migrateFriendHearts(owner, store);
      });
    }

    _heartMigrations[owner] = store.database.subscribe(
      store.heartKeysQuery(),
      onChanged: migrate,
    );
    migrate();
  }

  void start() {
    mine.ensureMainListDay();
    mine.push(identity, host, port);
    mine.database.network?.setAutomaticPump(!_frameDriven);
    for (final id in mine.ids(mine.friendsQuery())) {
      friend(mine.read(id, 'owner') as String);
    }
  }

  void addFriend(String key) {
    final id = mine.addFriend(key);
    if (id != 0) friend(mine.read(id, 'owner') as String);
  }

  void setFrameDriven(bool enabled) {
    if (_closed) return;
    _frameDriven = enabled;
    for (final store in [mine, ..._replicas.values]) {
      store.database.network?.setAutomaticPump(!enabled);
    }
  }

  void pump() {
    if (_closed) return;
    for (final store in [mine, ..._replicas.values]) {
      store.database.network?.pump();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final view in _heartMigrations.values) {
      view.close();
    }
    _heartMigrations.clear();
    for (final replica in _replicas.values) {
      replica.close();
    }
    _replicas.clear();
    mine.close();
    identity.close();
  }
}
