import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_controller.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/storage_admission.dart';

import '../support/fixtures.dart';
import '../support/storage_fakes.dart';

const _ranch = 'draft-ranch';
const _birth = Draft(
  draftId: 'draft',
  ranchId: _ranch,
  kind: 'BIRTH_CREATE',
  payload: {'value': 1},
);
const _weight = Draft(
  draftId: 'draft',
  ranchId: _ranch,
  kind: 'WEIGHT_CREATE',
  payload: {'value': 2},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone phone;
  late LocalStore store;
  final denied = throwsA(isA<LocalAccessDenied>());

  setUp(() async {
    phone = await FakePhone.create();
    store = await phone.factory().open('account');
  });

  tearDown(() async {
    await store.close();
    await phone.dispose();
  });

  test('unbound repositories deny every public operation', () async {
    await expectLater(store.drafts.find(_ranch, 'draft'), denied);
    await expectLater(store.drafts.list(_ranch), denied);
    await expectLater(store.drafts.save(_birth), denied);
    await expectLater(store.drafts.delete(_ranch, 'draft'), denied);
  });

  test('consult only exposes permitted kinds and cannot capture', () async {
    var onlyConsult = false;
    bindDraftAccess(
      store,
      _ranch,
      allows: (permission) =>
          !onlyConsult ||
          (permission.capability == OfflineCapability.consult &&
              permission.section == 'reproduction'),
    );
    await store.drafts.save(_weight);
    await store.drafts.save(
      const Draft(
        draftId: 'birth',
        ranchId: _ranch,
        kind: 'BIRTH_CREATE',
        payload: {},
      ),
    );
    onlyConsult = true;
    expect((await store.drafts.list(_ranch)).map((row) => row.draftId), [
      'birth',
    ]);
    expect(await store.drafts.find(_ranch, _weight.draftId), isNull);
    await expectLater(store.drafts.save(_birth), denied);
    await expectLater(store.drafts.delete(_ranch, 'birth'), denied);
  });

  test('unknown kind is denied on write and preserved if historical', () async {
    final raw = await phone.rawOpen(phone.pathOf('account'));
    addTearDown(raw.close);
    await raw.insert('drafts', {
      'draft_id': 'draft',
      'ranch_id': _ranch,
      'kind': 'HISTORICAL_UNKNOWN',
      'payload': '{"private":true}',
      'created_at': '2026-11-19T00:00:00Z',
      'updated_at': '2026-11-19T00:00:00Z',
    });
    bindDraftAccess(store, _ranch);
    await expectLater(
      store.drafts.save(
        const Draft(
          draftId: 'new',
          ranchId: _ranch,
          kind: 'UNKNOWN',
          payload: {},
        ),
      ),
      denied,
    );
    expect(await store.drafts.list(_ranch), isEmpty);
    expect(await store.drafts.find(_ranch, 'draft'), isNull);
    expect(await store.drafts.delete(_ranch, 'draft'), isFalse);
    await expectLater(store.drafts.save(_birth), denied);
    expect((await raw.query('drafts')).single['kind'], 'HISTORICAL_UNKNOWN');
    await raw.close();
  });

  test('reclassification requires both capture sections', () async {
    var allowed = {'reproduction', 'weights'};
    bindDraftAccess(
      store,
      _ranch,
      allows: (permission) => allowed.contains(permission.section),
    );
    await store.drafts.save(_birth);
    allowed = {'weights'};
    await expectLater(store.drafts.save(_weight), denied);
    allowed = {'reproduction'};
    await expectLater(store.drafts.save(_weight), denied);
    expect((await store.drafts.find(_ranch, 'draft'))!.kind, 'BIRTH_CREATE');
    allowed = {'reproduction', 'weights'};
    await store.drafts.save(_weight);
    expect((await store.drafts.find(_ranch, 'draft'))!.kind, 'WEIGHT_CREATE');
  });

  test(
    'a late read discards its result and close waits for registered SQL',
    () async {
      var consultChecks = 0;
      Future<void>? closing;
      bindDraftAccess(
        store,
        _ranch,
        allows: (permission) {
          if (permission.capability == OfflineCapability.consult &&
              permission.section == 'reproduction' &&
              ++consultChecks == 2) {
            closing = store.close();
            expect(store.isClosed, isFalse);
            return false;
          }
          return true;
        },
      );
      await store.drafts.save(_birth);
      await expectLater(store.drafts.find(_ranch, 'draft'), denied);
      await closing!;
      expect(store.isClosed, isTrue);
    },
  );

  for (final invalidateAt in [3, 4]) {
    test('delete distinguishes rollback from a committed deletion', () async {
      var checks = 0;
      var deleting = false;
      bindDraftAccess(
        store,
        _ranch,
        allows: (permission) =>
            permission.section == 'reproduction' &&
            (!deleting || ++checks < invalidateAt),
      );
      await store.drafts.save(_birth);
      deleting = true;
      await expectLater(
        store.drafts.delete(_ranch, _birth.draftId),
        invalidateAt == 3
            ? denied
            : throwsA(isA<LocalWriteCommittedButAccessRevoked>()),
      );
      final raw = await phone.rawOpen(phone.pathOf('account'));
      try {
        expect(await raw.query('drafts'), hasLength(invalidateAt == 3 ? 1 : 0));
      } finally {
        await raw.close();
      }
    });

    test(
      'invalidation at access check $invalidateAt preserves the commit boundary',
      () async {
        var checks = 0;
        bindDraftAccess(store, _ranch, allows: (_) => ++checks < invalidateAt);
        await expectLater(
          store.drafts.save(_birth),
          invalidateAt == 3
              ? denied
              : throwsA(isA<LocalWriteCommittedButAccessRevoked>()),
        );
        final raw = await phone.rawOpen(phone.pathOf('account'));
        try {
          expect(
            await raw.query('drafts'),
            hasLength(invalidateAt == 3 ? 0 : 1),
          );
        } finally {
          await raw.close();
        }
      },
    );
  }

  test(
    'the real coordinator checks draft section, capability and ranch',
    () async {
      final session = SessionController();
      final coordinator = SessionNavigationCoordinator(
        session,
        SessionNavigationDependencies(
          deviceId: 'test-device',
          clock: const _Clock(),
          unlockProvider: const _Unlock(),
          membershipAllows: (membership, permission) => membership.permissions
              .contains('${permission.section}.${permission.capability.name}'),
          readAuthorization: (identity) async {
            final reference = DateTime.utc(2026, 11, 19);
            return OfflineAuthorizationMetadata(
              authorization: OfflineAuthorization(
                id: 'test-grant',
                identity: identity,
                serverReferenceAt: reference,
                expiresAt: reference.add(const Duration(days: 7)),
                permissions: {
                  (
                    ranchId: _ranch,
                    section: 'reproduction',
                    capability: OfflineCapability.consult,
                  ),
                  (
                    ranchId: _ranch,
                    section: 'reproduction',
                    capability: OfflineCapability.capture,
                  ),
                  (
                    ranchId: _ranch,
                    section: 'weights',
                    capability: OfflineCapability.consult,
                  ),
                  (
                    ranchId: _ranch,
                    section: 'weights',
                    capability: OfflineCapability.capture,
                  ),
                  (
                    ranchId: ranchTwo.id,
                    section: 'weights',
                    capability: OfflineCapability.capture,
                  ),
                },
              ),
              referenceReading: const _Clock().read(),
            );
          },
        ),
      );
      final controller = LocalStoreController(
        access: coordinator,
        openStore: phone.factory().open,
      );
      addTearDown(() async {
        controller.dispose();
        await controller.idle;
        coordinator.dispose();
        session.dispose();
      });
      bindDraftAccess(store, _ranch);
      await store.drafts.save(
        const Draft(
          draftId: 'historical-weight',
          ranchId: _ranch,
          kind: 'WEIGHT_CREATE',
          payload: {},
        ),
      );
      await store.close();
      session.establish(
        account: const Account(id: 'account', name: 'Test'),
        memberships: [
          membership(
            const Ranch(id: _ranch, name: 'Draft Ranch'),
            permissions: {
              'reproduction.consult',
              'reproduction.capture',
              'weights.consult',
            },
          ),
          membership(ranchTwo, permissions: {'weights.capture'}),
        ],
        activeRanchId: _ranch,
      );
      await pumpEventQueue();
      await coordinator.protection.unlock();
      await controller.idle;
      final drafts = controller.requireStore().drafts;
      await drafts.save(_birth);
      expect((await drafts.find(_ranch, 'draft'))!.kind, 'BIRTH_CREATE');
      expect(
        (await drafts.find(_ranch, 'historical-weight'))!.kind,
        'WEIGHT_CREATE',
      );
      await expectLater(drafts.save(_weight), denied);
      await expectLater(drafts.find(ranchTwo.id, 'historical-weight'), denied);
      expect(await drafts.delete(_ranch, 'historical-weight'), isFalse);
      expect(await drafts.find(_ranch, 'historical-weight'), isNotNull);
    },
  );
}

class _Clock implements MonotonicClock {
  const _Clock();

  @override
  MonotonicReading read() => const MonotonicReading(Duration.zero, 'test');
}

class _Unlock implements LocalUnlockProvider {
  const _Unlock();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}
