import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:cljd_icare/fcm_registration.dart';

class FakeMessaging implements MessagingRegistration {
  final registrations = StreamController<String>.broadcast(sync: true);
  final removals = StreamController<String>.broadcast(sync: true);
  bool allowed = true, appleReady = true, failInit = false;
  int initializeCalls = 0, registerCalls = 0, enableCalls = 0;
  String fid = 'registered-installation';
  final permissionRequests = <bool>[];
  Completer<void>? permissionCheck;
  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (failInit) throw StateError('offline');
  }

  @override
  Future<bool> permission({bool request = false}) async {
    permissionRequests.add(request);
    await permissionCheck?.future;
    return allowed;
  }

  @override
  Future<void> enable() async {
    enableCalls++;
  }

  @override
  Future<bool> appleTokenReady() async => appleReady;
  @override
  Future<void> register() async {
    registerCalls++;
    registrations.add(fid);
  }

  @override
  Stream<String> get registered => registrations.stream;
  @override
  Stream<String> get unregistered => removals.stream;
  Future<void> close() async {
    await registrations.close();
    await removals.close();
  }
}

void main() {
  late FakeMessaging sdk;
  late FcmRegistrationController controller;
  setUp(() {
    sdk = FakeMessaging();
  });
  tearDown(() async {
    controller.dispose();
    await sdk.close();
  });
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test(
    'startup and resume check permission; only a like requests it',
    () async {
      sdk.allowed = false;
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {},
      );
      await controller.start();
      await controller.start();
      expect(sdk.permissionRequests, [false, false]);
      await controller.start(requestPermission: true);
      expect(sdk.permissionRequests, [false, false, true]);
      expect(sdk.registerCalls, 0);
      sdk.allowed = true;
      await controller.start();
      expect(sdk.permissionRequests.last, false);
      expect(controller.status, PushRegistrationStatus.registered);
    },
  );

  test('a like during a permission check still requests permission', () async {
    sdk.allowed = false;
    sdk.permissionCheck = Completer<void>();
    controller = FcmRegistrationController(messaging: sdk, clearAddress: () {});
    final startup = controller.start();
    await settle();
    await controller.start(requestPermission: true);
    sdk.permissionCheck!.complete();
    await startup;
    await settle();
    expect(sdk.permissionRequests, [false, true]);
  });

  test('denied permission removes the address without registering', () async {
    sdk.allowed = false;
    var cleared = 0;
    controller = FcmRegistrationController(
      messaging: sdk,
      clearAddress: () {
        cleared++;
      },
    );
    await controller.start();
    expect(controller.status, PushRegistrationStatus.permissionDenied);
    expect(sdk.registerCalls, 0);
    expect(sdk.enableCalls, 0);
    expect(cleared, 1);
  });

  test(
    'waits for APNs then accepts the registered FID, without requiring our server',
    () async {
      sdk.appleReady = false;
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {},
      );
      await controller.start();
      expect(controller.status, PushRegistrationStatus.waitingForApple);
      expect(sdk.registerCalls, 0);
      sdk.appleReady = true;
      await controller.start();
      await settle();
      expect(controller.status, PushRegistrationStatus.registered);
      expect(controller.installationId, sdk.fid);
      expect(sdk.initializeCalls, 1);
    },
  );

  test(
    'publishes FIDs once and serializes changed IDs behind an in-flight request',
    () async {
      final first = Completer<void>();
      final sent = <String>[];
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {},
        publish: (fid) async {
          sent.add(fid);
          if (sent.length == 1) await first.future;
        },
      );
      await controller.start();
      sdk.registrations.add('new-installation');
      sdk.registrations.add('latest-installation');
      first.complete();
      await settle();
      expect(sent, ['registered-installation', 'latest-installation']);
      expect(controller.status, PushRegistrationStatus.published);
      sdk.fid = 'latest-installation';
      await controller.start();
      expect(sent, hasLength(2));
    },
  );

  test(
    'unregistration racing with publication clears the address again',
    () async {
      final pending = Completer<void>();
      var cleared = 0;
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {
          cleared++;
        },
        publish: (_) => pending.future,
      );
      await controller.start();
      sdk.removals.add('unrelated-installation');
      expect(cleared, 0);
      sdk.removals.add(sdk.fid);
      expect(cleared, 1);
      pending.complete();
      await settle();
      expect(controller.installationId, isNull);
      expect(cleared, 2);
      expect(controller.status, PushRegistrationStatus.idle);
    },
  );

  test(
    'temporary Firebase and endpoint failures retry without failing application boot',
    () async {
      sdk.failInit = true;
      var attempts = 0;
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {},
        publish: (_) async {
          attempts++;
          if (attempts == 1) throw StateError('endpoint offline');
        },
      );
      await controller.start();
      expect(controller.status, PushRegistrationStatus.retrying);
      sdk.failInit = false;
      await controller.start();
      await settle();
      expect(controller.status, PushRegistrationStatus.retrying);
      await controller.start();
      await settle();
      expect(controller.status, PushRegistrationStatus.published);
      expect(attempts, 2);
    },
  );

  test(
    'permission revoked on resume removes the previously published address',
    () async {
      var cleared = 0;
      controller = FcmRegistrationController(
        messaging: sdk,
        clearAddress: () {
          cleared++;
        },
        publish: (_) async {},
      );
      await controller.start();
      await settle();
      expect(controller.status, PushRegistrationStatus.published);
      sdk.allowed = false;
      await controller.start();
      expect(controller.status, PushRegistrationStatus.permissionDenied);
      expect(controller.installationId, isNull);
      expect(cleared, 1);
      sdk.registrations.add('ignored');
      expect(controller.installationId, isNull);
    },
  );
}
