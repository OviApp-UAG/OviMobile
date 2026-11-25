import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';

const _device = 'test-device';
const _accountB = Account(id: 'account-b', name: 'Cuenta B');

OfflinePermission _permission(OfflineCapability capability) =>
    (ranchId: ranchOne.id, section: 'weights', capability: capability);

final _consult = _permission(OfflineCapability.consult);
final _capture = _permission(OfflineCapability.capture);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SessionController session;
  late SessionNavigationCoordinator coordinator;
  late _Provider provider;
  late _Clock clock;
  late Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity) read;
  var reads = 0;

  void establish([Account account = fakeAccount]) => session.establish(
    account: account,
    memberships: [membership(ranchOne)],
    activeRanchId: ranchOne.id,
  );

  bool allows(OfflinePermission permission) => coordinator.canAccess(
    permission,
    generation: coordinator.generation,
    lockGeneration: coordinator.protection.lockGeneration,
  );

  OfflineAuthorizationVerified update(
    String id, {
    String device = _device,
    Set<OfflinePermission>? permissions,
  }) => OfflineAuthorizationVerified(
    _grant(
      (accountId: fakeAccount.id, deviceId: device),
      id,
      permissions ?? {_consult, _capture},
    ),
  );

  setUp(() async {
    session = SessionController();
    provider = _Provider();
    clock = _Clock();
    reads = 0;
    read = (identity) async => _grant(identity, 'cached', {_consult, _capture});
    establish();
    coordinator = SessionNavigationCoordinator(
      session,
      SessionNavigationDependencies(
        deviceId: _device,
        clock: clock,
        unlockProvider: _Unlock(),
        readAuthorization: (identity) {
          reads++;
          return read(identity);
        },
        membershipAllows: (_, _) => true,
        authorizationProvider: provider,
      ),
    );
    addTearDown(() {
      coordinator.dispose();
      session.dispose();
    });
    await Future<void>.value();
  });

  test(
    'refresh is discarded if the local lock changes before delivery',
    () async {
      await coordinator.protection.unlock();
      final pending = coordinator.refreshAuthorization();
      coordinator.protection.lock();
      provider.last.complete(update('late'));
      await pending;
      expect(coordinator.metadata?.authorization.id, 'cached');
      expect(coordinator.protection.isLocked, isTrue);
      expect(allows(_consult), isFalse);
      expect(coordinator.localStoreAccess, isNull);
    },
  );

  test('a refresh started while locked cannot unlock the session', () async {
    final pending = coordinator.refreshAuthorization();
    provider.last.complete(update('verified'));
    await pending;
    expect(coordinator.metadata?.authorization.id, 'verified');
    expect(coordinator.protection.isLocked, isTrue);
    expect(coordinator.localStoreAccess, isNull);
  });

  test('a response from A is discarded when B becomes active', () async {
    final requestA = coordinator.refreshAuthorization();
    final responseA = provider.last;
    establish(_accountB);
    await Future<void>.value();
    responseA.complete(update('from-a'));
    await requestA;
    expect(
      coordinator.metadata?.authorization.identity.accountId,
      _accountB.id,
    );
    expect(coordinator.protection.isLocked, isTrue);
    expect(coordinator.localStoreAccess, isNull);
  });

  test('only the newest pending request can publish a response', () async {
    final first = coordinator.refreshAuthorization();
    final older = provider.last;
    final second = coordinator.refreshAuthorization();
    provider.last.complete(update('newer'));
    await second;
    older.complete(const OfflineAuthorizationWithdrawn());
    await first;
    expect(coordinator.metadata?.authorization.id, 'newer');
  });

  test(
    'same-session reduction closes the old store and denies capture',
    () async {
      final phone = await FakePhone.create();
      var factoryOpens = 0;
      final factory = phone.factory();
      final storage = LocalStoreController(
        access: coordinator,
        openStore: (id) {
          factoryOpens++;
          return factory.open(id);
        },
      );
      addTearDown(() async {
        storage.dispose();
        await storage.idle;
        await phone.dispose();
      });
      await coordinator.protection.unlock();
      await storage.idle;
      final old = storage.requireStore();
      expect(allows(_capture), isTrue);
      final oldGeneration = coordinator.generation;
      final pending = coordinator.refreshAuthorization();
      provider.last.complete(update('reduced', permissions: {_consult}));
      await pending;
      expect(allows(_capture), isFalse);
      expect(
        coordinator.canAccess(
          _consult,
          generation: oldGeneration,
          lockGeneration: coordinator.protection.lockGeneration,
        ),
        isFalse,
      );
      await expectLater(
        old.queue.pending(ranchOne.id),
        throwsA(isA<LocalAccessDenied>()),
      );
      await storage.idle;
      expect(old.isClosed, isTrue);
      expect(storage.requireStore(), isNot(same(old)));
      expect(factoryOpens, 2);
      expect(allows(_consult), isTrue);
    },
  );

  test('confirmed revocation discards a pending SQLite opening', () async {
    final phone = await FakePhone.create();
    final started = Completer<void>();
    final opening = Completer<LocalStore>();
    final storage = LocalStoreController(
      access: coordinator,
      openStore: (_) {
        started.complete();
        return opening.future;
      },
    );
    addTearDown(() async {
      storage.dispose();
      await storage.idle;
      await phone.dispose();
    });
    await coordinator.protection.unlock();
    await started.future;
    expect(storage.state, isA<LocalStoreOpening>());
    final pending = coordinator.refreshAuthorization();
    provider.last.complete(const OfflineAuthorizationWithdrawn());
    await pending;
    expect(storage.state, isA<LocalStoreClosed>());
    expect(coordinator.protection.isLocked, isTrue);
    expect(allows(_consult), isFalse);
    final stale = await phone.factory().open(fakeAccount.id);
    opening.complete(stale);
    await storage.idle;
    expect(stale.isClosed, isTrue);
    expect(storage.store, isNull);
  });

  test(
    'network failure leaves the previous grant at its original expiry',
    () async {
      await coordinator.protection.unlock();
      final cached = coordinator.metadata;
      expect(allows(_consult), isTrue);
      final pending = coordinator.refreshAuthorization();
      provider.last.completeError(Exception('network'));
      await pending;
      expect(coordinator.metadata, same(cached));
      expect(allows(_consult), isTrue);
      clock.elapsed = const Duration(days: 7);
      expect(allows(_consult), isFalse);
      expect(coordinator.localStoreAccess, isNull);
    },
  );

  test(
    'an authorization that expires during refresh cannot be published',
    () async {
      await coordinator.protection.unlock();
      final pending = coordinator.refreshAuthorization();
      clock.elapsed = const Duration(days: 7);
      provider.last.complete(update('expired-on-arrival'));
      await pending;
      expect(coordinator.metadata, isNull);
      expect(allows(_consult), isFalse);
      expect(coordinator.localStoreAccess, isNull);
    },
  );

  test('a response for another device does not replace the cache', () async {
    final pending = coordinator.refreshAuthorization();
    provider.last.complete(update('wrong-device', device: 'other-device'));
    await pending;
    expect(coordinator.metadata?.authorization.identity.deviceId, _device);
    expect(coordinator.metadata?.authorization.id, 'cached');
    expect(coordinator.localStoreAccess, isNull);
  });

  test(
    'invalidation defeats outstanding and late writes to the old cache',
    () async {
      final oldRead = Completer<OfflineAuthorizationMetadata?>();
      final cache = _DelayedMetadataStore();
      final cachedBeforeRevocation = update('stale-cache').metadata;
      final lateWrite = cache.saveAuthorization(cachedBeforeRevocation);
      read = (identity) => identity.accountId == fakeAccount.id
          ? oldRead.future
          : cache.readAuthorization(identity);
      establish();
      coordinator.invalidateAuthorization();
      final beforeWrite = reads;
      oldRead.complete(cachedBeforeRevocation);
      cache.releaseWrite.complete();
      await lateWrite;
      expect(
        await cache.readAuthorization(
          cachedBeforeRevocation.authorization.identity,
        ),
        same(cachedBeforeRevocation),
      );
      read = cache.readAuthorization;
      establish(_accountB);
      establish();
      await Future<void>.value();
      expect(reads, beforeWrite + 1);
      expect(coordinator.metadata, isNull);
      expect(coordinator.protection.isLocked, isTrue);
      expect(coordinator.localStoreAccess, isNull);
    },
  );
}

final class _DelayedMetadataStore implements ProtectedSessionMetadataStore {
  final releaseWrite = Completer<void>();
  final _values = <OfflineIdentity, OfflineAuthorizationMetadata>{};

  @override
  Future<OfflineAuthorizationMetadata?> readAuthorization(
    OfflineIdentity identity,
  ) async => _values[identity];

  @override
  Future<void> saveAuthorization(OfflineAuthorizationMetadata metadata) async {
    await releaseWrite.future;
    _values[metadata.authorization.identity] = metadata;
  }
}

OfflineAuthorizationMetadata _grant(
  OfflineIdentity identity,
  String id,
  Set<OfflinePermission> permissions,
) {
  final reference = DateTime.utc(2026, 11, 19);
  return OfflineAuthorizationMetadata(
    authorization: OfflineAuthorization(
      id: id,
      identity: identity,
      serverReferenceAt: reference,
      expiresAt: reference.add(const Duration(days: 7)),
      permissions: permissions,
    ),
    referenceReading: const MonotonicReading(Duration.zero, 'test'),
  );
}

final class _Clock implements MonotonicClock {
  Duration elapsed = Duration.zero;

  @override
  MonotonicReading read() => MonotonicReading(elapsed, 'test');
}

final class _Unlock implements LocalUnlockProvider {
  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}

final class _Provider implements OfflineAuthorizationProvider {
  late Completer<OfflineAuthorizationUpdate> last;

  @override
  Future<OfflineAuthorizationUpdate> requestAuthorization(
    OfflineIdentity identity,
  ) {
    last = Completer<OfflineAuthorizationUpdate>();
    return last.future;
  }
}
