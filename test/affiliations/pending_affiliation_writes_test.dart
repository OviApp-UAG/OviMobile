// Escrituras de afiliación sin resultado conocido: registro antes de enviar,
// consulta del acuse antes de reenviar y conservación de la intención entre
// reinicios del proceso (ADR-005, «Reintentos»):
//
// «Tras respuesta perdida, timeout o 5xx, se consulta primero el acuse. Si
// existe se aplica su estado; si no existe se reenvía la misma operación,
// nunca una nueva. Si la consulta falla, se conserva la cola y se espera.»
//
// Un «reinicio del proceso» se modela con otro `PendingAffiliationWrites`
// sobre el mismo almacén: la memoria del anterior se pierde y lo único que
// queda es lo guardado en el teléfono. Todos los datos son ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/affiliations/affiliation_models.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/affiliations/pending_affiliation_writes.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';

import '../support/affiliation_fakes.dart';
import '../support/pending_intent_fakes.dart';

const _accountA = 'cuenta-ficticia-1';
const _accountB = 'cuenta-ficticia-2';
const _ranch1 = 'rancho-ficticio-1';
const _ranch2 = 'rancho-ficticio-2';

/// UUID versión 4 (variante RFC 9562), en minúsculas.
final RegExp _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

final DateTime _firstSent = DateTime.utc(2026, 11, 27, 16);

const _message = UserMessage(
  title: 'Título ficticio.',
  action: 'Acción ficticia.',
);

/// 429: el servidor no procesó la solicitud.
const _rateLimited = AffiliationWriteFailed(
  message: _message,
  kind: AffiliationFailureKind.retryLater,
);

/// 403: rechazo conocido de este envío.
const _forbidden = AffiliationWriteFailed(
  message: _message,
  kind: AffiliationFailureKind.knownRejection,
);

AffiliationWriteConflict _conflict(
  AffiliationConflictKind kind, {
  bool durable = false,
}) => AffiliationWriteConflict(kind: kind, message: _message, durable: durable);

/// Acuse ficticio de [operationId] con [status].
ReceiptFound _receipt(
  String operationId,
  ApiReceiptStatus status, {
  ReceiptError? error,
}) => ReceiptFound(
  receipt: ApiReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 27),
    resourceId: null,
    resourceVersion: null,
  ),
  error: error,
);

ReceiptError _error(String code, {List<ApiErrorDetail> details = const []}) =>
    ReceiptError(
      code: code,
      message: 'Explicación ficticia del servidor.',
      details: details,
    );

ReceiptLookupFailed _lookupFailed(ReceiptLookupProblem problem) =>
    ReceiptLookupFailed(
      problem: problem,
      message: _message,
      supportReference: 'referencia-ficticia',
    );

String _entry([String accountId = _accountA, String ranchId = _ranch1]) =>
    affiliationIntentEntry(accountId, ranchId);

/// Servicio que delega en [inner] y permite observar o hacer fallar `send`.
final class _ObservedService implements AffiliationService {
  _ObservedService(this.inner);

  final FakeAffiliationService inner;

  /// Se llama justo cuando sale el envío, antes de delegarlo.
  void Function()? onSend;

  /// `send` lanza, como no debería hacerlo.
  bool sendThrows = false;

  int sends = 0;

  @override
  Future<AffiliationListResult> listAffiliations(
    String ranchId, {
    int page = 1,
    int pageSize = 25,
  }) => inner.listAffiliations(ranchId, page: page, pageSize: pageSize);

  @override
  Future<AssociationListResult> listAssociations({
    String? name,
    int page = 1,
    int pageSize = 25,
  }) => inner.listAssociations(name: name, page: page, pageSize: pageSize);

  @override
  Future<AffiliationWriteResult> send(
    String ranchId,
    AffiliationWriteDraft draft, {
    required String operationId,
  }) async {
    sends++;
    onSend?.call();
    if (sendThrows) {
      throw Exception('fallo ficticio del envío');
    }
    return inner.send(ranchId, draft, operationId: operationId);
  }

  @override
  Future<ReceiptLookupResult> lookupOperation(String operationId) =>
      inner.lookupOperation(operationId);
}

void main() {
  late MemoryPendingIntentStore phone;
  final opened = <PendingAffiliationWrites>[];

  /// Arranca un «proceso» nuevo sobre el mismo teléfono.
  PendingAffiliationWrites startProcess() {
    final writes = PendingAffiliationWrites(
      store: phone,
      now: () => _firstSent,
    );
    opened.add(writes);
    return writes;
  }

  /// Termina un «proceso»: su memoria se pierde.
  void stopProcess(PendingAffiliationWrites writes) {
    opened.remove(writes);
    writes.dispose();
  }

  /// Proceso nuevo con lo guardado de (cuenta A, rancho 1) ya leído.
  Future<PendingAffiliationWrites> readyProcess() async {
    final writes = startProcess();
    await writes.restore(_accountA, _ranch1);
    return writes;
  }

  Map<String, Object?> storedOf([
    String accountId = _accountA,
    String ranchId = _ranch1,
  ]) =>
      jsonDecode(phone.entries[_entry(accountId, ranchId)]!)
          as Map<String, Object?>;

  /// Primer envío con resultado desconocido: la escritura queda en duda.
  Future<PendingAffiliationWrite> sendInDoubt(
    PendingAffiliationWrites writes,
    FakeAffiliationService service, {
    AffiliationWriteDraft? draft,
  }) async {
    service.results.add(unknownAffiliationOutcome);
    final result = await writes.start(
      service,
      accountId: _accountA,
      ranchId: _ranch1,
      draft: draft ?? requestDraft(),
    );
    expect(result, same(unknownAffiliationOutcome));
    final pending = writes.pendingFor(_accountA, _ranch1)!;
    expect(pending.inDoubt, isTrue);
    return pending;
  }

  setUp(() => phone = MemoryPendingIntentStore());
  tearDown(() {
    for (final writes in opened) {
      writes.dispose();
    }
    opened.clear();
  });

  group('Primer envío', () {
    test('genera un operation_id UUID v4, lo registra y lo guarda en duda '
        'antes de que salga el envío', () async {
      final inner = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final waiting = inner.pendingSend!;
      final service = _ObservedService(inner);
      String? storedWhenSent;
      service.onSend = () => storedWhenSent = phone.entries[_entry()];
      final writes = await readyProcess();
      final draft = requestDraft(optionalSections: [SharedSection.health]);

      final sending = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: draft,
      );

      // Registrada en memoria antes de enviar.
      final pending = writes.pendingFor(_accountA, _ranch1)!;
      expect(writes.inFlightFor(_accountA, _ranch1), isNotNull);
      expect(pending.operationId, matches(_uuidV4));
      expect(identical(pending.draft, draft), isTrue);
      expect(pending.firstSentAt, _firstSent);
      expect(pending.inDoubt, isFalse);
      expect(service.sends, 0);

      await pumpEventQueue();

      // Cuando salió el envío, el teléfono ya la tenía guardada en duda.
      expect(service.sends, 1);
      expect(storedWhenSent, isNotNull);
      final stored = jsonDecode(storedWhenSent!) as Map<String, Object?>;
      expect(stored, {
        'v': 1,
        'account_id': _accountA,
        'ranch_id': _ranch1,
        'operation_id': pending.operationId,
        'first_sent_at': '2026-11-27T16:00:00.000Z',
        'in_doubt': true,
        'draft': draft.toStorage(),
      });
      expect(inner.calls.single.operationId, pending.operationId);
      expect(inner.calls.single.ranchId, _ranch1);
      expect(identical(inner.calls.single.draft, draft), isTrue);
      // Sigue en curso mientras el envío no responde.
      expect(writes.pendingFor(_accountA, _ranch1), isNotNull);
      expect(writes.inFlightFor(_accountA, _ranch1), isNotNull);

      waiting.complete(FakeAffiliationService.doneFor(draft));
      final result = await sending;

      expect(
        (result as AffiliationWriteDone).outcome,
        AffiliationWriteOutcome.requestRegistered,
      );
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('cada escritura nueva recibe un operation_id distinto', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final ids = <String>{};
      for (var i = 0; i < 3; i++) {
        await writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        );
        ids.add(service.calls.last.operationId);
      }
      expect(ids, hasLength(3));
      expect(ids, everyElement(matches(_uuidV4)));
    });

    for (final (label, response) in <(String, AffiliationWriteResult)>[
      (
        '201 de una solicitud',
        const AffiliationWriteDone(
          outcome: AffiliationWriteOutcome.requestRegistered,
        ),
      ),
      (
        '400 VALIDATION_ERROR',
        const AffiliationWriteRejected(
          fieldMessages: {AffiliationField.association: 'Dato ficticio.'},
        ),
      ),
      (
        '409 IDEMPOTENCY_CONFLICT',
        _conflict(AffiliationConflictKind.idempotency),
      ),
      (
        '409 STATE_CONFLICT sin acuse',
        _conflict(AffiliationConflictKind.state),
      ),
      (
        '409 VERSION_CONFLICT sin acuse',
        _conflict(AffiliationConflictKind.version),
      ),
      (
        '409 STATE_CONFLICT con acuse',
        _conflict(AffiliationConflictKind.state, durable: true),
      ),
      ('403 en el primer envío', _forbidden),
    ]) {
      test('un resultado final ($label) termina la escritura y retira lo '
          'guardado', () async {
        final service = FakeAffiliationService()..results.add(response);
        final writes = await readyProcess();

        final result = await writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        );

        expect(result, same(response));
        expect(service.calls, hasLength(1));
        expect(service.lookups, isEmpty);
        expect(writes.pendingFor(_accountA, _ranch1), isNull);
        expect(writes.inFlightFor(_accountA, _ranch1), isNull);
        expect(phone.entries, isEmpty);

        final after = startProcess();
        await after.restore(_accountA, _ranch1);
        expect(after.pendingFor(_accountA, _ranch1), isNull);
      });
    }

    test('401 o 429: se conserva sin duda y lo guardado lo dice', () async {
      final service = FakeAffiliationService()..results.add(_rateLimited);
      final writes = await readyProcess();

      final result = await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      expect(result, same(_rateLimited));
      final kept = writes.pendingFor(_accountA, _ranch1)!;
      expect(kept.inDoubt, isFalse);
      expect(kept.operationId, service.calls.single.operationId);
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      // Primero «en duda» antes de enviar; después, sin duda.
      expect(phone.writes, hasLength(2));
      expect(storedOf()['in_doubt'], isFalse);
      expect(storedOf()['operation_id'], kept.operationId);
    });

    test('resultado desconocido: se conserva en duda', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();

      final pending = await sendInDoubt(writes, service);

      expect(pending.operationId, service.calls.single.operationId);
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      expect(storedOf()['in_doubt'], isTrue);
      expect(storedOf()['operation_id'], pending.operationId);
      // Quedó en duda en este proceso: la retoma la persona.
      expect(writes.awaitsReturnCheck(_accountA, _ranch1), isFalse);
    });

    test('si no se puede guardar en el teléfono, no se envía nada', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      phone.failWrites = true;

      final result = await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      expect(
        (result as AffiliationWriteFailed).kind,
        AffiliationFailureKind.notSent,
      );
      expect(service.calls, isEmpty);
      expect(service.order, isEmpty);
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('no se puede empezar otra escritura con una sin resultado', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      await sendInDoubt(writes, service);

      expect(
        () => writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: withdrawalDraft(),
        ),
        throwsStateError,
      );
      expect(service.calls, hasLength(1));
    });

    test('no se puede empezar otra escritura con un envío en curso', () async {
      final service = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;
      final writes = await readyProcess();
      final sending = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      expect(
        () => writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        ),
        throwsStateError,
      );

      await pumpEventQueue();
      expect(service.calls, hasLength(1));
      waiting.complete(FakeAffiliationService.doneFor(requestDraft()));
      await sending;
    });

    test('sin haber leído lo guardado no se puede empezar', () {
      final service = FakeAffiliationService();
      final writes = startProcess();

      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.loading,
      );
      expect(
        () => writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        ),
        throwsStateError,
      );
      expect(service.calls, isEmpty);
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
    });

    test('con la lectura fallida no se puede empezar', () async {
      final service = FakeAffiliationService();
      phone.failReads = true;
      final writes = await readyProcess();

      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.failed,
      );
      expect(
        () => writes.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        ),
        throwsStateError,
      );
      expect(service.calls, isEmpty);
    });

    test('si el servicio lanza al enviar, el resultado es desconocido y la '
        'escritura queda en duda', () async {
      final service = _ObservedService(FakeAffiliationService())
        ..sendThrows = true;
      final writes = await readyProcess();

      final result = await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      expect(
        (result as AffiliationWriteFailed).kind,
        AffiliationFailureKind.outcomeUnknown,
      );
      expect(service.sends, 1);
      expect(writes.pendingFor(_accountA, _ranch1)!.inDoubt, isTrue);
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      expect(storedOf()['in_doubt'], isTrue);
    });

    test('notifica al empezar y al terminar el envío', () async {
      final service = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;
      final writes = await readyProcess();
      var notifications = 0;
      writes.addListener(() => notifications++);

      final sending = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );
      expect(notifications, 1);

      await pumpEventQueue();
      expect(notifications, 1);
      waiting.complete(FakeAffiliationService.doneFor(requestDraft()));
      await sending;
      expect(notifications, 2);
    });
  });

  group('Retomar una escritura en duda', () {
    test('sin acuse (404) reenvía la misma operación con el mismo '
        'contenido', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(result, isA<AffiliationWriteDone>());
      expect(service.order, ['send', 'lookup', 'send']);
      expect(service.lookups, [pending.operationId]);
      expect(service.calls[0].operationId, pending.operationId);
      expect(service.calls[1].operationId, pending.operationId);
      expect(identical(service.calls[1].draft, service.calls[0].draft), isTrue);
      expect(identical(service.calls[1].draft, pending.draft), isTrue);
      expect(service.calls[1].ranchId, _ranch1);
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    for (final status in [
      ApiReceiptStatus.confirmed,
      ApiReceiptStatus.evidencePending,
    ]) {
      for (final (label, draft, outcome)
          in <(String, AffiliationWriteDraft, AffiliationWriteOutcome)>[
            (
              'solicitud de afiliación',
              requestDraft(),
              AffiliationWriteOutcome.requestRegistered,
            ),
            (
              'solicitud de baja',
              withdrawalDraft(),
              AffiliationWriteOutcome.withdrawalEffective,
            ),
          ]) {
        test('acuse ${status.code} de una $label: se aplica sin '
            'reenviar', () async {
          final service = FakeAffiliationService();
          final writes = await readyProcess();
          final pending = await sendInDoubt(writes, service, draft: draft);
          service.receipts.add(_receipt(pending.operationId, status));

          final result = await writes.retry(
            service,
            accountId: _accountA,
            ranchId: _ranch1,
          );

          expect((result as AffiliationWriteDone).outcome, outcome);
          expect(service.calls, hasLength(1));
          expect(service.order, ['send', 'lookup']);
          expect(service.lookups, [pending.operationId]);
          expect(writes.pendingFor(_accountA, _ranch1), isNull);
          expect(phone.entries, isEmpty);
        });
      }
    }

    for (final (label, draft, outcome)
        in <(String, AffiliationWriteDraft, AffiliationWriteOutcome)>[
          (
            'solicitud de baja',
            withdrawalDraft(),
            AffiliationWriteOutcome.withdrawalRegistered,
          ),
          (
            'solicitud de afiliación',
            requestDraft(),
            AffiliationWriteOutcome.requestRegistered,
          ),
        ]) {
      test('acuse UNDER_REVIEW de una $label: termina la escritura sin '
          'reenviar', () async {
        final service = FakeAffiliationService();
        final writes = await readyProcess();
        final pending = await sendInDoubt(writes, service, draft: draft);
        service.receipts.add(
          _receipt(pending.operationId, ApiReceiptStatus.underReview),
        );

        final result = await writes.retry(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
        );

        expect((result as AffiliationWriteDone).outcome, outcome);
        expect(service.calls, hasLength(1));
        expect(writes.pendingFor(_accountA, _ranch1), isNull);
        expect(phone.entries, isEmpty);
      });
    }

    test('acuse REJECTED por VALIDATION_ERROR: rechazo por campo', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(
        writes,
        service,
        draft: withdrawalDraft(),
      );
      service.receipts.add(
        _receipt(
          pending.operationId,
          ApiReceiptStatus.rejected,
          error: _error(
            'VALIDATION_ERROR',
            details: const [
              ApiErrorDetail(
                field: 'motivo',
                code: 'INVALID_VALUE',
                message: 'Motivo ficticio no admitido.',
              ),
            ],
          ),
        ),
      );

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      final rejected = result as AffiliationWriteRejected;
      expect(rejected.fieldMessages, {
        AffiliationField.reason: 'Motivo ficticio no admitido.',
      });
      expect(rejected.generalMessages, isEmpty);
      expect(service.calls, hasLength(1));
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('acuse REJECTED por otra regla: rechazo conocido', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.receipts.add(
        _receipt(
          pending.operationId,
          ApiReceiptStatus.rejected,
          error: _error('PERMISSION_DENIED'),
        ),
      );

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      final failed = result as AffiliationWriteFailed;
      expect(failed.kind, AffiliationFailureKind.knownRejection);
      expect(
        failed.message.title,
        describeErrorCode('PERMISSION_DENIED').title,
      );
      expect(service.calls, hasLength(1));
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('acuse REJECTED sin error: rechazo conocido', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.receipts.add(
        _receipt(pending.operationId, ApiReceiptStatus.rejected),
      );

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(
        (result as AffiliationWriteFailed).kind,
        AffiliationFailureKind.knownRejection,
      );
      expect(service.calls, hasLength(1));
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    for (final (code, kind) in <(String?, AffiliationConflictKind)>[
      ('STATE_CONFLICT', AffiliationConflictKind.state),
      ('VERSION_CONFLICT', AffiliationConflictKind.version),
      ('IDEMPOTENCY_CONFLICT', AffiliationConflictKind.idempotency),
      (null, AffiliationConflictKind.state),
    ]) {
      test('acuse CONFLICT (${code ?? 'sin error'}): conflicto durable sin '
          'reenviar', () async {
        final service = FakeAffiliationService();
        final writes = await readyProcess();
        final draft = withdrawalDraft();
        final pending = await sendInDoubt(writes, service, draft: draft);
        service.receipts.add(
          _receipt(
            pending.operationId,
            ApiReceiptStatus.conflict,
            error: code == null ? null : _error(code),
          ),
        );

        final result = await writes.retry(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
        );

        final conflict = result as AffiliationWriteConflict;
        expect(conflict.kind, kind);
        expect(conflict.durable, isTrue);
        expect(conflict.message.title, conflictMessage(kind, draft).title);
        expect(service.calls, hasLength(1));
        expect(writes.pendingFor(_accountA, _ranch1), isNull);
        expect(phone.entries, isEmpty);
      });
    }

    for (final problem in ReceiptLookupProblem.values) {
      test('si la consulta falla (${problem.name}), no envía nada y la '
          'conserva en duda', () async {
        final service = FakeAffiliationService();
        final writes = await readyProcess();
        final pending = await sendInDoubt(writes, service);
        final stored = phone.entries[_entry()];
        service.receipts.add(_lookupFailed(problem));

        final result = await writes.retry(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
        );

        final failed = result as AffiliationWriteFailed;
        expect(failed.kind, AffiliationFailureKind.resultUnavailable);
        expect(failed.supportReference, 'referencia-ficticia');
        expect(service.order, ['send', 'lookup']);
        expect(service.calls, hasLength(1));
        final kept = writes.pendingFor(_accountA, _ranch1)!;
        expect(kept.operationId, pending.operationId);
        expect(identical(kept.draft, pending.draft), isTrue);
        expect(kept.inDoubt, isTrue);
        expect(writes.inFlightFor(_accountA, _ranch1), isNull);
        expect(phone.entries[_entry()], stored);

        // Cuando la consulta vuelve a funcionar, el acuse se aplica.
        service.receipts.add(
          _receipt(pending.operationId, ApiReceiptStatus.confirmed),
        );
        expect(
          await writes.retry(service, accountId: _accountA, ranchId: _ranch1),
          isA<AffiliationWriteDone>(),
        );
        expect(service.calls, hasLength(1));
        expect(writes.pendingFor(_accountA, _ranch1), isNull);
      });
    }

    test('si la consulta lanza, tampoco envía nada', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.lookupThrows = true;

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(
        (result as AffiliationWriteFailed).kind,
        AffiliationFailureKind.resultUnavailable,
      );
      expect(service.order, ['send', 'lookup']);
      expect(service.calls, hasLength(1));
      final kept = writes.pendingFor(_accountA, _ranch1)!;
      expect(kept.operationId, pending.operationId);
      expect(kept.inDoubt, isTrue);
      expect(phone.entries, hasLength(1));
    });

    test('sin acuse y el reenvío recibe 403: la conserva en duda', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.results.add(_forbidden);

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(result, same(_forbidden));
      final kept = writes.pendingFor(_accountA, _ranch1)!;
      expect(kept.operationId, pending.operationId);
      expect(kept.inDoubt, isTrue);
      expect(storedOf()['in_doubt'], isTrue);

      // El primer envío sí había llegado: la consulta siguiente lo dice.
      service.receipts.add(
        _receipt(pending.operationId, ApiReceiptStatus.confirmed),
      );
      expect(
        await writes.retry(service, accountId: _accountA, ranchId: _ranch1),
        isA<AffiliationWriteDone>(),
      );
      expect(service.order, ['send', 'lookup', 'send', 'lookup']);
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
    });

    for (final kind in [
      AffiliationConflictKind.state,
      AffiliationConflictKind.version,
    ]) {
      test('sin acuse y el reenvío recibe un conflicto ${kind.name} sin '
          'acuse: la conserva en duda', () async {
        final service = FakeAffiliationService();
        final writes = await readyProcess();
        final pending = await sendInDoubt(writes, service);
        final response = _conflict(kind);
        service.results.add(response);

        final result = await writes.retry(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
        );

        expect(result, same(response));
        final kept = writes.pendingFor(_accountA, _ranch1)!;
        expect(kept.operationId, pending.operationId);
        expect(kept.inDoubt, isTrue);
        expect(phone.entries, hasLength(1));
      });
    }

    test('sin acuse y el reenvío recibe un conflicto con acuse: '
        'termina', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      await sendInDoubt(writes, service);
      final response = _conflict(AffiliationConflictKind.state, durable: true);
      service.results.add(response);

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(result, same(response));
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('sin acuse y el reenvío vuelve a quedar sin resultado: la '
        'conserva en duda', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.results.add(unknownAffiliationOutcome);

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(result, same(unknownAffiliationOutcome));
      final kept = writes.pendingFor(_accountA, _ranch1)!;
      expect(kept.operationId, pending.operationId);
      expect(kept.inDoubt, isTrue);
      expect(storedOf()['in_doubt'], isTrue);
      expect(service.order, ['send', 'lookup', 'send']);
    });

    test('sin acuse y el teléfono no puede guardar: no reenvía', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      phone.failWrites = true;

      final result = await writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(
        (result as AffiliationWriteFailed).kind,
        AffiliationFailureKind.notSent,
      );
      expect(service.order, ['send', 'lookup']);
      final kept = writes.pendingFor(_accountA, _ranch1)!;
      expect(kept.operationId, pending.operationId);
      expect(kept.inDoubt, isTrue);
    });

    test('nunca en duda (429): reenvía sin consultar el acuse, con la misma '
        'operación', () async {
      final service = FakeAffiliationService()..results.add(_rateLimited);
      final writes = await readyProcess();
      await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );
      final pending = writes.pendingFor(_accountA, _ranch1)!;
      expect(pending.inDoubt, isFalse);
      service.pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;

      final retrying = writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );
      await pumpEventQueue();
      // Con el reenvío en vuelo, lo guardado vuelve a decir «en duda».
      expect(storedOf()['in_doubt'], isTrue);
      waiting.complete(FakeAffiliationService.doneFor(pending.draft));

      expect(await retrying, isA<AffiliationWriteDone>());
      expect(service.order, ['send', 'send']);
      expect(service.lookups, isEmpty);
      expect(service.calls[1].operationId, pending.operationId);
      expect(identical(service.calls[1].draft, pending.draft), isTrue);
      expect(writes.pendingFor(_accountA, _ranch1), isNull);
      expect(phone.entries, isEmpty);
    });

    test('nunca en duda y el reenvío queda sin resultado: pasa a en '
        'duda', () async {
      final service = FakeAffiliationService()
        ..results.addAll([_rateLimited, unknownAffiliationOutcome]);
      final writes = await readyProcess();
      await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      await writes.retry(service, accountId: _accountA, ranchId: _ranch1);

      expect(writes.pendingFor(_accountA, _ranch1)!.inDoubt, isTrue);
      expect(storedOf()['in_doubt'], isTrue);
    });

    test('sin escritura pendiente, retry lanza StateError', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();

      expect(
        () => writes.retry(service, accountId: _accountA, ranchId: _ranch1),
        throwsStateError,
      );
      expect(service.order, isEmpty);
    });

    test('con un envío en curso, retry lanza StateError', () async {
      final service = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;
      final writes = await readyProcess();
      final sending = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );

      expect(
        () => writes.retry(service, accountId: _accountA, ranchId: _ranch1),
        throwsStateError,
      );

      waiting.complete(unknownAffiliationOutcome);
      await sending;
      expect(service.calls, hasLength(1));
    });

    test('con una consulta en curso, retry lanza StateError', () async {
      final service = FakeAffiliationService();
      final writes = await readyProcess();
      final pending = await sendInDoubt(writes, service);
      service.pendingLookup = Completer<ReceiptLookupResult>();
      final waiting = service.pendingLookup!;

      final retrying = writes.retry(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );
      expect(writes.inFlightFor(_accountA, _ranch1), isNotNull);
      expect(
        () => writes.retry(service, accountId: _accountA, ranchId: _ranch1),
        throwsStateError,
      );

      waiting.complete(
        _receipt(pending.operationId, ApiReceiptStatus.confirmed),
      );
      expect(await retrying, isA<AffiliationWriteDone>());
      expect(service.lookups, hasLength(1));
      expect(service.calls, hasLength(1));
    });
  });

  group('Persistencia y reinicio', () {
    test('tras un resultado desconocido, otro proceso recupera la misma '
        'operación en duda', () async {
      final service = FakeAffiliationService();
      final before = await readyProcess();
      final draft = withdrawalDraft();
      final sent = await sendInDoubt(before, service, draft: draft);
      stopProcess(before);

      final after = startProcess();
      expect(after.pendingFor(_accountA, _ranch1), isNull);
      expect(
        after.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.loading,
      );
      expect(after.awaitsReturnCheck(_accountA, _ranch1), isFalse);
      await after.restore(_accountA, _ranch1);

      expect(
        after.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.ready,
      );
      final restored = after.pendingFor(_accountA, _ranch1)!;
      expect(restored.operationId, sent.operationId);
      expect(restored.draft, isA<WithdrawalDraft>());
      expect(restored.draft.toStorage(), draft.toStorage());
      expect(restored.firstSentAt, _firstSent);
      expect(restored.inDoubt, isTrue);
      expect(after.awaitsReturnCheck(_accountA, _ranch1), isTrue);
      // No puede empezar otra escritura: solo retomar esta.
      expect(
        () => after.start(
          service,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        ),
        throwsStateError,
      );

      // Al retomarla se consulta el acuse y, sin acuse, se reenvía la misma.
      expect(
        await after.retry(service, accountId: _accountA, ranchId: _ranch1),
        isA<AffiliationWriteDone>(),
      );
      expect(service.order, ['send', 'lookup', 'send']);
      expect(service.calls[1].operationId, sent.operationId);
      expect(service.calls[1].draft.toStorage(), draft.toStorage());
      expect(phone.entries, isEmpty);
    });

    test('respuesta perdida y reinicio: al volver, el acuse UNDER_REVIEW de '
        'la baja la termina sin ningún envío', () async {
      final firstService = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final before = await readyProcess();

      // El envío sale y el proceso termina sin respuesta.
      unawaited(
        before.start(
          firstService,
          accountId: _accountA,
          ranchId: _ranch1,
          draft: withdrawalDraft(),
        ),
      );
      await pumpEventQueue();
      expect(firstService.calls, hasLength(1));
      final sent = before.pendingFor(_accountA, _ranch1)!;
      stopProcess(before);

      // Proceso nuevo: solo queda lo guardado en el teléfono.
      final service = FakeAffiliationService();
      final after = await readyProcess();
      final restored = after.pendingFor(_accountA, _ranch1)!;
      expect(restored.operationId, sent.operationId);
      expect(restored.inDoubt, isTrue);
      expect(after.awaitsReturnCheck(_accountA, _ranch1), isTrue);
      service.receipts.add(
        _receipt(sent.operationId, ApiReceiptStatus.underReview),
      );

      final done = await after.checkOnReturn(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
      );

      expect(done!.outcome, AffiliationWriteOutcome.withdrawalRegistered);
      expect(service.calls, isEmpty);
      expect(service.order, ['lookup']);
      expect(service.lookups, [sent.operationId]);
      expect(after.pendingFor(_accountA, _ranch1), isNull);
      expect(after.awaitsReturnCheck(_accountA, _ranch1), isFalse);
      expect(phone.entries, isEmpty);
    });

    group('checkOnReturn solo consulta', () {
      /// Escritura en duda guardada y proceso nuevo con lo guardado leído.
      Future<(PendingAffiliationWrites, PendingAffiliationWrite)> comeBack(
        FakeAffiliationService service,
      ) async {
        final before = await readyProcess();
        final sent = await sendInDoubt(before, service);
        stopProcess(before);
        final after = await readyProcess();
        expect(after.awaitsReturnCheck(_accountA, _ranch1), isTrue);
        return (after, sent);
      }

      for (final (label, prepare)
          in <(String, void Function(FakeAffiliationService, String))>[
            ('sin acuse (404)', (service, operationId) {}),
            (
              'acuse rechazado',
              (service, operationId) => service.receipts.add(
                _receipt(
                  operationId,
                  ApiReceiptStatus.rejected,
                  error: _error('PERMISSION_DENIED'),
                ),
              ),
            ),
            (
              'acuse en conflicto',
              (service, operationId) => service.receipts.add(
                _receipt(
                  operationId,
                  ApiReceiptStatus.conflict,
                  error: _error('STATE_CONFLICT'),
                ),
              ),
            ),
            (
              'consulta fallida',
              (service, operationId) => service.receipts.add(
                _lookupFailed(ReceiptLookupProblem.unavailable),
              ),
            ),
            (
              'consulta que lanza',
              (service, operationId) => service.lookupThrows = true,
            ),
          ]) {
        test('$label: devuelve null, no envía nada y sigue en duda', () async {
          final service = FakeAffiliationService();
          final (after, sent) = await comeBack(service);
          prepare(service, sent.operationId);
          final stored = phone.entries[_entry()];

          final result = await after.checkOnReturn(
            service,
            accountId: _accountA,
            ranchId: _ranch1,
          );

          expect(result, isNull);
          expect(service.order, ['send', 'lookup']);
          expect(service.calls, hasLength(1));
          final kept = after.pendingFor(_accountA, _ranch1)!;
          expect(kept.operationId, sent.operationId);
          expect(kept.inDoubt, isTrue);
          expect(after.inFlightFor(_accountA, _ranch1), isNull);
          expect(phone.entries[_entry()], stored);
          // Una sola vez por proceso; después la retoma la persona.
          expect(after.awaitsReturnCheck(_accountA, _ranch1), isFalse);
          expect(
            await after.checkOnReturn(
              service,
              accountId: _accountA,
              ranchId: _ranch1,
            ),
            isNull,
          );
          expect(service.lookups, hasLength(1));
        });
      }

      test('una escritura que quedó en duda en este mismo proceso no se '
          'consulta sola', () async {
        final service = FakeAffiliationService();
        final writes = await readyProcess();
        await sendInDoubt(writes, service);

        expect(writes.awaitsReturnCheck(_accountA, _ranch1), isFalse);
        expect(
          await writes.checkOnReturn(
            service,
            accountId: _accountA,
            ranchId: _ranch1,
          ),
          isNull,
        );
        expect(service.lookups, isEmpty);
      });

      test(
        'una escritura no procesada (429) no se consulta al volver',
        () async {
          final service = FakeAffiliationService()..results.add(_rateLimited);
          final before = await readyProcess();
          await before.start(
            service,
            accountId: _accountA,
            ranchId: _ranch1,
            draft: requestDraft(),
          );
          stopProcess(before);
          final after = await readyProcess();

          expect(after.pendingFor(_accountA, _ranch1)!.inDoubt, isFalse);
          expect(after.awaitsReturnCheck(_accountA, _ranch1), isFalse);
          expect(
            await after.checkOnReturn(
              service,
              accountId: _accountA,
              ranchId: _ranch1,
            ),
            isNull,
          );
          expect(service.lookups, isEmpty);
          expect(service.calls, hasLength(1));
        },
      );

      test('retomar con retry cancela la consulta automática', () async {
        final service = FakeAffiliationService();
        final (after, sent) = await comeBack(service);
        service.receipts.add(
          _receipt(sent.operationId, ApiReceiptStatus.confirmed),
        );

        await after.retry(service, accountId: _accountA, ranchId: _ranch1);

        expect(after.awaitsReturnCheck(_accountA, _ranch1), isFalse);
        expect(service.lookups, hasLength(1));
      });
    });

    test('estado de la lectura: loading, ready; con fallo, failed y luego '
        'ready', () async {
      final writes = startProcess();
      var notifications = 0;
      writes.addListener(() => notifications++);
      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.loading,
      );

      phone.failReads = true;
      await writes.restore(_accountA, _ranch1);
      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.failed,
      );
      expect(notifications, 1);

      phone.failReads = false;
      await writes.restore(_accountA, _ranch1);
      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.ready,
      );
      expect(
        await writes.start(
          FakeAffiliationService(),
          accountId: _accountA,
          ranchId: _ranch1,
          draft: requestDraft(),
        ),
        isA<AffiliationWriteDone>(),
      );
    });

    test('un segundo restore ya listo no vuelve a leer', () async {
      final writes = await readyProcess();
      phone.failReads = true;
      await writes.restore(_accountA, _ranch1);
      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.ready,
      );
    });

    group('una entrada ilegible no se borra ni se ignora', () {
      Map<String, Object?> valid() => {
        'v': 1,
        'account_id': _accountA,
        'ranch_id': _ranch1,
        'operation_id': '0e000000-0000-4000-8000-000000000001',
        'first_sent_at': '2026-11-27T16:00:00.000Z',
        'in_doubt': true,
        'draft': withdrawalDraft().toStorage(),
      };

      test('control: la forma válida sí se recupera', () async {
        phone.entries[_entry()] = jsonEncode(valid());
        final writes = await readyProcess();

        expect(
          writes.restoreStateFor(_accountA, _ranch1),
          AffiliationRestoreState.ready,
        );
        final restored = writes.pendingFor(_accountA, _ranch1)!;
        expect(restored.operationId, '0e000000-0000-4000-8000-000000000001');
        expect(restored.draft.toStorage(), withdrawalDraft().toStorage());
        expect(restored.inDoubt, isTrue);
      });

      for (final (label, text) in <(String, String)>[
        ('JSON inválido', '{no es json'),
        ('otra versión', jsonEncode({...valid(), 'v': 2})),
        ('otra cuenta', jsonEncode({...valid(), 'account_id': _accountB})),
        ('otro rancho', jsonEncode({...valid(), 'ranch_id': _ranch2})),
        (
          'borrador inválido',
          jsonEncode({
            ...valid(),
            'draft': {'type': 'desconocido'},
          }),
        ),
        (
          'operation_id sin forma de UUID',
          jsonEncode({...valid(), 'operation_id': 'no-es-uuid'}),
        ),
        (
          'in_doubt que no es booleano',
          jsonEncode({...valid(), 'in_doubt': 1}),
        ),
        ('no es un objeto', jsonEncode([1, 2, 3])),
      ]) {
        test(label, () async {
          final service = FakeAffiliationService();
          phone.entries[_entry()] = text;
          final writes = await readyProcess();

          expect(
            writes.restoreStateFor(_accountA, _ranch1),
            AffiliationRestoreState.failed,
          );
          expect(writes.pendingFor(_accountA, _ranch1), isNull);
          expect(phone.entries[_entry()], text);
          expect(
            () => writes.start(
              service,
              accountId: _accountA,
              ranchId: _ranch1,
              draft: requestDraft(),
            ),
            throwsStateError,
          );
          expect(service.calls, isEmpty);
        });
      }
    });

    test('sin almacén todo está listo desde el inicio', () async {
      final writes = PendingAffiliationWrites();
      addTearDown(writes.dispose);
      expect(
        writes.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.ready,
      );

      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );
      expect(writes.pendingFor(_accountA, _ranch1)!.inDoubt, isTrue);
      expect(
        await writes.retry(service, accountId: _accountA, ranchId: _ranch1),
        isA<AffiliationWriteDone>(),
      );
      expect(service.order, ['send', 'lookup', 'send']);
    });

    test('tras dispose no notifica ni toca lo guardado al terminar un envío '
        'en vuelo', () async {
      final service = FakeAffiliationService()
        ..pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;
      final writes = startProcess();
      await writes.restore(_accountA, _ranch1);
      final sending = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch1,
        draft: requestDraft(),
      );
      await pumpEventQueue();
      final stored = phone.entries[_entry()];
      expect(stored, isNotNull);
      var notifications = 0;
      writes.addListener(() => notifications++);
      stopProcess(writes);

      waiting.complete(FakeAffiliationService.doneFor(requestDraft()));
      await sending;

      expect(notifications, 0);
      expect(phone.entries[_entry()], stored);
      expect(storedOf()['in_doubt'], isTrue);
    });
  });

  group('Aislamiento por cuenta y rancho', () {
    test('la escritura de una cuenta y rancho no aparece en otro ámbito y '
        'se admiten escrituras simultáneas', () async {
      final service = FakeAffiliationService();
      final writes = startProcess();
      for (final (account, ranch) in [
        (_accountA, _ranch1),
        (_accountA, _ranch2),
        (_accountB, _ranch1),
      ]) {
        await writes.restore(account, ranch);
      }
      final pending = await sendInDoubt(writes, service);

      expect(writes.pendingFor(_accountA, _ranch2), isNull);
      expect(writes.pendingFor(_accountB, _ranch1), isNull);
      expect(writes.awaitsReturnCheck(_accountA, _ranch2), isFalse);

      service.pendingSend = Completer<AffiliationWriteResult>();
      final waiting = service.pendingSend!;
      final other = writes.start(
        service,
        accountId: _accountA,
        ranchId: _ranch2,
        draft: withdrawalDraft(),
      );
      expect(writes.inFlightFor(_accountA, _ranch1), isNull);
      expect(writes.inFlightFor(_accountA, _ranch2), isNotNull);
      final third = writes.start(
        service,
        accountId: _accountB,
        ranchId: _ranch1,
        draft: requestDraft(),
      );
      await pumpEventQueue();
      expect(service.calls, hasLength(3));
      expect(service.calls[1].ranchId, _ranch2);
      final ids = {for (final call in service.calls) call.operationId};
      expect(ids, hasLength(3));

      // La de la cuenta B ya terminó (su envío respondió de inmediato); se
      // guardó en su propia entrada antes de enviar.
      expect(phone.entries.keys, {_entry(), _entry(_accountA, _ranch2)});
      expect(storedOf(_accountA, _ranch2)['ranch_id'], _ranch2);
      expect(
        phone.writes.map((w) => jsonDecode(w) as Map<String, Object?>),
        contains(
          allOf(
            containsPair('account_id', _accountB),
            containsPair('ranch_id', _ranch1),
          ),
        ),
      );

      waiting.complete(FakeAffiliationService.doneFor(withdrawalDraft()));
      await other;
      await third;
      expect(writes.pendingFor(_accountA, _ranch2), isNull);
      expect(writes.pendingFor(_accountB, _ranch1), isNull);
      expect(
        writes.pendingFor(_accountA, _ranch1)!.operationId,
        pending.operationId,
      );
      expect(phone.entries.keys, {_entry()});
    });

    test('otro proceso solo recupera la escritura de su ámbito', () async {
      final service = FakeAffiliationService();
      final before = await readyProcess();
      final sent = await sendInDoubt(before, service);
      stopProcess(before);

      final after = startProcess();
      await after.restore(_accountA, _ranch2);
      await after.restore(_accountB, _ranch1);
      expect(after.pendingFor(_accountA, _ranch2), isNull);
      expect(after.pendingFor(_accountB, _ranch1), isNull);
      expect(
        after.restoreStateFor(_accountA, _ranch1),
        AffiliationRestoreState.loading,
      );
      await after.restore(_accountA, _ranch1);
      expect(
        after.pendingFor(_accountA, _ranch1)!.operationId,
        sent.operationId,
      );
    });

    test('una entrada copiada a la clave de otra cuenta o rancho no se '
        'acepta', () async {
      final service = FakeAffiliationService();
      final before = await readyProcess();
      await sendInDoubt(before, service);
      final text = phone.entries[_entry()]!;
      phone.entries[_entry(_accountB, _ranch1)] = text;
      phone.entries[_entry(_accountA, _ranch2)] = text;

      final writes = startProcess();
      for (final (account, ranch) in [
        (_accountB, _ranch1),
        (_accountA, _ranch2),
      ]) {
        await writes.restore(account, ranch);
        expect(writes.pendingFor(account, ranch), isNull);
        expect(
          writes.restoreStateFor(account, ranch),
          AffiliationRestoreState.failed,
        );
        expect(phone.entries[_entry(account, ranch)], text);
      }
    });

    test('affiliationIntentEntry: nombres distintos y estables que no '
        'revelan la cuenta ni el rancho', () {
      final a1 = affiliationIntentEntry(_accountA, _ranch1);
      final a2 = affiliationIntentEntry(_accountA, _ranch2);
      final b1 = affiliationIntentEntry(_accountB, _ranch1);

      expect({a1, a2, b1}, hasLength(3));
      expect(affiliationIntentEntry(_accountA, _ranch1), a1);
      for (final entry in [a1, a2, b1]) {
        expect(entry, startsWith('ovi_intent_affiliation_write_'));
        expect(entry, isNot(contains(_accountA)));
        expect(entry, isNot(contains(_accountB)));
        expect(entry, isNot(contains(_ranch1)));
        expect(entry, isNot(contains(_ranch2)));
        expect(entry, isNot(contains('cuenta')));
        expect(entry, isNot(contains('rancho')));
      }
      expect(
        affiliationIntentEntry('ab', 'c'),
        isNot(affiliationIntentEntry('a', 'bc')),
      );
    });

    test('affiliationIntentEntry lanza ArgumentError con cuenta o rancho '
        'vacíos', () {
      expect(() => affiliationIntentEntry('', _ranch1), throwsArgumentError);
      expect(() => affiliationIntentEntry(_accountA, ''), throwsArgumentError);
      expect(() => affiliationIntentEntry('', ''), throwsArgumentError);
    });
  });
}
