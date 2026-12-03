import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/births/birth_draft.dart';
import 'package:ovimobile/features/births/birth_recovery.dart';
import 'package:ovimobile/features/births/birth_submission.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/capture_intent_coordinator.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

import '../../support/storage_fakes.dart';

void main() {
  test(
    'conserva el borrador editable y recupera un parto encolado sin repetirlo',
    () async {
      final phone = await FakePhone.create();
      addTearDown(phone.dispose);
      const scope = (accountId: 'qa-account', ranchId: 'qa-ranch');
      final store = await phone.factory().open(scope.accountId);
      addTearDown(store.close);
      store.bindAccess(
        (
          identity: (accountId: scope.accountId, deviceId: 'qa-device'),
          authorizationId: 'qa-authorization',
          permission: (
            ranchId: scope.ranchId,
            section: 'reproduction',
            capability: OfflineCapability.consult,
          ),
          generation: 1,
          lockGeneration: 1,
        ),
        () => true,
        (permission) => permission.section == 'reproduction',
        queueMaintenance: (_, _, _) => true,
      );
      const id = 'borrador-qa';
      const motherId = 'b79faf5a-aca0-484d-84e4-a92338a4ca90';
      const date = '2026-11-29';
      final draft = BirthDraft(scope: scope, responsibleId: scope.accountId)
        ..changeOrigin((scope: scope, id: motherId, label: 'OV-23'), null)
        ..date = date
        ..historicalReason = 'Registro histórico documentado'
        ..noPregnancyReason = 'Gestación sin registro de origen'
        ..growTo(1);
      draft.offspring.single
        ..folio = 'QA-CRIA-1'
        ..condition = BirthCondition.live
        ..sex = OffspringSex.female
        ..breed = 'QA'
        ..color = 'QA'
        ..weight = '3.25'
        ..unknownReason = 'Origen paterno desconocido';
      final drafts = AccountBirthDraftStorage(store);
      await drafts.save(birthDraftRecord(id, draft, '1'));

      BirthSubmission submit({bool allowed = true}) => BirthSubmission(
        draftId: id,
        store: store,
        captureContext: () => {'time_confidence': 'UNCERTAIN'},
        isCurrent: () => allowed,
      );
      await expectLater(
        submit(allowed: false).confirm(draft, date, []),
        throwsA(isA<LocalAccessDenied>()),
      );
      expect(await store.queue.pendingCount(scope.ranchId), 0);

      final first = await submit().confirm(draft, date, []);
      final retry = await submit().confirm(draft, date, []);
      expect(first.status, CaptureConfirmationStatus.confirmed);
      expect(retry.operationId, first.operationId);
      expect(await store.queue.pendingCount(scope.ranchId), 1);
      final editable = (await drafts.list(scope.ranchId)).single;
      expect(editable.draftId, id);
      expect(editable.payload['schema'], 1);
      expect(editable.payload['mother'], motherId);
    },
  );
}
