part of 'native_store.dart';

// Network sockets, reconciliation, signing and reconnection are owned by C.
// The host pumps the serialized native event loop on its own clock. A timer is
// the default for command-line callers; Flutter replaces it with its frame clock.
final class LittlebearConfig {
  LittlebearConfig({required this.host, this.port = 7777});
  final String host;
  final int port;
}

final class DatafriendSync {
  DatafriendSync._(this._store);
  final NativeStore _store;
  DatafriendNetwork push(
    LittlebearConfig config, {
    required LittlebearIdentity identity,
  }) {
    if (identity.namespace != _store.namespace) {
      throw ArgumentError('Owner identity mismatch');
    }
    return _store._attachNetwork(config, identity);
  }

  DatafriendNetwork subscribe(LittlebearConfig config) =>
      _store._attachNetwork(config, null);
}

typedef _PublicationNative =
    ffi.Void Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint64>,
      ffi.UintPtr,
    );

final class DatafriendNetwork {
  DatafriendNetwork._(this._store, this.config, LittlebearIdentity? identity) {
    // Keep the signer alive as long as the native attachment.
    _identity = identity;
    final n = _store._native;
    _open = n.library
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Uint8>,
            ffi.Uint16,
            ffi.Pointer<_Buffer>,
          ),
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Uint8>,
            int,
            ffi.Pointer<_Buffer>,
          )
        >('df_network_open');
    _push = n.library
        .lookupFunction<
          ffi.Uint32 Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_Buffer>,
          ),
          int Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_Buffer>,
          )
        >('df_network_push');
    _subscribe = n.library
        .lookupFunction<
          ffi.Uint32 Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Uint8>,
            ffi.Pointer<ffi.NativeFunction<_PublicationNative>>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_Buffer>,
          ),
          int Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Uint8>,
            ffi.Pointer<ffi.NativeFunction<_PublicationNative>>,
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<_Buffer>,
          )
        >('df_network_subscribe');
    _pump = n.library
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>, ffi.Uint64),
          void Function(ffi.Pointer<ffi.Void>, int)
        >('df_network_pump');
    _closeNative = n.library
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('df_network_close');
    _connected = n.library
        .lookupFunction<
          ffi.Int Function(ffi.Pointer<ffi.Void>),
          int Function(ffi.Pointer<ffi.Void>)
        >('df_network_connected');
    _error = n.library
        .lookupFunction<
          ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>),
          ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>)
        >('df_network_error');
    _handle = n.input(
      [...utf8.encode(config.host), 0],
      (host, _) => n.output((out) {
        final handle = _open(host, config.port, out);
        if (handle == ffi.nullptr) n.failure(out);
        return handle;
      }),
    );
    try {
      _publication = ffi.NativeCallable<_PublicationNative>.isolateLocal((
        ffi.Pointer<ffi.Void> _,
        ffi.Pointer<ffi.Uint64> views,
        int count,
      ) {
        // Native publication permits read-only view access. Capture each
        // summary now: the next apply replaces it before this pump returns.
        // User callbacks still run only after C has returned to Dart.
        for (var i = 0; i < count; ++i) {
          final id = views[i];
          final view = _store._views[id];
          if (view == null) continue;
          try {
            view._resetChanges = false;
            final next = view.changes;
            final previous = _changed[id];
            _changed[id] = previous == null
                ? next
                : DatafriendChanges._(
                    previous.reset || next.reset,
                    previous.membershipChanged || next.membershipChanged,
                    {...previous.entities, ...next.entities},
                    {...previous.attributes, ...next.attributes},
                  );
          } catch (_) {
            // Never propagate a Dart exception through a native callback.
            // Conservatively invalidate the view if its summary is unavailable.
            _changed[id] = const DatafriendChanges.reset();
          }
        }
      });
      n.output((out) {
        final channel = identity != null
            ? _push(_handle, _store._handle, identity._handle, out)
            : n.input(
                [...utf8.encode(_store.namespace), 0],
                (key, _) => _subscribe(
                  _handle,
                  _store._handle,
                  key,
                  _publication.nativeFunction,
                  ffi.nullptr,
                  out,
                ),
              );
        if (channel == 0) n.failure(out);
      });
      setAutomaticPump(true);
    } catch (_) {
      _closeNative(_handle);
      _publication.close();
      rethrow;
    }
  }
  final NativeStore _store;
  final LittlebearConfig config;
  LittlebearIdentity? _identity;
  late final ffi.Pointer<ffi.Void> _handle;
  late final ffi.NativeCallable<_PublicationNative> _publication;
  late final ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Uint8>,
    int,
    ffi.Pointer<_Buffer>,
  )
  _open;
  late final int Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<_Buffer>,
  )
  _push;
  late final int Function(
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<ffi.Uint8>,
    ffi.Pointer<ffi.NativeFunction<_PublicationNative>>,
    ffi.Pointer<ffi.Void>,
    ffi.Pointer<_Buffer>,
  )
  _subscribe;
  late final void Function(ffi.Pointer<ffi.Void>, int) _pump;
  late final void Function(ffi.Pointer<ffi.Void>) _closeNative;
  late final int Function(ffi.Pointer<ffi.Void>) _connected;
  late final ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>) _error;
  Timer? _timer;
  final Map<int, DatafriendChanges> _changed = {};
  bool _closed = false;
  Object? lastError;
  bool get connected => !_closed && _connected(_handle) != 0;
  void setAutomaticPump(bool enabled) {
    _timer?.cancel();
    _timer = null;
    if (enabled && !_closed) {
      _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => pump());
    }
  }

  void _schedule() {} // The next pump observes the committed native revision.
  void pump() {
    if (_closed) return;
    _identity?._check();
    _pump(_handle, 1500);
    final error = _error(_handle);
    if (error != ffi.nullptr && error.value != 0) {
      final bytes = <int>[];
      for (var i = 0; error[i] != 0; i++) {
        bytes.add(error[i]);
      }
      lastError = utf8.decode(bytes);
    } else {
      lastError = null;
    }
    final changed = Map<int, DatafriendChanges>.of(_changed);
    _changed.clear();
    for (final entry in changed.entries) {
      final view = _store._views[entry.key];
      if (view != null) {
        view._resetChanges = false;
        view._publishedChanges = entry.value;
        try {
          view.onChanged?.call();
        } finally {
          view._publishedChanges = null;
        }
      }
    }
    if (changed.isNotEmpty) _store.onPublished?.call();
  }

  /// On-demand counters; querying diagnostics never changes the pump cadence.
  /// Queue gauges cover parsed updates, excluding bytes still in the socket.
  Map<String, int> get statistics {
    if (_closed) throw StateError('Network is closed');
    final read = _store._native.library
        .lookupFunction<
          ffi.Pointer<ffi.Uint64> Function(ffi.Pointer<ffi.Void>),
          ffi.Pointer<ffi.Uint64> Function(ffi.Pointer<ffi.Void>)
        >('df_network_statistics');
    // uint64 fields in df_network_stats, in declaration order.
    const names = [
      'connections',
      'requests',
      'exchanges',
      'restarts',
      'signed_batches',
      'sent',
      'received',
      'reconcile_us',
      'sign_us',
      'apply_us',
      'request_us',
      'request_count',
      'optimistic_uploads',
      'optimistic_publications',
      'optimistic_fallbacks',
      'pump_calls',
      'pump_us',
      'pump_max_us',
      'pump_last_us',
      'pump_over_budget',
      'queued_updates',
      'queued_bytes',
      'oldest_update_us',
    ];
    final values = read(_handle).asTypedList(names.length);
    return Map.unmodifiable({
      for (var i = 0; i < names.length; i++) names[i]: values[i],
    });
  }

  Future<void> syncNow() async => pump();
  void _close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _closeNative(_handle);
    _publication.close();
    _identity = null;
  }
}
