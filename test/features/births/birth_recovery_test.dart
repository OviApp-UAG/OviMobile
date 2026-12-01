import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/births/birth_draft.dart';
import 'package:ovimobile/features/births/birth_recovery.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

import '../../support/storage_fakes.dart';
import 'birth_draft_test.dart' show fixture, mother, pregnancy, scope;

void main() {
  test('SQLite reopens a draft with its original references, scoped to account and ranch', () async {
    final phone = await FakePhone.create();
    addTearDown(phone.dispose);
    final factory = phone.factory();
    final draft = fixture()..growTo(2);
    final removed = draft.offspring.last.clientRef;
    draft.cancel(removed);
    final child = draft.offspring.single
      ..condition = BirthCondition.stillborn
      ..proposeAuxiliaryFolio()
      ..confirmAuxiliaryFolio(true);
    final first = await factory.open(scope.accountId);
    bindDraftAccess(first, scope.ranchId);
    await AccountBirthDraftStorage(first)
        .save(birthDraftRecord('test-draft', draft, '1'));
    await first.drafts.save(
      Draft(
        draftId: 'other-kind',
        ranchId: scope.ranchId,
        kind: 'WEIGHT_CREATE',
        payload: const {},
      ),
    );
    await first.close();

    final reopened = await factory.open(scope.accountId);
    addTearDown(reopened.close);
    var allowed = true;
    bindDraftAccess(reopened, scope.ranchId, current: () => allowed);
    final storage = AccountBirthDraftStorage(reopened);
    await expectLater(
      storage.list('other-ranch'),
      throwsA(isA<LocalAccessDenied>()),
    );
    expect((await storage.list(scope.ranchId)).map((item) => item.draftId), [
      'test-draft',
    ]);
    final row = (await storage.list(scope.ranchId)).single;
    expect(row.kind, 'BIRTH_CREATE');
    await reopened.drafts.save(
      Draft(
        draftId: 'legacy',
        ranchId: scope.ranchId,
        kind: 'birth-draft',
        payload: row.payload,
      ),
    );
    expect(await reopened.drafts.find(scope.ranchId, 'legacy'), isNotNull);
    allowed = false;
    await expectLater(
      storage.list(scope.ranchId),
      throwsA(isA<LocalAccessDenied>()),
    );
    await expectLater(storage.save(row), throwsA(isA<LocalAccessDenied>()));
    await expectLater(
      storage.discard(scope.ranchId, 'legacy'),
      throwsA(isA<LocalAccessDenied>()),
    );
    allowed = true;
    expect(
      (await storage.list(scope.ranchId)).map((row) => row.kind),
      unorderedEquals(['BIRTH_CREATE', 'birth-draft']),
    );
    await storage.discard(scope.ranchId, 'legacy');
    expect((await storage.list(scope.ranchId)).single.draftId, row.draftId);
    final restored = BirthDraft.restore(
      scope: scope,
      data: row.payload,
      mothers: [mother],
      pregnancies: [pregnancy],
    );
    expect(restored.offspring.single.clientRef, child.clientRef);
    expect(restored.offspring.single.auxiliaryConfirmed, isTrue);
    restored.growTo(2);
    expect(restored.offspring.last.clientRef, isNot(removed));
    expect(restored.snapshot().keys, isNot(contains('reservation_id')));

    final other = await factory.open('other-account');
    addTearDown(other.close);
    bindDraftAccess(other, scope.ranchId);
    expect(await AccountBirthDraftStorage(other).list(scope.ranchId), isEmpty);
    await storage.discard(scope.ranchId, 'other-kind');
    expect(await reopened.drafts.find(scope.ranchId, 'other-kind'), isNotNull);
    await storage.discard(scope.ranchId, row.draftId);
    expect(await storage.list(scope.ranchId), isEmpty);
    expect(await reopened.queue.pending(scope.ranchId), isEmpty);
  });

  test('a local lock is exclusive and an old handle cannot release its replacement', () {
    final first = LocalBirthLock.tryAcquire('ranch', 'mother')!;
    addTearDown(first.release);
    expect(LocalBirthLock.tryAcquire('ranch', 'mother'), isNull);
    first.release();
    final next = LocalBirthLock.tryAcquire('ranch', 'mother')!;
    addTearDown(next.release);
    first.release();
    expect(LocalBirthLock.tryAcquire('ranch', 'mother'), isNull);
  });
}
