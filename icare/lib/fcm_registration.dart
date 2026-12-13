import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:native_datafriend/datafriend_session.dart';
import 'package:native_datafriend/icare_store.dart';
import 'package:native_datafriend/push_notifications.dart';
import 'package:native_datafriend/task_notifications.dart';
import 'firebase_options.dart';
import 'app_notice.dart';
import 'notification_navigation.dart';
import 'view_state.dart';

/// The adapter keeps SDK initialization out of the database and widget queries.
abstract interface class MessagingRegistration {
  Future<void> initialize();
  Future<bool> permission({bool request = false});
  Future<void> enable();
  Future<bool> appleTokenReady();
  Future<void> register();
  Stream<String> get registered;
  Stream<String> get unregistered;
}

final class FirebaseRegistration implements MessagingRegistration {
  @override
  Future<void> initialize() async {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    await FirebaseMessaging.instance
        .setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
  }

  @override
  Future<bool> permission({bool request = false}) async {
    var settings = await FirebaseMessaging.instance.getNotificationSettings();
    if (request &&
        settings.authorizationStatus == AuthorizationStatus.notDetermined) {
      settings = await FirebaseMessaging.instance.requestPermission();
    }
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<void> enable() => FirebaseMessaging.instance.setAutoInitEnabled(true);
  @override
  Future<bool> appleTokenReady() async =>
      !Platform.isIOS ||
      await FirebaseMessaging.instance.getAPNSToken() != null;
  @override
  Future<void> register() => FirebaseMessaging.instance.register();
  @override
  Stream<String> get registered => FirebaseMessaging.instance.onRegistered;
  @override
  Stream<String> get unregistered => FirebaseMessaging.instance.onUnregistered;
}

enum PushRegistrationStatus {
  idle,
  initializing,
  permissionDenied,
  waitingForApple,
  registering,
  registered,
  publishing,
  published,
  retrying,
}

/// Starts independently of app/database boot, and republishes changed FIDs.
/// Raw identifiers stay private; only the service's sealed address is shared.
final class FcmRegistrationController extends ChangeNotifier {
  FcmRegistrationController({
    required this.messaging,
    required this.clearAddress,
    this.publish,
    this.diagnostics,
    this.onInitialized,
    this.retryDelay = const Duration(seconds: 5),
  });
  final MessagingRegistration messaging;
  final Future<void> Function(String)? publish;
  final void Function() clearAddress;
  final File? diagnostics;
  final VoidCallback? onInitialized;
  final Duration retryDelay;
  PushRegistrationStatus status = PushRegistrationStatus.idle;
  String? installationId;
  bool _initialized = false, _allowed = false, _starting = false;
  bool _publishing = false, _disposed = false;
  bool _permissionRequested = false;
  String? _publishedId;
  StreamSubscription<String>? _registered, _unregistered;
  Timer? _retry;
  int _failures = 0, _registrationEvents = 0;
  Future<void> _saving = Future<void>.value();

  void _state(PushRegistrationStatus next) {
    if (_disposed) return;
    status = next;
    // A private diagnostic file enables registration checks without logging an
    // identifier to the console or adding a settings/debug surface to the app.
    final file = diagnostics;
    if (file != null) {
      final snapshot = jsonEncode({
        'status': next.name,
        'installationId': installationId,
        'serviceConfigured': publish != null,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      _saving = _saving
          .then((_) async {
            await file.parent.create(recursive: true);
            final temporary = File('${file.path}.tmp');
            await temporary.writeAsString(snapshot, flush: true);
            await temporary.rename(file.path);
          })
          .catchError((Object _) {
            /* Diagnostics must not block registration. */
          });
    }
    notifyListeners();
  }

  Future<void> start({bool requestPermission = false}) async {
    if (_disposed) return;
    _permissionRequested |= requestPermission;
    if (_starting) return;
    _starting = true;
    _retry?.cancel();
    try {
      if (!_initialized) {
        _state(PushRegistrationStatus.initializing);
        await messaging.initialize().timeout(const Duration(seconds: 20));
        if (_disposed) return;
        _registered = messaging.registered.listen(
          _onRegistered,
          onError: (Object _) => _scheduleRetry(),
        );
        _unregistered = messaging.unregistered.listen(
          _onUnregistered,
          onError: (Object _) => _scheduleRetry(),
        );
        _initialized = true;
        onInitialized?.call();
      }
      final request = _permissionRequested;
      _permissionRequested = false;
      _allowed = await messaging.permission(request: request);
      if (_disposed) return;
      if (!_allowed) {
        installationId = null;
        _publishedId = null;
        clearAddress();
        _state(PushRegistrationStatus.permissionDenied);
        return;
      }
      await messaging.enable();
      if (_disposed) return;
      if (!await messaging.appleTokenReady()) {
        _state(PushRegistrationStatus.waitingForApple);
        _scheduleRetry(changeStatus: false);
        return;
      }
      if (_disposed) return;
      _state(PushRegistrationStatus.registering);
      final eventsBeforeRegister = _registrationEvents;
      await messaging.register().timeout(const Duration(seconds: 20));
      if (_disposed) return;
      // register() emits onRegistered asynchronously. A timeout/retry also
      // covers a missing native callback or temporary connectivity loss.
      if (_registrationEvents == eventsBeforeRegister) {
        if (installationId == null) {
          _scheduleRetry(changeStatus: false);
        } else {
          await _publish();
        }
      }
    } catch (_) {
      _scheduleRetry();
    } finally {
      _starting = false;
      // A heart tap during initialization or a resume check must not be lost.
      if (_permissionRequested && !_disposed && _initialized) {
        unawaited(start());
      }
    }
  }

  void _onRegistered(String id) {
    if (_disposed || !_allowed || id.isEmpty) return;
    _registrationEvents++;
    installationId = id;
    _retry?.cancel();
    _state(PushRegistrationStatus.registered);
    unawaited(_publish());
  }

  void _onUnregistered(String id) {
    if (_disposed || id != installationId) return;
    installationId = null;
    _publishedId = null;
    clearAddress();
    _state(PushRegistrationStatus.idle);
  }

  Future<void> _publish() async {
    if (_disposed || _publishing || !_allowed || installationId == null) return;
    if (publish == null) {
      _state(PushRegistrationStatus.registered);
      _failures = 0;
      return;
    }
    _publishing = true;
    try {
      while (!_disposed &&
          _allowed &&
          installationId != null &&
          installationId != _publishedId) {
        final id = installationId!;
        _state(PushRegistrationStatus.publishing);
        await publish!(id);
        if (_disposed) return;
        if (!_allowed || installationId == null) {
          clearAddress(); // A permission/unregister event can race an HTTP reply.
          return;
        }
        _publishedId = id;
      }
      if (!_disposed && _allowed && installationId != null) {
        _failures = 0;
        _retry?.cancel();
        _state(PushRegistrationStatus.published);
      }
    } catch (_) {
      _scheduleRetry();
    } finally {
      _publishing = false;
    }
  }

  void _scheduleRetry({bool changeStatus = true}) {
    if (_disposed) return;
    if (changeStatus) _state(PushRegistrationStatus.retrying);
    _retry?.cancel();
    final multiplier = 1 << (_failures < 6 ? _failures++ : 6);
    _retry = Timer(retryDelay * multiplier, () => unawaited(start()));
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    unawaited(_registered?.cancel());
    unawaited(_unregistered?.cancel());
    super.dispose();
  }
}

class FcmRegistrationHost extends StatefulWidget {
  const FcmRegistrationHost({
    super.key,
    required this.session,
    required this.pages,
    required this.child,
  });
  final DataFriend session;
  final PageController pages;
  final Widget child;

  /// Called only when the user likes a task, never during startup or resume.
  static void requestPermission(BuildContext context) {
    final host = context.findAncestorStateOfType<_FcmRegistrationHostState>();
    unawaited(host?._registration?.start(requestPermission: true));
  }

  @override
  State<FcmRegistrationHost> createState() => _FcmRegistrationHostState();
}

class _FcmRegistrationHostState extends State<FcmRegistrationHost>
    with WidgetsBindingObserver {
  FcmRegistrationController? _registration;
  TaskNotifications? _taskNotifications;
  StreamSubscription<RemoteMessage>? _foregroundMessages;
  late final NotificationFriendNavigation _navigation;
  NotificationTapHandler? _notificationTaps;
  @override
  void initState() {
    super.initState();
    _navigation = NotificationFriendNavigation(
      store: widget.session.mine,
      pages: widget.pages,
      navigation: viewState,
      beforeOpen: () {
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      },
    );
    if (!Platform.isIOS && !Platform.isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    _notificationTaps = NotificationTapHandler(
      initialMessage: () => FirebaseMessaging.instance.getInitialMessage(),
      openedMessages: FirebaseMessaging.onMessageOpenedApp,
      onOpen: _navigation.open,
    );
    if (Platform.isAndroid) {
      // Android's SDK displays background alerts; foreground arrivals use the
      // app's existing notice style. iOS uses its native presentation options.
      _foregroundMessages = FirebaseMessaging.onMessage.listen((message) {
        final body = message.notification?.body;
        if (mounted &&
            message.data['type'] == 'task_completed' &&
            body != null) {
          final title = message.notification?.title;
          AppNotice.show(
            context,
            title ?? body,
            subtitle: title == null ? null : body,
            onTap: () => _navigation.open(message.data),
          );
        }
      });
    }
    const endpoint = String.fromEnvironment(
      'ICARE_PUSH_ENDPOINT',
      defaultValue: 'https://alexanderosherrasskinklosky.com',
    );
    final session = widget.session;
    final client = endpoint.isEmpty
        ? null
        : PushNotifications(
            Uri.parse(endpoint),
            session.identity,
            session.mine,
            audience: const String.fromEnvironment(
              'ICARE_PUSH_AUDIENCE',
              defaultValue: 'icare-push-v1',
            ),
          );
    _registration = FcmRegistrationController(
      messaging: FirebaseRegistration(),
      onInitialized: () => unawaited(_notificationTaps!.start()),
      publish: client?.registerInstallation,
      clearAddress: () {
        final address = session.mine.read(0, 'pushAddress');
        if (address != null) {
          session.mine.database.edit(
            remove: [Triple(0, Attribute.pushAddress, address)],
          );
        }
      },
      diagnostics: File('${session.directory}/push-registration.json'),
    );
    if (client != null) {
      try {
        _taskNotifications = TaskNotifications(
          mine: session.mine,
          myId: session.myId,
          friends: () => session.friendStores,
          send: (task, friends, notificationId) => client.notifyTaskCompleted(
            task,
            friends,
            notificationId: notificationId,
          ),
          file: File('${session.directory}/notification-deliveries.json'),
        );
      } on FormatException {
        // Fail closed if the ledger cannot be read; never reset daily limits.
      } on FileSystemException {
        // Notification storage must not prevent the rest of the app opening.
      } on TypeError {
        // A malformed ledger must not silently reset previously sent alerts.
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_registration!.start());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_registration?.start());
      _taskNotifications?.retry();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _registration?.dispose();
    unawaited(_taskNotifications?.dispose());
    unawaited(_foregroundMessages?.cancel());
    _notificationTaps?.dispose();
    _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationFriendScope(navigation: _navigation, child: widget.child);
}
