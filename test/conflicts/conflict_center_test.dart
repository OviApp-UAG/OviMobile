// MOB-023: conflictos de la cola y su resolución permitida, contra la cola
// real (SQLite sin cifrar). Los acuses los registra la prueba con el permiso
// de mantenimiento, como lo hará la sincronización (MOB-020).
//
// La resolución de ADR-005 solo aplica a una edición versionada, y la cola
// de hoy solo admite dos altas (peso y parto, sin `base_version`). Por eso
// las pruebas de resolución usan una edición ficticia guardada bajo el
// código de un tipo que la cola admite (`queueVehicleCode`). Los pesos y
// partos reales se prueban aparte, sin versión base, y nunca se resuelven.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/conflicts/conflict_center.dart';
import 'package:ovimobile/conflicts/conflict_current.dart';
import 'package:ovimobile/conflicts/conflict_kinds.dart';
import 'package:ovimobile/conflicts/conflict_links.dart';
import 'package:ovimobile/conflicts/conflict_models.dart';
import 'package:ovimobile/conflicts/conflict_policy.dart';
import 'package:ovimobile/conflicts/conflict_queue_port.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/conflict_fakes.dart';
import '../support/pending_intent_fakes.dart';
import '../support/storage_fakes.dart';

void main() {
  late FakePhone phone;
  late StoreSlot slot;
  late ActorSlot actor;
  late MemoryPendingIntentStore intents;
  late FakeCurrentReader reader;

  Future<LocalStore> open({
    String accountId = conflictAccount,
    String ranchId = conflictRanch,
    bool Function(OfflinePermission)? permits,
  }) async {
    final store = await openConflictStore(
      phone,
      accountId: accountId,
      ranchId: ranchId,
      permits: permits,
    );
    addTearDown(store.close);
    return store;
  }

  ConflictCenter center({ConflictQueuePort? queue, List<ConflictKind>? kinds}) {
    final result = ConflictCenter(
      queue: queue ?? slot.port(),
      actor: () => actor.actor,
      actorChanges: actor,
      intents: intents,
      currentReader: reader,
      kinds: kinds ?? queueTestKinds(),
      clock: () => DateTime.utc(2026, 11, 20, 9),
    );
    addTearDown(result.dispose);
    return result;
  }

  Future<ConflictRecord> only(ConflictCenter center) async {
    await center.refresh();
    expect(center.snapshot.phase, ConflictPhase.ready);
    return center.snapshot.records.single;
  }

  ConflictRecord recordOf(ConflictCenter center, String operationId) => center
      .snapshot
      .records
      .singleWhere((record) => record.operationId == operationId);

  Future<List<QueuedOperation>> successors(
    LocalStore store,
    String operationId, {
    String ranchId = conflictRanch,
  }) async => [
    for (final op in await store.queue.pending(ranchId))
      if (op.supersedesOperationId == operationId) op,
  ];

  setUp(() async {
    phone = await FakePhone.create();
    addTearDown(phone.dispose);
    slot = StoreSlot();
    actor = ActorSlot(ownerActor());
    intents = MemoryPendingIntentStore();
    reader = FakeCurrentReader();
  });

  group('presentación', () {
    test('lista conflictos y rechazos con motivo, fechas y sin lo confirmado '
        'ni lo que sigue en el teléfono', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final rejected = await seedQueued(
        store,
        status: ReceiptStatus.rejected,
        errorCode: 'VALIDATION_ERROR',
        errorMessage: 'Revisa los datos enviados.',
      );
      await seedQueued(store, status: null);
      await seedQueued(
        store,
        status: ReceiptStatus.confirmed,
        errorCode: null,
        errorMessage: null,
      );
      await seedQueued(
        store,
        status: ReceiptStatus.underReview,
        errorCode: null,
        errorMessage: null,
      );

      final subject = center();
      await subject.refresh();
      final snapshot = subject.snapshot;

      expect(snapshot.scope, (
        accountId: conflictAccount,
        ranchId: conflictRanch,
      ));
      expect(snapshot.records.map((r) => r.operationId), {conflict, rejected});
      expect(snapshot.needingAttention, 2);

      final first = recordOf(subject, conflict);
      expect(first.cause, ConflictCause.version);
      expect(first.stage, ConflictStage.open);
      expect(first.kind?.label, 'Cambio de corral ficticio');
      expect(first.receipt?.errorMessage, versionConflictMessage);
      expect(first.receipt?.receivedAt, DateTime.utc(2026, 11, 19, 15, 5));
      expect(first.operation.effectiveDate, '2026-11-18');
      expect(first.operation.payload, editPayload);

      final second = recordOf(subject, rejected);
      expect(second.cause, ConflictCause.validation);
      expect(second.stage, ConflictStage.open);
    });

    test('sin acceso a la cola no expone nada', () async {
      final subject = center();
      await subject.refresh();
      expect(subject.snapshot.phase, ConflictPhase.closed);
      expect(subject.snapshot.records, isEmpty);
    });

    test('si la autorización no incluye las capturas, lo informa sin '
        'mostrar registros', () async {
      final seed = await open();
      await seedQueued(seed);
      await seed.close();
      slot.store = await open(permits: (_) => false);

      final subject = center();
      await subject.refresh();

      expect(subject.snapshot.phase, ConflictPhase.failed);
      expect(subject.snapshot.failure, ConflictLoadFailure.notVisible);
      expect(subject.snapshot.records, isEmpty);
    });
  });

  group('resolución permitida (ADR-005)', () {
    test('confirma una operación nueva con la versión vigente y el enlace a '
        'la captura en conflicto, sin tocar la original', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final subject = center();
      final record = await only(subject);

      final current = await subject.loadCurrent(record);
      expect(current, isA<ConflictCurrentFound>());
      expect(reader.requests.single, (
        ranchId: conflictRanch,
        animalId: conflictAnimal,
      ));
      expect(
        subject.optionsFor(record, current).canConfirmOnCurrentVersion,
        isTrue,
      );

      final result = await subject.confirmOnCurrentVersion(
        record,
        current as ConflictCurrentFound,
      );

      expect(result.status, ConflictResolutionStatus.saved);
      final created = (await successors(store, conflict)).single;
      expect(created.operationId, result.operationId);
      expect(created.operationId, isNot(conflict));
      expect(created.state, OperationState.onDevice);
      expect(created.kind, queueVehicleCode);
      expect(created.resourceId, conflictAnimal);
      expect(created.baseVersion, 5);
      expect(created.payload, editPayload);
      expect(created.effectiveDate, '2026-11-18');
      expect(created.authorizationRef, conflictAuthorization);
      expect(created.deviceId, conflictDevice);
      // Las cinco claves del sobre; lo que no se puede comprobar va nulo.
      expect(created.captureContext, {
        'declared_at': '2026-11-20T09:00:00.000Z',
        'server_reference_at': null,
        'monotonic_elapsed_ms': null,
        'boot_context_id': null,
        'time_confidence': null,
      });

      // Lo capturado se conserva tal cual, con su acuse de conflicto.
      final original = await store.queue.find(conflictRanch, conflict);
      expect(original!.state, OperationState.conflict);
      expect(original.baseVersion, 3);
      expect(original.supersedesOperationId, isNull);
      expect(
        (await store.queue.receipt(conflictRanch, conflict))!.status,
        ReceiptStatus.conflict,
      );

      final after = recordOf(subject, conflict);
      expect(after.stage, ConflictStage.onTheWay);
      expect(after.followUp!.status, ConflictFollowUpStatus.savedOnDevice);
      expect(after.followUp!.operationId, created.operationId);
      expect(subject.snapshot.needingAttention, 0);
    });

    test('repetir la resolución, o pedirla dos veces a la vez, deja una sola '
        'operación', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final subject = center();
      final record = await only(subject);
      final current = currentAnimal();

      final both = await Future.wait([
        subject.confirmOnCurrentVersion(record, current),
        subject.confirmOnCurrentVersion(record, current),
      ]);
      final again = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(version: 9),
      );

      expect(both.map((r) => r.status), [
        ConflictResolutionStatus.saved,
        ConflictResolutionStatus.alreadyAnswered,
      ]);
      expect(again.status, ConflictResolutionStatus.alreadyAnswered);
      final created = await successors(store, conflict);
      expect(created, hasLength(1));
      expect(created.single.baseVersion, 5);
      expect(both.last.operationId, created.single.operationId);
    });

    test('el enlace guardado solo contiene identificadores', () async {
      final store = slot.store = await open();
      await seedQueued(store);
      final subject = center();
      final record = await only(subject);

      await subject.confirmOnCurrentVersion(record, currentAnimal());

      final stored = intents.entries.values.single;
      expect(stored, isNot(contains('corral_nombre')));
      expect(stored, isNot(contains('Corral ficticio')));
      expect(stored, contains(record.operationId));
    });

    test('cuando el servidor confirma la operación nueva y sale de la cola, '
        'el conflicto queda resuelto y no se ofrece otra vez', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final subject = center();
      final record = await only(subject);
      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      await recordTestReceipt(
        store,
        result.operationId!,
        status: ReceiptStatus.confirmed,
      );
      await subject.refresh();
      expect(recordOf(subject, conflict).stage, ConflictStage.resolved);

      // La confirmada sale de la cola; el enlace durable la recuerda.
      expect(await store.queue.purgeConfirmed(conflictRanch), 1);
      final restarted = center();
      await restarted.refresh();
      final resolved = recordOf(restarted, conflict);
      expect(resolved.stage, ConflictStage.resolved);
      expect(resolved.followUp!.status, ConflictFollowUpStatus.confirmed);
      expect(
        restarted.optionsFor(resolved, currentAnimal()).block,
        ConflictBlock.alreadyAnswered,
      );
      final again = await restarted.confirmOnCurrentVersion(
        resolved,
        currentAnimal(version: 8),
      );
      expect(again.status, ConflictResolutionStatus.alreadyAnswered);
      expect(await successors(store, conflict), isEmpty);
      expect(
        (await store.queue.pending(conflictRanch)).single.operationId,
        conflict,
      );
    });
  });

  group('quién no puede resolver', () {
    test('un trabajador ve el conflicto y no puede resolverlo: no se guarda '
        'nada', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      actor.actor = ownerActor(profile: 'WORKER');
      final subject = center();
      final record = await only(subject);

      expect(
        subject.optionsFor(record, currentAnimal()).block,
        ConflictBlock.notOwner,
      );
      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      expect(result.status, ConflictResolutionStatus.notAllowed);
      expect(result.block, ConflictBlock.notOwner);
      expect(await successors(store, conflict), isEmpty);
      expect(intents.entries, isEmpty);
    });

    test('un dueño sin la concesión de captura tampoco', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      actor.actor = ownerActor(permissions: {'animals.view'});
      final subject = center();
      final record = await only(subject);

      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      expect(result.block, ConflictBlock.missingGrant);
      expect(await successors(store, conflict), isEmpty);
    });

    test('un parto real (alta, sin versión base) sigue su ruta institucional '
        'con cualquier motivo de conflicto, aunque sea el dueño', () async {
      final store = slot.store = await open();
      final ids = <String>[];
      for (final code in ['STATE_CONFLICT', 'VERSION_CONFLICT']) {
        ids.add(
          await seedQueued(
            store,
            errorCode: code,
            capture: conflictCapture(
              kind: 'BIRTH_CREATE',
              baseVersion: null,
              payload: const {
                'crias': [
                  {'sexo': 'FEMALE'},
                  {'sexo': 'MALE'},
                ],
              },
            ),
          ),
        );
      }
      final subject = center();
      await subject.refresh();

      for (final id in ids) {
        final record = recordOf(subject, id);
        expect(record.operation.baseVersion, isNull);
        expect(
          subject.optionsFor(record, currentAnimal()).block,
          ConflictBlock.protectedAssociation,
        );
        final result = await subject.confirmOnCurrentVersion(
          record,
          currentAnimal(),
        );
        expect(result.block, ConflictBlock.protectedAssociation);
        expect(await successors(store, id), isEmpty);
      }
    });

    test('un peso real es un alta sin versión base: nunca se ofrece '
        'confirmarlo sobre una versión', () async {
      final store = slot.store = await open();
      OperationCapture weight({int? baseVersion}) => conflictCapture(
        kind: 'WEIGHT_CREATE',
        baseVersion: baseVersion,
        payload: const {'peso_kg': 41.5},
      );
      final byState = await seedQueued(
        store,
        errorCode: 'STATE_CONFLICT',
        capture: weight(),
      );
      // Aunque un servidor respondiera con un conflicto de versión, o la
      // captura trajera una versión base, un alta no se confirma.
      final byVersion = await seedQueued(store, capture: weight());
      final withBase = await seedQueued(store, capture: weight(baseVersion: 3));
      // Con los tipos reales de la aplicación, no con la edición ficticia.
      final subject = center(kinds: defaultConflictKinds);
      await subject.refresh();

      expect(recordOf(subject, byState).kind?.label, 'Peso');
      expect(
        subject.optionsFor(recordOf(subject, byState), currentAnimal()).block,
        ConflictBlock.stateConflict,
      );
      for (final id in [byVersion, withBase]) {
        final record = recordOf(subject, id);
        expect(
          subject.optionsFor(record, currentAnimal()).block,
          ConflictBlock.notVersioned,
        );
        final result = await subject.confirmOnCurrentVersion(
          record,
          currentAnimal(),
        );
        expect(result.status, ConflictResolutionStatus.notAllowed);
        expect(result.block, ConflictBlock.notVersioned);
        expect(await successors(store, id), isEmpty);
      }
      expect(intents.entries, isEmpty);
    });

    test('si la autorización offline no permite capturar, la cola lo niega y '
        'no queda ninguna operación', () async {
      final seed = await open();
      final conflict = await seedQueued(seed);
      await seed.close();
      final store = slot.store = await open(
        permits: (permission) =>
            permission.capability == OfflineCapability.consult,
      );
      final subject = center();
      final record = await only(subject);

      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      expect(result.status, ConflictResolutionStatus.notAllowed);
      expect(result.block, ConflictBlock.captureNotAllowedHere);
      expect(await successors(store, conflict), isEmpty);
    });

    test('un conflicto de estado, de folio o de identidad no ofrece '
        'confirmar', () async {
      final store = slot.store = await open();
      final byCode = <String, ConflictBlock>{
        'STATE_CONFLICT': ConflictBlock.stateConflict,
        'ANIMAL_FOLIO_CONFLICT': ConflictBlock.folioConflict,
        'IDEMPOTENCY_CONFLICT': ConflictBlock.idempotency,
        'CODIGO_FICTICIO_NUEVO': ConflictBlock.unknownCause,
      };
      final ids = <String, String>{};
      for (final code in byCode.keys) {
        ids[code] = await seedQueued(store, errorCode: code);
      }
      final subject = center();
      await subject.refresh();

      for (final MapEntry(key: code, value: block) in byCode.entries) {
        final record = recordOf(subject, ids[code]!);
        expect(subject.optionsFor(record, currentAnimal()).block, block);
        final result = await subject.confirmOnCurrentVersion(
          record,
          currentAnimal(),
        );
        expect(result.status, ConflictResolutionStatus.notAllowed);
        expect(result.block, block);
        expect(await successors(store, ids[code]!), isEmpty);
      }
    });

    test(
      'una captura rechazada por validación no se reenvía ni se oculta',
      () async {
        final store = slot.store = await open();
        final rejected = await seedQueued(
          store,
          status: ReceiptStatus.rejected,
          errorCode: 'VALIDATION_ERROR',
          errorMessage: 'Revisa los datos enviados.',
        );
        final subject = center();
        final record = await only(subject);

        expect(record.cause, ConflictCause.validation);
        expect(record.needsAttention, isTrue);
        expect(record.operation.payload, editPayload);
        expect(
          subject.optionsFor(record, currentAnimal()).block,
          ConflictBlock.rejection,
        );
        final result = await subject.confirmOnCurrentVersion(
          record,
          currentAnimal(),
        );
        expect(result.status, ConflictResolutionStatus.notAllowed);
        expect(result.block, ConflictBlock.rejection);
        expect(await successors(store, rejected), isEmpty);
        // Volver a leer no cambia nada: no hay bucle ni reintento.
        await subject.refresh();
        await subject.refresh();
        expect(
          (await store.queue.pending(conflictRanch)).single.operationId,
          rejected,
        );
        expect(reader.requests, isEmpty);
      },
    );
  });

  group('registro que ya no se puede leer', () {
    test('sin la concesión de consulta no se pregunta al servidor ni se '
        'ofrece resolver', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      actor.actor = ownerActor(permissions: {'animals.edit'});
      final subject = center();
      final record = await only(subject);

      final current = await subject.loadCurrent(record);

      expect(current, isA<ConflictCurrentNotVisible>());
      expect(reader.requests, isEmpty);
      expect(
        subject.optionsFor(record, current).block,
        ConflictBlock.currentNotVisible,
      );
      expect(await successors(store, conflict), isEmpty);
    });

    test('si el servidor ya no deja ver el registro, no se muestra su valor '
        'ni se ofrece resolver; lo capturado se conserva', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      reader.result = const ConflictCurrentNotVisible();
      final subject = center();
      final record = await only(subject);

      final current = await subject.loadCurrent(record);

      expect(current, isA<ConflictCurrentNotVisible>());
      final options = subject.optionsFor(record, current);
      expect(options.canConfirmOnCurrentVersion, isFalse);
      expect(options.block, ConflictBlock.currentNotVisible);
      expect(
        (await store.queue.find(conflictRanch, conflict))!.payload,
        editPayload,
      );
    });

    test('sin conexión no se confirma a ciegas', () async {
      slot.store = await open();
      await seedQueued(slot.store!);
      reader.result = unavailableCurrent;
      final subject = center();
      final record = await only(subject);

      final current = await subject.loadCurrent(record);

      expect(
        subject.optionsFor(record, current).block,
        ConflictBlock.currentUnavailable,
      );
      expect(
        subject.optionsFor(record, null).block,
        ConflictBlock.currentNotLoaded,
      );
    });
  });

  group('resolución en duda o que vuelve a chocar', () {
    test('si no se sabe si quedó guardada, no se ofrece repetirla hasta '
        'comprobarlo; al comprobarlo solo existe una', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final faulty = FaultyQueue(slot.port())
        ..confirmAnswers = ConflictWriteStatus.inDoubt
        ..intentAnswers = ConflictIntentStatus.inDoubt;
      final subject = center(queue: faulty);
      final record = await only(subject);

      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      expect(result.status, ConflictResolutionStatus.inDoubt);
      final doubtful = recordOf(subject, conflict);
      expect(doubtful.stage, ConflictStage.inDoubt);
      expect(doubtful.needsAttention, isTrue);
      expect(
        subject.optionsFor(doubtful, currentAnimal()).block,
        ConflictBlock.resolutionInDoubt,
      );
      final blocked = await subject.confirmOnCurrentVersion(
        doubtful,
        currentAnimal(),
      );
      expect(blocked.status, ConflictResolutionStatus.inDoubt);
      expect(faulty.confirmCalls, 1);
      expect(await successors(store, conflict), isEmpty);

      // Ya se puede leer la intención: no se había guardado nada.
      faulty
        ..confirmAnswers = null
        ..intentAnswers = null;
      await subject.refresh();
      final reopened = recordOf(subject, conflict);
      expect(reopened.stage, ConflictStage.open);
      final saved = await subject.confirmOnCurrentVersion(
        reopened,
        currentAnimal(),
      );
      expect(saved.status, ConflictResolutionStatus.saved);
      expect(await successors(store, conflict), hasLength(1));
      // La misma intención de principio a fin.
      expect(faulty.registeredIntents, 1);
    });

    test('si la operación nueva vuelve a chocar, se resuelve sobre ella y '
        'la primera queda como intento anterior', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final subject = center();
      final first = await subject.confirmOnCurrentVersion(
        await only(subject),
        currentAnimal(),
      );

      await recordTestReceipt(
        store,
        first.operationId!,
        status: ReceiptStatus.conflict,
        errorCode: 'VERSION_CONFLICT',
        errorMessage: versionConflictMessage,
      );
      await subject.refresh();

      final original = recordOf(subject, conflict);
      expect(original.stage, ConflictStage.replaced);
      expect(original.needsAttention, isFalse);
      expect(
        subject.optionsFor(original, currentAnimal()).block,
        ConflictBlock.alreadyAnswered,
      );
      final retry = recordOf(subject, first.operationId!);
      expect(retry.stage, ConflictStage.open);
      expect(retry.attempt, 2);
      expect(retry.cause, ConflictCause.version);
      expect(subject.snapshot.records.first.operationId, first.operationId);

      final second = await subject.confirmOnCurrentVersion(
        retry,
        currentAnimal(version: 6),
      );

      expect(second.status, ConflictResolutionStatus.saved);
      final next = (await successors(store, first.operationId!)).single;
      expect(next.baseVersion, 6);
      expect(next.payload, editPayload);
      // La primera captura conserva un solo sucesor.
      expect(await successors(store, conflict), hasLength(1));
      expect(await store.queue.pending(conflictRanch), hasLength(3));
    });

    test('si la operación nueva es rechazada por validación, no hay bucle: '
        'queda visible y no se reenvía', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final subject = center();
      final first = await subject.confirmOnCurrentVersion(
        await only(subject),
        currentAnimal(),
      );
      await recordTestReceipt(
        store,
        first.operationId!,
        status: ReceiptStatus.rejected,
        errorCode: 'VALIDATION_ERROR',
        errorMessage: 'Revisa los datos enviados.',
      );
      await subject.refresh();

      final rejected = recordOf(subject, first.operationId!);
      expect(rejected.cause, ConflictCause.validation);
      expect(rejected.stage, ConflictStage.open);
      expect(
        subject.optionsFor(rejected, currentAnimal()).block,
        ConflictBlock.rejection,
      );
      expect(recordOf(subject, conflict).stage, ConflictStage.replaced);
      final again = await subject.confirmOnCurrentVersion(
        recordOf(subject, conflict),
        currentAnimal(),
      );
      expect(again.status, ConflictResolutionStatus.alreadyAnswered);
      expect(await store.queue.pending(conflictRanch), hasLength(2));
    });

    test('si no se pueden leer las decisiones guardadas, no se resuelve '
        'nada y nada se sobrescribe', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final entry = 'ovi_intent_${conflictLinksEntryKind}_';
      final subject = center();
      await subject.confirmOnCurrentVersion(
        await only(subject),
        currentAnimal(),
      );
      final key = intents.entries.keys.single;
      expect(key, startsWith(entry));
      final second = await seedQueued(store);
      final rejected = await seedQueued(
        store,
        status: ReceiptStatus.rejected,
        errorCode: 'VALIDATION_ERROR',
      );
      final byState = await seedQueued(store, errorCode: 'STATE_CONFLICT');

      intents.entries[key] = '{ilegible';
      await subject.refresh();

      expect(subject.snapshot.linksReadable, isFalse);
      // Solo un conflicto de versión puede tener una decisión guardada: un
      // rechazo o un conflicto de estado no quedan en duda.
      expect(recordOf(subject, rejected).stage, ConflictStage.open);
      expect(
        subject.optionsFor(recordOf(subject, rejected), null).block,
        ConflictBlock.rejection,
      );
      expect(recordOf(subject, byState).stage, ConflictStage.open);
      final record = recordOf(subject, second);
      expect(record.stage, ConflictStage.inDoubt);
      expect(
        subject.optionsFor(record, currentAnimal()).block,
        ConflictBlock.resolutionInDoubt,
      );
      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );
      expect(result.status, ConflictResolutionStatus.storageUnavailable);
      expect(intents.entries[key], '{ilegible');
      expect(await successors(store, second), isEmpty);
      // La primera sigue enlazada por la propia cola.
      expect(recordOf(subject, conflict).stage, ConflictStage.onTheWay);
    });
  });

  group('cierre de la aplicación a media resolución', () {
    test(
      'cerrada después de decidir y antes de guardar: al volver sigue '
      'abierta y se guarda una sola operación con la misma intención',
      () async {
        final store = slot.store = await open();
        final conflict = await seedQueued(store);
        final faulty = FaultyQueue(slot.port())..crashBeforeConfirm = true;
        final first = center(queue: faulty);
        final record = await only(first);

        await expectLater(
          first.confirmOnCurrentVersion(record, currentAnimal()),
          throwsStateError,
        );
        expect(await successors(store, conflict), isEmpty);
        final linkBefore = (await ConflictLinks(intents)
            .read(conflictAccount, conflictRanch))[conflict]!;
        expect(linkBefore.operationId, isNull);

        // «Reinicio»: otra apertura de la base y otro servicio.
        first.dispose();
        await store.close();
        final reopened = slot.store = await open();
        final restarted = center();
        final again = await only(restarted);
        expect(again.stage, ConflictStage.open);

        final result = await restarted.confirmOnCurrentVersion(
          again,
          currentAnimal(version: 6),
        );

        expect(result.status, ConflictResolutionStatus.saved);
        final created = (await successors(reopened, conflict)).single;
        expect(created.baseVersion, 6);
        final linkAfter = (await ConflictLinks(intents)
            .read(conflictAccount, conflictRanch))[conflict]!;
        expect(linkAfter.intentId, linkBefore.intentId);
        expect(linkAfter.operationId, created.operationId);
      },
    );

    test('cerrada justo después de guardar: al volver la resolución ya '
        'existe y no se crea otra', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final faulty = FaultyQueue(slot.port())..crashAfterConfirm = true;
      final first = center(queue: faulty);
      final record = await only(first);

      await expectLater(
        first.confirmOnCurrentVersion(record, currentAnimal()),
        throwsStateError,
      );
      final created = (await successors(store, conflict)).single;

      first.dispose();
      await store.close();
      final reopened = slot.store = await open();
      final restarted = center();
      final again = await only(restarted)
          .then((_) => recordOf(restarted, conflict));

      expect(again.stage, ConflictStage.onTheWay);
      expect(again.followUp!.operationId, created.operationId);
      final result = await restarted.confirmOnCurrentVersion(
        again,
        currentAnimal(version: 7),
      );
      expect(result.status, ConflictResolutionStatus.alreadyAnswered);
      expect(await successors(reopened, conflict), hasLength(1));
    });

    test('la resolución guardada y luego confirmada se reconoce por su '
        'intención aunque el enlace no llegó a anotar la operación', () async {
      final store = slot.store = await open();
      final conflict = await seedQueued(store);
      final faulty = FaultyQueue(slot.port())..crashAfterConfirm = true;
      final first = center(queue: faulty);
      await expectLater(
        first.confirmOnCurrentVersion(await only(first), currentAnimal()),
        throwsStateError,
      );
      final created = (await successors(store, conflict)).single;
      await recordTestReceipt(
        store,
        created.operationId,
        status: ReceiptStatus.confirmed,
      );
      expect(await store.queue.purgeConfirmed(conflictRanch), 1);

      final restarted = center();
      await restarted.refresh();

      final resolved = recordOf(restarted, conflict);
      expect(resolved.stage, ConflictStage.resolved);
      expect(resolved.followUp!.operationId, created.operationId);
    });
  });

  group('cambio de cuenta o de rancho con conflictos abiertos', () {
    test('si el acceso se retira a media resolución, entre leer la cola y '
        'guardar, la cola no admite la captura nueva', () async {
      final seed = await open();
      final conflict = await seedQueued(seed);
      await seed.close();
      var current = true;
      final store = await openConflictStore(phone, current: () => current);
      addTearDown(store.close);
      slot.store = store;
      // Justo antes de guardar: bloqueo, otra sesión u otro rancho.
      final faulty = FaultyQueue(slot.port())
        ..beforeConfirm = () => current = false;
      final subject = center(queue: faulty);
      final record = await only(subject);

      final result = await subject.confirmOnCurrentVersion(
        record,
        currentAnimal(),
      );

      expect(faulty.confirmCalls, 1);
      expect(result.status, ConflictResolutionStatus.notAllowed);
      expect(result.block, ConflictBlock.captureNotAllowedHere);
      // Con el acceso de vuelta: no se guardó ninguna operación nueva y el
      // conflicto sigue abierto con su misma intención.
      current = true;
      expect(await successors(store, conflict), isEmpty);
      faulty.beforeConfirm = null;
      await subject.refresh();
      final again = await subject.confirmOnCurrentVersion(
        recordOf(subject, conflict),
        currentAnimal(),
      );
      expect(again.status, ConflictResolutionStatus.saved);
      expect(await successors(store, conflict), hasLength(1));
      expect(faulty.registeredIntents, 1);
    });

    test('al cambiar de rancho no se muestra ni se resuelve lo del rancho '
        'anterior', () async {
      final first = slot.store = await open();
      final conflict = await seedQueued(first);
      final subject = center();
      final stale = await only(subject);

      await first.close();
      final second = await open(ranchId: otherRanch);
      // El almacenamiento cambia antes de que llegue ningún aviso.
      slot.store = second;
      expect(subject.snapshot.records, isEmpty);
      actor.actor = ownerActor(ranchId: otherRanch);
      await subject.refresh();

      expect(subject.snapshot.phase, ConflictPhase.ready);
      expect(subject.snapshot.scope?.ranchId, otherRanch);
      expect(subject.snapshot.records, isEmpty);
      expect(
        subject.optionsFor(stale, currentAnimal()).block,
        ConflictBlock.outOfScope,
      );
      expect(
        await subject.loadCurrent(stale),
        isA<ConflictCurrentNotVisible>(),
      );
      expect(reader.requests, isEmpty);
      final result = await subject.confirmOnCurrentVersion(
        stale,
        currentAnimal(),
      );
      expect(result.status, ConflictResolutionStatus.contextChanged);
      expect(await second.queue.pending(otherRanch), isEmpty);
      expect(intents.entries, isEmpty);

      // Al volver al primer rancho, su conflicto sigue intacto.
      await second.close();
      final back = slot.store = await open();
      actor.actor = ownerActor();
      await subject.refresh();
      expect(subject.snapshot.records.single.operationId, conflict);
      expect(await successors(back, conflict), isEmpty);
    });

    test('con el rancho de la sesión distinto al del almacenamiento no se '
        'expone nada', () async {
      slot.store = await open();
      await seedQueued(slot.store!);
      final subject = center();
      await subject.refresh();
      expect(subject.snapshot.records, hasLength(1));

      actor.actor = ownerActor(ranchId: otherRanch);

      expect(subject.snapshot.phase, ConflictPhase.closed);
      expect(subject.snapshot.records, isEmpty);
    });

    test('otra cuenta en el mismo teléfono no ve los conflictos ni las '
        'decisiones de la primera', () async {
      final first = slot.store = await open();
      final conflict = await seedQueued(first);
      final subject = center();
      final stale = await only(subject);
      await subject.confirmOnCurrentVersion(stale, currentAnimal());
      expect(intents.entries, hasLength(1));

      await first.close();
      const other = 'cuenta-ficticia-otra';
      final second = slot.store = await open(accountId: other);
      actor.actor = ownerActor(accountId: other);
      await subject.refresh();

      expect(subject.snapshot.scope?.accountId, other);
      expect(subject.snapshot.records, isEmpty);
      final result = await subject.confirmOnCurrentVersion(
        stale,
        currentAnimal(),
      );
      expect(result.status, ConflictResolutionStatus.contextChanged);
      expect(await second.queue.pending(conflictRanch), isEmpty);
      // Las decisiones de la primera cuenta siguen en su propia entrada.
      expect(intents.entries, hasLength(1));
      expect(await ConflictLinks(intents).read(other, conflictRanch), isEmpty);
      expect(
        (await ConflictLinks(
          intents,
        ).read(conflictAccount, conflictRanch)).keys,
        [conflict],
      );
    });

    test('si el acceso cambia mientras se consulta el valor vigente, la '
        'respuesta no se entrega', () async {
      final first = slot.store = await open();
      await seedQueued(first);
      final subject = center();
      final record = await only(subject);
      reader.beforeAnswer = () => slot.store = null;

      final current = await subject.loadCurrent(record);

      expect(reader.requests, hasLength(1));
      expect(current, isA<ConflictCurrentNotVisible>());
      expect(subject.snapshot.phase, ConflictPhase.closed);
    });
  });
}
