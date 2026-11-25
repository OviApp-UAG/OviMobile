import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/offline_access_policy.dart';
import 'package:ovimobile/session/session_protection_controller.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

const _identity = (accountId: 'account-a', deviceId: 'device-a');
const _permission = (
  ranchId: 'ranch-a',
  section: 'animals',
  capability: OfflineCapability.consult,
);

void main() {
  group('Local session lock', () {
    late _Clock clock;
    late _UnlockProvider provider;
    late SessionProtectionController controller;

    setUp(() {
      clock = _Clock();
      provider = _UnlockProvider();
      controller = SessionProtectionController(
        clock: clock,
        unlockProvider: provider,
      );
      addTearDown(controller.dispose);
    });

    testWidgets('locks at five minutes and not one millisecond earlier', (
      tester,
    ) async {
      expect(controller.isLocked, isTrue);
      await controller.unlock();
      expect(controller.isLocked, isFalse);
      const beforeLimit = Duration(minutes: 4, seconds: 59, milliseconds: 999);
      clock.elapsed = beforeLimit;
      await tester.pump(beforeLimit);
      expect(controller.isLocked, isFalse);
      clock.elapsed += const Duration(milliseconds: 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(controller.isLocked, isTrue);
    });

    testWidgets('real interaction resets the inactivity deadline', (
      tester,
    ) async {
      await controller.unlock();
      clock.elapsed = const Duration(minutes: 4);
      await tester.pump(const Duration(minutes: 4));
      controller.recordUserInteraction();
      clock.elapsed = const Duration(minutes: 5);
      await tester.pump(const Duration(minutes: 1));
      expect(controller.isLocked, isFalse);
      clock.elapsed = const Duration(minutes: 9);
      await tester.pump(const Duration(minutes: 4));
      expect(controller.isLocked, isTrue);
    });

    test('resume checks the clock when no scheduled timer has fired', () async {
      await controller.unlock();
      controller.suspend();
      expect(controller.isLocked, isTrue);
      clock.elapsed = const Duration(minutes: 6);
      controller.resume();
      expect(controller.isLocked, isTrue);
    });

    test('a late user event cannot reset elapsed inactivity', () async {
      await controller.unlock();
      clock.elapsed = const Duration(minutes: 5);
      controller.recordUserInteraction();
      expect(controller.isLocked, isTrue);
    });

    test('resume below the limit preserves the original deadline', () async {
      await controller.unlock();
      controller.suspend();
      clock.elapsed = const Duration(minutes: 4);
      controller.resume();
      expect(controller.isLocked, isFalse);
      clock.elapsed = const Duration(minutes: 5);
      controller.resume();
      expect(controller.isLocked, isTrue);
    });

    for (final result in [
      LocalUnlockResult.failed,
      LocalUnlockResult.cancelled,
      LocalUnlockResult.unavailable,
    ]) {
      test('stays locked after ${result.name}', () async {
        provider.result = result;
        await controller.unlock();
        expect(controller.isLocked, isTrue);
        expect(controller.isUnlocking, isFalse);
        expect(controller.lastUnlockResult, result);
      });
    }

    test('handles provider exceptions and allows retry', () async {
      provider.pending = Future.error(Exception('provider failed'));
      await controller.unlock();
      expect(controller.isLocked, isTrue);
      expect(controller.isUnlocking, isFalse);
      expect(controller.lastUnlockResult, LocalUnlockResult.unavailable);
      provider.pending = null;
      await controller.unlock();
      expect(controller.isLocked, isFalse);
    });

    test('unavailable provider is never invoked', () async {
      provider.isAvailable = false;
      await controller.unlock();
      expect(controller.isLocked, isTrue);
      expect(provider.calls, 0);
    });

    test('serializes unlock requests and ignores a stale success', () async {
      final pending = Completer<LocalUnlockResult>();
      provider.pending = pending.future;
      final unlock = controller.unlock();
      await controller.unlock();
      expect(provider.calls, 1);
      expect(controller.isUnlocking, isTrue);
      controller.lock();
      pending.complete(LocalUnlockResult.unlocked);
      await unlock;
      expect(controller.isLocked, isTrue);
      expect(controller.isUnlocking, isFalse);
    });

    test('a fresh controller starts locked even with the same clock', () async {
      await controller.unlock();
      final restarted = SessionProtectionController(
        clock: clock,
        unlockProvider: provider,
      );
      addTearDown(restarted.dispose);
      expect(restarted.isLocked, isTrue);
      expect(provider.calls, 1);
    });

    test(
      'a pending unlock cannot complete after suspension and resume',
      () async {
        final pending = Completer<LocalUnlockResult>();
        provider.pending = pending.future;
        final unlock = controller.unlock();
        controller.suspend();
        controller.resume();
        pending.complete(LocalUnlockResult.unlocked);
        await unlock;
        expect(controller.isLocked, isTrue);
        expect(controller.isUnlocking, isFalse);
      },
    );

    test(
      'dispose ignores a pending unlock without notifying listeners',
      () async {
        final disposable = SessionProtectionController(
          clock: clock,
          unlockProvider: provider,
        );
        final pending = Completer<LocalUnlockResult>();
        provider.pending = pending.future;
        var notifications = 0;
        disposable.addListener(() => notifications++);
        final unlock = disposable.unlock();
        expect(notifications, 1);
        disposable.dispose();
        pending.complete(LocalUnlockResult.unlocked);
        await unlock;
        expect(notifications, 1);
        expect(disposable.isLocked, isTrue);
        expect(disposable.isUnlocking, isFalse);
        expect(disposable.canUnlock, isFalse);
      },
    );

    test('local unlock does not succeed without a clock reading', () async {
      clock.continuityId = null;
      await controller.unlock();
      expect(controller.isLocked, isTrue);
      expect(controller.lastUnlockResult, LocalUnlockResult.unavailable);
    });
  });

  group('Offline access policy', () {
    late _Clock clock;
    late OfflineAccessPolicy policy;
    late OfflineAuthorizationMetadata metadata;

    setUp(() {
      clock = _Clock();
      policy = OfflineAccessPolicy(clock);
      metadata = _authorization();
    });

    OfflineAccessDecision evaluate({
      OfflineIdentity identity = _identity,
      OfflinePermission permission = _permission,
    }) => policy.evaluate(
      metadata: metadata,
      identity: identity,
      permission: permission,
    );

    test('uses the original seven-day deadline across policy instances', () {
      const oneMillisecond = Duration(milliseconds: 1);
      clock.elapsed = const Duration(days: 7) - oneMillisecond;
      expect(evaluate().status, OfflineAccessStatus.valid);
      expect(evaluate().remaining, oneMillisecond);
      policy = OfflineAccessPolicy(clock);
      clock.elapsed += oneMillisecond;
      expect(evaluate().status, OfflineAccessStatus.expired);
    });

    test(
      'does not extend an authorization issued for less than seven days',
      () {
        metadata = _authorization(validity: const Duration(hours: 1));
        clock.elapsed = const Duration(hours: 1);
        expect(evaluate().status, OfflineAccessStatus.expired);
      },
    );

    test('rejects other accounts, devices, scopes and capabilities', () {
      for (final identity in [
        (accountId: 'account-b', deviceId: _identity.deviceId),
        (accountId: _identity.accountId, deviceId: 'device-b'),
      ]) {
        expect(
          evaluate(identity: identity).status,
          OfflineAccessStatus.unverifiable,
        );
      }
      for (final permission in [
        (
          ranchId: 'ranch-b',
          section: 'animals',
          capability: OfflineCapability.consult,
        ),
        (
          ranchId: 'ranch-a',
          section: 'animals',
          capability: OfflineCapability.capture,
        ),
      ]) {
        expect(
          evaluate(permission: permission).status,
          OfflineAccessStatus.unverifiable,
        );
      }
    });

    test('rejects revoked authorization and an invalid validity window', () {
      metadata = _authorization(revoked: true);
      expect(evaluate().status, OfflineAccessStatus.unverifiable);
      metadata = _authorization(validity: const Duration(days: 8));
      expect(evaluate().status, OfflineAccessStatus.unverifiable);
    });

    test('denies unavailable, discontinuous or regressing clock readings', () {
      clock.continuityId = null;
      expect(evaluate().status, OfflineAccessStatus.unverifiable);
      clock.continuityId = 'new boot';
      expect(evaluate().status, OfflineAccessStatus.unverifiable);
      clock.continuityId = 'boot';
      metadata = _authorization(referenceElapsed: const Duration(seconds: 1));
      expect(evaluate().status, OfflineAccessStatus.unverifiable);
    });

    test('denies access after restart without verified metadata', () {
      expect(
        policy
            .evaluate(
              metadata: null,
              identity: _identity,
              permission: _permission,
            )
            .status,
        OfflineAccessStatus.unverifiable,
      );
    });
  });
}

OfflineAuthorizationMetadata _authorization({
  Duration validity = const Duration(days: 7),
  Duration referenceElapsed = Duration.zero,
  bool revoked = false,
}) {
  final serverTime = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: 'test-grant',
      identity: _identity,
      serverReferenceAt: serverTime,
      expiresAt: serverTime.add(validity),
      permissions: {_permission},
      revoked: revoked,
    ),
    referenceReading: MonotonicReading(referenceElapsed, 'boot'),
  );
}

class _Clock implements MonotonicClock {
  Duration elapsed = Duration.zero;
  String? continuityId = 'boot';

  @override
  MonotonicReading? read() {
    final id = continuityId;
    return id == null ? null : MonotonicReading(elapsed, id);
  }
}

class _UnlockProvider implements LocalUnlockProvider {
  @override
  bool isAvailable = true;
  int calls = 0;
  LocalUnlockResult result = LocalUnlockResult.unlocked;
  Future<LocalUnlockResult>? pending;

  @override
  Future<LocalUnlockResult> unlock() async {
    calls++;
    return pending ?? result;
  }
}
