import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:native_datafriend/icare_store.dart';
import 'view_state.dart';

/// Handles both OS entry points. A newer tap wins over a delayed launch message.
class NotificationTapHandler {
  NotificationTapHandler({
    required this.initialMessage,
    required this.openedMessages,
    required this.onOpen,
  });
  final Future<RemoteMessage?> Function() initialMessage;
  final Stream<RemoteMessage> openedMessages;
  final void Function(Map<String, dynamic>) onOpen;
  StreamSubscription<RemoteMessage>? _subscription;
  bool _started = false, _disposed = false;
  int _events = 0;
  final _handled = <String>{};

  void _open(RemoteMessage message) {
    if (_disposed) return;
    final id = message.messageId;
    if (id != null && !_handled.add(id)) return;
    if (_handled.length > 32) _handled.remove(_handled.first);
    onOpen(message.data);
  }

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _subscription = openedMessages.listen((message) {
      _events++;
      _open(message);
    });
    final events = _events;
    try {
      final message = await initialMessage();
      if (!_disposed && _events == events && message != null) _open(message);
    } catch (_) {
      // Launch lookup failure must not disable later notification taps.
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
  }
}

/// Queues an existing friend until the friends page has mounted. No task lookup
/// or scroll change is needed: a notification opens the person's current list.
class NotificationFriendNavigation extends ChangeNotifier {
  NotificationFriendNavigation({
    required this.store,
    required this.pages,
    required this.navigation,
    this.beforeOpen,
  });
  final IcareStore store;
  final PageController pages;
  final ViewState navigation;
  final VoidCallback? beforeOpen;
  int? _pending;
  bool _disposed = false;
  bool get hasPending => _pending != null;

  bool open(Map<String, dynamic> data) {
    final sender = data['sender'];
    if (_disposed ||
        data['type'] != 'task_completed' ||
        sender is! String ||
        !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sender)) {
      return false;
    }
    final friend = store.friendEntity(sender.toLowerCase());
    if (friend == null) return false; // Removed friends are never re-added.
    _pending = friend;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || _pending == null) return;
      FocusManager.instance.primaryFocus?.unfocus();
      beforeOpen?.call();
      navigation.rememberPage(0);
      if (pages.hasClients) pages.jumpToPage(0);
      notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  int? take() {
    final friend = _pending;
    if (_disposed ||
        friend == null ||
        !pages.hasClients ||
        (pages.page ?? 0).abs() > .001) {
      return null;
    }
    _pending = null;
    if (store.read(friend, 'kind') != 'friend') return null;
    navigation.rememberFriend(friend);
    return friend;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class NotificationFriendScope
    extends InheritedNotifier<NotificationFriendNavigation> {
  const NotificationFriendScope({
    super.key,
    required NotificationFriendNavigation navigation,
    required super.child,
  }) : super(notifier: navigation);
}

/// The friend page supplies its normal expansion animation and icon geometry.
class NotificationFriendListener extends StatefulWidget {
  const NotificationFriendListener({
    super.key,
    required this.onOpen,
    required this.child,
  });
  final ValueChanged<int> onOpen;
  final Widget child;
  @override
  State<NotificationFriendListener> createState() =>
      _NotificationFriendListenerState();
}

class _NotificationFriendListenerState
    extends State<NotificationFriendListener> {
  bool _scheduled = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final navigation = context
        .dependOnInheritedWidgetOfExactType<NotificationFriendScope>()
        ?.notifier;
    if (_scheduled || navigation == null || !navigation.hasPending) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final friend = navigation.take();
      if (friend != null) widget.onOpen(friend);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
