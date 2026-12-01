// Altas de animales en duda y su acuse (ADR-005, «Reintentos»): tras una
// respuesta perdida se consulta primero el acuse; si existe se aplica su
// estado y se recupera la ficha; solo con 404 se reenvía la misma operación;
// si la consulta falla, el alta se conserva y no se envía nada.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/pending_animal_registrations.dart';

import '../../support/animal_fakes.dart';

const _account = 'cuenta-ficticia-a';
const _ranch = 'rancho-ficticio-a';

const _unauthorized = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'Tu acceso ya no es válido.',
    action: 'Vuelve a iniciar sesión para continuar.',
  ),
  kind: AnimalRegistrationFailureKind.notProcessed,
);

const _forbidden = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'No tienes permiso para esta acción en el rancho activo.',
    action: 'Si lo necesitas, pide al dueño del rancho que te lo conceda.',
  ),
  kind: AnimalRegistrationFailureKind.knownRejection,
);

/// Servicio cuya consulta de acuse o de ficha lanza.
class _ThrowingService extends FakeAnimalService {
  bool throwOnLookup = false;
  bool throwOnDetail = false;

  @override
  Future<ReceiptLookupResult> lookupRegistration(String operationId) {
    if (throwOnLookup) {
      lookupCalls.add(operationId);
      throw Exception('fallo ficticio de la consulta');
    }
    return super.lookupRegistration(operationId);
  }

  @override
  Future<AnimalDetailResult> fetchAnimal({
    required String ranchId,
    required String animalId,
  }) {
    if (throwOnDetail) {
      detailCalls.add(animalId);
      throw Exception('fallo ficticio de la ficha');
    }
    return super.fetchAnimal(ranchId: ranchId, animalId: animalId);
  }
}

void main() {
  late _ThrowingService service;
  late PendingAnimalRegistrations pending;

  setUp(() {
    service = _ThrowingService();
    pending = PendingAnimalRegistrations(
      now: () => DateTime.utc(2026, 11, 23, 18),
    );
  });
  tearDown(() => pending.dispose());

  /// Deja un alta en duda: el servidor la aplicó o no, según [applied], y la
  /// respuesta no llegó.
  Future<PendingAnimalRegistration> inDoubt({
    bool applied = true,
    AnimalRegistrationDraft? draft,
  }) async {
    if (applied) {
      service.loseNextResponse = true;
    } else {
      service.registerResults.add(lostResponse);
    }
    await pending.register(
      service,
      accountId: _account,
      ranchId: _ranch,
      draft: draft ?? completeDraft(),
    );
    final item = pending.pendingFor(_account, _ranch).single;
    expect(item.inDoubt, isTrue);
    return item;
  }

  Future<AnimalRegistrationResult> retry(PendingAnimalRegistration item) =>
      pending.retry(
        service,
        accountId: _account,
        ranchId: _ranch,
        operationId: item.operationId,
      );

  test('el servidor registró el animal y la respuesta se perdió: se consulta '
      'el acuse, se recupera su ficha y no se envía nada más', () async {
    final item = await inDoubt();
    expect(service.registerCalls, hasLength(1));
    expect(service.animals[_ranch], hasLength(1));

    final result = await retry(item);

    expect(result, isA<AnimalRegistered>());
    final animal = (result as AnimalRegistered).animal;
    expect(animal.id, animalIdThree);
    expect(animal.folio, 'OV-010');
    // Consulta del acuse por el identificador del alta, luego la ficha del
    // animal que el acuse identifica; ningún envío nuevo.
    expect(service.order, ['register', 'lookup', 'detail']);
    expect(service.lookupCalls, [item.operationId]);
    expect(service.detailCalls, [animalIdThree]);
    expect(service.registerCalls, hasLength(1));
    expect(service.animals[_ranch], hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
    expect(pending.folioAwaitingResult(_account, _ranch, 'OV-010'), isFalse);
  });

  test('si la consulta del acuse falla, el alta se conserva en duda y no se '
      'envía nada', () async {
    final item = await inDoubt();
    service.lookupResults.add(animalLookupUnavailable);

    final result = await retry(item);

    expect(result, isA<AnimalRegistrationFailed>());
    final failure = result as AnimalRegistrationFailed;
    expect(failure.kind, AnimalRegistrationFailureKind.resultUnavailable);
    expect(failure.message, animalLookupUnavailable.message);
    expect(failure.supportReference, 'req-ficticia-acuse');
    expect(service.registerCalls, hasLength(1));
    expect(service.detailCalls, isEmpty);
    final kept = pending.pendingFor(_account, _ranch).single;
    expect(kept, same(item));
    expect(kept.inDoubt, isTrue);
    expect(kept.lastFailure, same(failure));
    expect(pending.folioAwaitingResult(_account, _ranch, 'ov-010'), isTrue);

    // Cuando la consulta vuelve a responder, se resuelve con la misma alta.
    expect(await retry(item), isA<AnimalRegistered>());
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  for (final problem in ReceiptLookupProblem.values) {
    test('consulta fallida ($problem): se conserva y no se reenvía', () async {
      final item = await inDoubt(applied: false);
      service.lookupResults.add(
        ReceiptLookupFailed(
          problem: problem,
          message: const UserMessage(
            title: 'Mensaje ficticio de la consulta.',
            action: 'Acción ficticia.',
          ),
        ),
      );
      final result = await retry(item);
      expect(
        (result as AnimalRegistrationFailed).kind,
        AnimalRegistrationFailureKind.resultUnavailable,
      );
      expect(service.registerCalls, hasLength(1));
      expect(pending.pendingFor(_account, _ranch).single.inDoubt, isTrue);
    });
  }

  test('si la consulta del acuse lanza, cuenta como fallida: se conserva y '
      'no se reenvía', () async {
    final item = await inDoubt();
    service.throwOnLookup = true;
    final result = await retry(item);
    expect(
      (result as AnimalRegistrationFailed).kind,
      AnimalRegistrationFailureKind.resultUnavailable,
    );
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch).single, same(item));
  });

  test('sin acuse (404): se reenvía la misma operación, con el mismo '
      'identificador y contenido', () async {
    final draft = completeDraft();
    final item = await inDoubt(applied: false, draft: draft);

    final result = await retry(item);

    expect(result, isA<AnimalRegistered>());
    expect(service.order, ['register', 'lookup', 'register']);
    expect(service.registerCalls, hasLength(2));
    for (final call in service.registerCalls) {
      expect(call.operationId, item.operationId);
      expect(call.draft, same(draft));
      expect(call.ranchId, _ranch);
    }
    expect(service.animals[_ranch], hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('sin acuse y 403 al reenviar: sigue en duda y el siguiente reintento '
      'vuelve a consultar', () async {
    final item = await inDoubt(applied: false);
    service.registerResults.add(_forbidden);
    expect(await retry(item), same(_forbidden));
    expect(pending.pendingFor(_account, _ranch).single.inDoubt, isTrue);

    await retry(item);
    expect(service.order, [
      'register',
      'lookup',
      'register',
      'lookup',
      'register',
    ]);
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('un alta que no se procesó (401) y nunca estuvo en duda se reenvía '
      'sin consultar: no hay resultado que buscar', () async {
    service.registerResults.add(_unauthorized);
    await pending.register(
      service,
      accountId: _account,
      ranchId: _ranch,
      draft: completeDraft(),
    );
    final item = pending.pendingFor(_account, _ranch).single;
    expect(item.inDoubt, isFalse);

    expect(await retry(item), isA<AnimalRegistered>());
    expect(service.lookupCalls, isEmpty);
    expect(service.order, ['register', 'register']);
    expect(service.registerCalls.last.operationId, item.operationId);
  });

  test(
    'acuse EVIDENCE_PENDING: el animal existe; se recupera su ficha',
    () async {
      final item = await inDoubt();
      service.lookupResults.add(
        animalReceipt(
          item.operationId,
          status: ApiReceiptStatus.evidencePending,
        ),
      );
      expect(await retry(item), isA<AnimalRegistered>());
      expect(service.registerCalls, hasLength(1));
      expect(pending.pendingFor(_account, _ranch), isEmpty);
    },
  );

  test('acuse confirmado sin animal (canal restringido): termina sin '
      'reenviar y sin pedir una ficha', () async {
    final item = await inDoubt();
    service.lookupResults.add(
      animalReceipt(item.operationId, resourceId: null),
    );
    final result = await retry(item);
    expect(result, isA<AnimalRegistrationConfirmed>());
    final confirmed = result as AnimalRegistrationConfirmed;
    expect(confirmed.folio, 'OV-010');
    expect(confirmed.recordWithheld, isTrue);
    expect(service.detailCalls, isEmpty);
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('acuse confirmado y la ficha no se puede cargar: el alta termina '
      'como confirmada, sin reenviar', () async {
    final item = await inDoubt();
    service.detailResult = const AnimalDetailFailed(
      message: UserMessageFixture.timeout,
      supportReference: 'req-ficticia-ficha',
    );
    final result = await retry(item);
    expect(result, isA<AnimalRegistrationConfirmed>());
    final confirmed = result as AnimalRegistrationConfirmed;
    expect(confirmed.recordWithheld, isFalse);
    expect(confirmed.supportReference, 'req-ficticia-ficha');
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('acuse confirmado y la consulta de la ficha lanza: confirmada, sin '
      'reenviar', () async {
    final item = await inDoubt();
    service.throwOnDetail = true;
    final result = await retry(item);
    expect((result as AnimalRegistrationConfirmed).recordWithheld, isFalse);
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('acuse UNDER_REVIEW: quedó en revisión; no se reenvía', () async {
    final item = await inDoubt();
    service.lookupResults.add(
      animalReceipt(
        item.operationId,
        resourceId: null,
        status: ApiReceiptStatus.underReview,
      ),
    );
    final result = await retry(item);
    expect(result, isA<AnimalRegistrationUnderReview>());
    expect((result as AnimalRegistrationUnderReview).folio, 'OV-010');
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  test('acuse REJECTED con VALIDATION_ERROR: rechazo por dato, termina y no '
      'se reenvía', () async {
    final item = await inDoubt(applied: false);
    service.lookupResults.add(
      animalReceipt(
        item.operationId,
        resourceId: null,
        status: ApiReceiptStatus.rejected,
        error: const ReceiptError(
          code: 'VALIDATION_ERROR',
          message: 'Los datos no son válidos.',
          details: [
            ApiErrorDetail(
              field: 'fecha_ingreso',
              code: 'invalid',
              message: 'La fecha no puede ser futura.',
            ),
            ApiErrorDetail(
              field: 'campo_que_no_existe',
              code: 'invalid',
              message: 'Mensaje general ficticio.',
            ),
          ],
        ),
      ),
    );
    final result = await retry(item);
    expect(result, isA<AnimalRegistrationRejected>());
    final rejected = result as AnimalRegistrationRejected;
    expect(rejected.fieldMessages, {
      AnimalFormField.entryDate: 'La fecha no puede ser futura.',
    });
    expect(rejected.generalMessages, ['Mensaje general ficticio.']);
    expect(rejected.folioConflict, isFalse);
    expect(service.registerCalls, hasLength(1));
    expect(pending.pendingFor(_account, _ranch), isEmpty);
  });

  for (final status in [ApiReceiptStatus.conflict, ApiReceiptStatus.rejected]) {
    test('acuse $status con ANIMAL_FOLIO_CONFLICT: folio ocupado, sin datos '
        'de la otra ficha', () async {
      final item = await inDoubt(applied: false);
      service.lookupResults.add(
        animalReceipt(
          item.operationId,
          resourceId: null,
          status: status,
          error: const ReceiptError(
            code: 'ANIMAL_FOLIO_CONFLICT',
            message: 'El folio ya está ocupado.',
            details: [],
          ),
        ),
      );
      final result = await retry(item);
      expect(result, isA<AnimalRegistrationRejected>());
      final rejected = result as AnimalRegistrationRejected;
      expect(rejected.folioConflict, isTrue);
      expect(rejected.fieldMessages, {
        AnimalFormField.folio: folioTakenMessage,
      });
      expect(service.registerCalls, hasLength(1));
      expect(pending.pendingFor(_account, _ranch), isEmpty);
    });
  }

  test('acuse CONFLICT con otro código o sin error: termina sin afirmar si '
      'el animal existe', () async {
    for (final error in [
      const ReceiptError(
        code: 'IDEMPOTENCY_CONFLICT',
        message: 'Ficticio.',
        details: [],
      ),
      const ReceiptError(
        code: 'STATE_CONFLICT',
        message: 'Ficticio.',
        details: [],
      ),
      null,
    ]) {
      final item = await inDoubt(
        applied: false,
        draft: completeDraft(folio: 'OV-${error?.code.length ?? 0}'),
      );
      service.lookupResults.add(
        animalReceipt(
          item.operationId,
          resourceId: null,
          status: ApiReceiptStatus.conflict,
          error: error,
        ),
      );
      final result = await retry(item);
      expect(result, isA<AnimalRegistrationConflict>(), reason: '$error');
      if (error != null) {
        expect(
          (result as AnimalRegistrationConflict).message,
          describeErrorCode(error.code),
        );
      }
      expect(pending.pendingFor(_account, _ranch), isEmpty);
    }
    // Un envío por alta: ninguna se reenvió.
    expect(service.registerCalls, hasLength(3));
  });

  test('acuse REJECTED con otro código o sin error: rechazo conocido que '
      'termina el alta aunque estuviera en duda', () async {
    for (final error in [
      const ReceiptError(
        code: 'PERMISSION_DENIED',
        message: 'Ficticio.',
        details: [],
      ),
      null,
    ]) {
      final item = await inDoubt(
        applied: false,
        draft: completeDraft(folio: 'OV-${error == null ? 1 : 2}'),
      );
      service.lookupResults.add(
        animalReceipt(
          item.operationId,
          resourceId: null,
          status: ApiReceiptStatus.rejected,
          error: error,
        ),
      );
      final result = await retry(item);
      expect(result, isA<AnimalRegistrationFailed>());
      expect(
        (result as AnimalRegistrationFailed).kind,
        AnimalRegistrationFailureKind.knownRejection,
      );
      expect(pending.pendingFor(_account, _ranch), isEmpty);
    }
    expect(service.registerCalls, hasLength(2));
  });

  test('mientras se consulta el acuse no se puede iniciar otra consulta ni '
      'otra alta con ese folio', () async {
    final item = await inDoubt();
    final resolving = retry(item);
    expect(pending.inFlight(item.operationId), isNotNull);
    expect(pending.isConsulting(item.operationId), isTrue);
    expect(() => retry(item), throwsStateError);
    expect(pending.folioAwaitingResult(_account, _ranch, 'OV-010'), isTrue);
    await resolving;
    expect(pending.inFlight(item.operationId), isNull);
    expect(pending.isConsulting(item.operationId), isFalse);
  });

  test('isConsulting distingue la consulta del reenvío: tras un 404 del '
      'acuse, lo que está en curso es un envío', () async {
    final item = await inDoubt(applied: false);
    final phases = <String>[];
    pending.addListener(() {
      if (pending.inFlight(item.operationId) != null) {
        final phase = pending.isConsulting(item.operationId)
            ? 'consulta'
            : 'envío';
        if (phases.isEmpty || phases.last != phase) phases.add(phase);
      }
    });
    await retry(item);
    expect(phases, ['consulta', 'envío']);
    expect(service.order, ['register', 'lookup', 'register']);
    expect(pending.isConsulting(item.operationId), isFalse);
  });

  test('un envío nuevo o el reenvío de un alta que no se procesó nunca '
      'cuentan como consulta', () async {
    service.registerResults.add(_unauthorized);
    final consulted = <bool>[];
    pending.addListener(() {
      for (final entry in pending.pendingFor(_account, _ranch)) {
        consulted.add(pending.isConsulting(entry.operationId));
      }
    });
    await pending.register(
      service,
      accountId: _account,
      ranchId: _ranch,
      draft: completeDraft(),
    );
    await retry(pending.pendingFor(_account, _ranch).single);
    expect(consulted, isNot(contains(true)));
  });

  test('settles: un acuse confirmado sin ficha termina y una consulta '
      'fallida conserva', () {
    for (final inDoubt in [false, true]) {
      expect(
        PendingAnimalRegistrations.settles(
          const AnimalRegistrationConfirmed(
            folio: 'OV-1',
            recordWithheld: true,
          ),
          inDoubt: inDoubt,
        ),
        isTrue,
      );
      expect(
        PendingAnimalRegistrations.settles(
          const AnimalRegistrationFailed(
            message: UserMessageFixture.timeout,
            kind: AnimalRegistrationFailureKind.resultUnavailable,
          ),
          inDoubt: inDoubt,
        ),
        isFalse,
      );
    }
  });
}
