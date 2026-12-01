// MOB-023: qué resolución se permite a quién (reglas 4.4 y ADR-005).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/conflicts/conflict_current.dart';
import 'package:ovimobile/conflicts/conflict_kinds.dart';
import 'package:ovimobile/conflicts/conflict_messages.dart';
import 'package:ovimobile/conflicts/conflict_models.dart';
import 'package:ovimobile/conflicts/conflict_policy.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/conflict_fakes.dart';

/// Descripción del tipo: la edición versionada ficticia o un tipo real.
ConflictKind kindOf(String code) => code == fictionalEditCode
    ? fictionalEditKind()
    : defaultConflictKinds.singleWhere((kind) => kind.code == code);

/// Por omisión, una edición versionada (ficticia) sobre la versión 3. Los
/// tipos reales de la cola son altas y se prueban con `baseVersion: null`.
ConflictRecord record({
  String kind = fictionalEditCode,
  ConflictCause cause = ConflictCause.version,
  int? baseVersion = 3,
  String? resourceId = conflictAnimal,
  ConflictFollowUp? followUp,
  ConflictKind? describedBy,
  bool known = true,
}) => ConflictRecord(
  scope: (accountId: conflictAccount, ranchId: conflictRanch),
  operation: QueuedOperation(
    operationId: 'operacion-ficticia-1',
    ranchId: conflictRanch,
    deviceId: conflictDevice,
    kind: kind,
    payload: editPayload,
    resourceId: resourceId,
    baseVersion: baseVersion,
    state: cause.isRejection
        ? OperationState.rejected
        : OperationState.conflict,
  ),
  cause: cause,
  kind: known ? describedBy ?? kindOf(kind) : null,
  followUp: followUp,
);

ConflictBlock blockFor(
  ConflictRecord record, {
  ConflictActor? actor,
  ConflictCurrent? current,
  bool loaded = true,
}) => conflictOptions(
  record: record,
  actor: actor ?? ownerActor(),
  current: loaded ? current ?? currentAnimal() : null,
).block;

void main() {
  test('el dueño con la concesión de captura confirma un conflicto de '
      'versión cuyo valor vigente ya vio', () {
    final options = conflictOptions(
      record: record(),
      actor: ownerActor(),
      current: currentAnimal(),
    );

    expect(options.canConfirmOnCurrentVersion, isTrue);
    expect(options.block, ConflictBlock.none);
    expect(options.route, ConflictRoute.owner);
    // Sin formulario registrado por el módulo de captura no se ofrece
    // corregir.
    expect(options.canCorrect, isFalse);
  });

  test('sin haber visto el valor vigente no se confirma', () {
    expect(blockFor(record(), loaded: false), ConflictBlock.currentNotLoaded);
    expect(
      blockFor(record(), current: const ConflictCurrentNotVisible()),
      ConflictBlock.currentNotVisible,
    );
    expect(
      blockFor(record(), current: unavailableCurrent),
      ConflictBlock.currentUnavailable,
    );
    expect(
      blockFor(record(), current: const ConflictCurrentNotApplicable()),
      ConflictBlock.notVersioned,
    );
  });

  test('la decisión es por la concesión que dio el servidor, no solo por el '
      'perfil', () {
    expect(
      blockFor(record(), actor: ownerActor(permissions: {'animals.view'})),
      ConflictBlock.missingGrant,
    );
    // La concesión de otro tipo de captura no alcanza.
    expect(
      blockFor(
        record(),
        actor: ownerActor(permissions: {'reproduction.capture'}),
      ),
      ConflictBlock.missingGrant,
    );
  });

  test('quien no es dueño no resuelve, aunque tenga la concesión', () {
    for (final profile in [
      'WORKER',
      'PRIVATE_VETERINARIAN',
      'ASSOCIATION_ADMIN',
      'EVALUATOR',
      'ASSOCIATION_VETERINARIAN',
      'PERFIL_FICTICIO_NUEVO',
    ]) {
      expect(
        blockFor(record(), actor: ownerActor(profile: profile)),
        ConflictBlock.notOwner,
        reason: profile,
      );
    }
  });

  test('un evento protegido conserva su ruta institucional o veterinaria', () {
    // Un parto real es un alta: sin versión base. Su ruta se dice con
    // cualquier motivo de conflicto, no solo con el de versión.
    for (final cause in [
      ConflictCause.version,
      ConflictCause.state,
      ConflictCause.folio,
      ConflictCause.otherConflict,
    ]) {
      expect(
        blockFor(record(kind: 'BIRTH_CREATE', baseVersion: null, cause: cause)),
        ConflictBlock.protectedAssociation,
        reason: cause.name,
      );
    }
    // Un parto rechazado se corrige como cualquier rechazo.
    expect(
      blockFor(
        record(
          kind: 'BIRTH_CREATE',
          baseVersion: null,
          cause: ConflictCause.validation,
        ),
      ),
      ConflictBlock.rejection,
    );
    const veterinary = ConflictKind(
      code: 'WEIGHT_CREATE',
      label: 'Tratamiento ficticio',
      captureGrant: 'weights.capture',
      route: ConflictRoute.veterinary,
      fields: [],
    );
    expect(
      blockFor(record(describedBy: veterinary)),
      ConflictBlock.protectedVeterinary,
    );
  });

  test('solo el conflicto de versión se resuelve confirmando', () {
    expect(
      blockFor(record(cause: ConflictCause.state)),
      ConflictBlock.stateConflict,
    );
    expect(
      blockFor(record(cause: ConflictCause.folio)),
      ConflictBlock.folioConflict,
    );
    expect(
      blockFor(record(cause: ConflictCause.idempotency)),
      ConflictBlock.idempotency,
    );
    expect(
      blockFor(record(cause: ConflictCause.otherConflict)),
      ConflictBlock.unknownCause,
    );
    for (final cause in [
      ConflictCause.validation,
      ConflictCause.denied,
      ConflictCause.otherRejection,
    ]) {
      expect(blockFor(record(cause: cause)), ConflictBlock.rejection);
    }
  });

  test('sin versión base, sin recurso o con un tipo desconocido no se '
      'ofrece nada', () {
    expect(blockFor(record(baseVersion: null)), ConflictBlock.notVersioned);
    expect(blockFor(record(resourceId: null)), ConflictBlock.notVersioned);
    // Un alta (peso) no se confirma sobre una versión aunque el servidor
    // respondiera conflicto de versión o la captura trajera versión base.
    expect(
      blockFor(record(kind: 'WEIGHT_CREATE', baseVersion: null)),
      ConflictBlock.notVersioned,
    );
    expect(blockFor(record(kind: 'WEIGHT_CREATE')), ConflictBlock.notVersioned);
    for (final kind in defaultConflictKinds) {
      expect(kind.versioned, isFalse, reason: kind.code);
    }
    expect(blockFor(record(known: false)), ConflictBlock.unknownKind);
  });

  test('con una captura que ya la sustituye no se ofrece otra', () {
    for (final status in ConflictFollowUpStatus.values) {
      final blocked = blockFor(
        record(followUp: ConflictFollowUp(status: status)),
      );
      expect(
        blocked,
        status == ConflictFollowUpStatus.inDoubt
            ? ConflictBlock.resolutionInDoubt
            : ConflictBlock.alreadyAnswered,
        reason: status.name,
      );
    }
  });

  test('«Corregir y volver a capturar» solo aparece con el formulario del '
      'módulo de captura y para quien puede hacerlo', () {
    final withForm = fictionalEditKind().withCorrection((_, _) async {});
    ConflictOptions options(ConflictRecord record, [ConflictActor? actor]) =>
        conflictOptions(
          record: record,
          actor: actor ?? ownerActor(),
          current: currentAnimal(),
        );

    expect(
      options(record(cause: ConflictCause.state, describedBy: withForm))
          .canCorrect,
      isTrue,
    );
    expect(
      options(record(cause: ConflictCause.validation, describedBy: withForm))
          .canCorrect,
      isTrue,
    );
    // Corregir un rechazo es capturar de nuevo: basta la concesión.
    expect(
      options(
        record(cause: ConflictCause.validation, describedBy: withForm),
        ownerActor(profile: 'WORKER'),
      ).canCorrect,
      isTrue,
    );
    expect(
      options(
        record(cause: ConflictCause.validation, describedBy: withForm),
        ownerActor(profile: 'WORKER', permissions: {'animals.view'}),
      ).canCorrect,
      isFalse,
    );
    // Corregir un conflicto es resolverlo: solo el dueño.
    expect(
      options(
        record(cause: ConflictCause.state, describedBy: withForm),
        ownerActor(profile: 'WORKER'),
      ).canCorrect,
      isFalse,
    );
    expect(
      options(record(cause: ConflictCause.idempotency, describedBy: withForm))
          .canCorrect,
      isFalse,
    );
    expect(
      options(
        record(
          cause: ConflictCause.state,
          describedBy: withForm,
          followUp: const ConflictFollowUp(
            status: ConflictFollowUpStatus.savedOnDevice,
          ),
        ),
      ).canCorrect,
      isFalse,
    );
  });

  test('la causa se decide por el código del acuse, nunca por el mensaje', () {
    expect(
      conflictCauseOf(OperationState.conflict, 'VERSION_CONFLICT'),
      ConflictCause.version,
    );
    expect(
      conflictCauseOf(OperationState.conflict, 'STATE_CONFLICT'),
      ConflictCause.state,
    );
    expect(
      conflictCauseOf(OperationState.conflict, 'ANIMAL_FOLIO_CONFLICT'),
      ConflictCause.folio,
    );
    expect(
      conflictCauseOf(OperationState.conflict, 'IDEMPOTENCY_CONFLICT'),
      ConflictCause.idempotency,
    );
    expect(
      conflictCauseOf(OperationState.conflict, null),
      ConflictCause.otherConflict,
    );
    expect(
      conflictCauseOf(OperationState.rejected, 'VALIDATION_ERROR'),
      ConflictCause.validation,
    );
    expect(
      conflictCauseOf(OperationState.rejected, 'PERMISSION_DENIED'),
      ConflictCause.denied,
    );
    // Un código de conflicto en un rechazo no lo convierte en conflicto.
    expect(
      conflictCauseOf(OperationState.rejected, 'VERSION_CONFLICT'),
      ConflictCause.otherRejection,
    );
  });

  test('cada motivo de bloqueo tiene un mensaje con qué pasó y qué sigue', () {
    for (final block in ConflictBlock.values) {
      if (block == ConflictBlock.none) continue;
      final message = conflictBlockMessage(block, record());
      expect(message.title, isNotEmpty, reason: block.name);
      expect(message.message, isNotEmpty, reason: block.name);
      // 10.2: sin códigos ni identificadores como instrucciones.
      expect(message.title + message.message, isNot(contains('_')));
    }
    for (final cause in ConflictCause.values) {
      expect(conflictCauseTitle(cause), isNotEmpty);
      expect(conflictCauseExplanation(cause), contains('guardada'));
    }
  });

  test('fechas legibles con la zona visible', () {
    expect(formatConflictDay('2026-11-18'), '18 de noviembre de 2026');
    expect(formatConflictDay('18/11/2026'), isNull);
    expect(formatConflictDay(null), isNull);
    expect(
      formatConflictInstant(DateTime.utc(2026, 11, 19, 15, 5)),
      '19 de noviembre de 2026, 09:05 (hora del centro de México)',
    );
    // Cruza la medianoche hacia el día anterior en el centro de México.
    expect(
      formatConflictInstant(DateTime.utc(2026, 12, 1, 3)),
      '30 de noviembre de 2026, 21:00 (hora del centro de México)',
    );
  });

  test('los valores se muestran sin identificadores', () {
    expect(formatKilograms(41.5), '41.5 kg');
    expect(formatKilograms(40), '40 kg');
    expect(formatKilograms(40.25), '40.25 kg');
    expect(formatKilograms('40'), isNull);
    expect(formatPlainText('  Destete '), 'Destete');
    expect(formatPlainText('00000000-0000-4000-8000-000000000001'), isNull);
    expect(formatListCount(const [1, 2]), '2');
    expect(conflictCurrentValueLabel('estado_inventario', 'DEAD'), 'Muerto');
    expect(
      conflictCurrentValueLabel('estado_inventario', 'CODIGO_NUEVO'),
      'Estado no reconocido por esta versión',
    );
    expect(
      conflictCurrentValueLabel(
        'folio',
        '00000000-0000-4000-8000-000000000001',
      ),
      isEmpty,
    );
  });
}
