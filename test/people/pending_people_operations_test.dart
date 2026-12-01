// Acciones sobre personas cuyo resultado no se conoce (ADR-005,
// «Reintentos» y «Cola local»).
//
// Reglas que se demuestran:
// - «Tras respuesta perdida, timeout o 5xx, se consulta primero el acuse. Si
//   existe se aplica su estado; si no existe se reenvía la misma operación,
//   nunca una nueva. Si la consulta falla, se conserva la cola y se espera.»
// - «Al empezar el envío se congela el contenido: un reintento conserva
//   identificador y datos.»
// - Lo pendiente sobrevive a que el proceso termine.
//
// Un «reinicio del proceso» se modela con un `PendingPeopleOperations` nuevo
// sobre la misma `MemoryPendingIntentStore`: la memoria del anterior se
// pierde y lo único que queda es lo guardado en el teléfono.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/people/pending_people_operations.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import '../support/pending_intent_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';

const _ranchA = '0a1b2c3d-1111-4aaa-8aaa-000000000001';
const _ranchB = '0a1b2c3d-2222-4bbb-8bbb-000000000002';

const _op1 = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';
const _op2 = '5a6b7c8d-1e2f-4a3b-9c4d-5e6f7a8b9c0d';
const _op3 = '7c8d9e0f-2a3b-4c5d-ae6f-7a8b9c0d1e2f';
const _op4 = '9e0f1a2b-3c4d-4e5f-bf6a-7b8c9d0e1f2a';

const _invitationId = 'e4f5a6b7-8c9d-4e0f-8a1b-3c4d5e6f7a8b';
const _invitationId2 = 'e4f5a6b7-8c9d-4e0f-8a1b-3c4d5e6f7a8c';
const _memberId = 'f5a6b7c8-9d0e-4f1a-9b2c-4d5e6f7a8b9c';
const _userId = 'a6b7c8d9-0e1f-4a2b-8c3d-5e6f7a8b9c0d';

const _message = UserMessage(
  title: 'Título ficticio.',
  action: 'Acción ficticia.',
);

const _unknown = PeopleWriteFailed(
  message: _message,
  kind: PeopleFailureKind.outcomeUnknown,
);

PeopleWriteFailed _failure(PeopleFailureKind kind, {bool durable = false}) =>
    PeopleWriteFailed(message: _message, kind: kind, durable: durable);

const _rejected = PeopleWriteRejected(fieldMessages: {'telefono': 'Ficticio'});

String _entryOf(String accountId) => pendingIntentEntry(
  kind: PendingPeopleOperations.intentKind,
  accountId: accountId,
);

// --- Operaciones ficticias -------------------------------------------------

PeopleOperation _invite({
  String id = _op1,
  String ranchId = _ranchA,
  String phone = '+5200000000001',
}) => PeopleOperation.invite(
  operationId: id,
  ranchId: ranchId,
  ranchName: 'Rancho Ficticio Uno',
  phone: phone,
  profile: 'WORKER',
  permissions: const ['animals.view', 'weights.capture'],
);

RanchInvitation _invitation({String id = _invitationId}) => RanchInvitation(
  id: id,
  version: 3,
  profile: 'WORKER',
  permissions: const ['animals.view'],
  status: InvitationStatus.pending,
  expiresAt: DateTime.utc(2026, 12, 8, 18),
  phone: '+5200000000002',
  ranchId: _ranchA,
);

RanchMember _member() => RanchMember(
  id: _memberId,
  version: 2,
  userId: _userId,
  profile: 'WORKER',
  permissions: const ['animals.view'],
  status: MembershipStatus.active,
  validFrom: DateTime.utc(2026, 11, 1, 18),
);

PeopleOperation _cancel({
  String id = _op2,
  String ranchId = _ranchA,
  String invitationId = _invitationId,
}) => PeopleOperation.cancelInvitation(
  operationId: id,
  ranchId: ranchId,
  ranchName: 'Rancho Ficticio Uno',
  invitation: _invitation(id: invitationId),
  reason: 'Motivo ficticio de cancelación',
);

PeopleOperation _resend({String id = _op3}) => PeopleOperation.resendInvitation(
  operationId: id,
  ranchId: _ranchA,
  ranchName: 'Rancho Ficticio Uno',
  invitation: _invitation(),
);

PeopleOperation _changePermissions({String id = _op3}) =>
    PeopleOperation.changePermissions(
      operationId: id,
      ranchId: _ranchA,
      ranchName: 'Rancho Ficticio Uno',
      member: _member(),
      permissions: const ['animals.view', 'health.capture'],
      reason: 'Motivo ficticio de cambio',
    );

PeopleOperation _revoke({String id = _op4}) => PeopleOperation.revokeMember(
  operationId: id,
  ranchId: _ranchA,
  ranchName: 'Rancho Ficticio Uno',
  member: _member(),
  reason: 'Motivo ficticio de retiro',
);

PeopleOperation _accept({
  String id = _op3,
  String invitationId = _invitationId2,
}) => PeopleOperation.acceptInvitation(
  operationId: id,
  invitation: _invitation(id: invitationId),
);

PeopleOperation _reject({String id = _op4, String? reason}) =>
    PeopleOperation.rejectInvitation(
      operationId: id,
      invitation: _invitation(id: _invitationId2),
      reason: reason,
    );

// --- Acuses ficticios ------------------------------------------------------

ReceiptFound _receipt(
  String operationId,
  ApiReceiptStatus status, {
  ReceiptError? error,
}) => ReceiptFound(
  receipt: ApiReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 23, 16, 5),
    resourceId: null,
    resourceVersion: null,
  ),
  error: error,
);

ReceiptLookupFailed _lookupFailed(ReceiptLookupProblem problem) =>
    ReceiptLookupFailed(problem: problem, message: _message);

// --- Doble del servicio ----------------------------------------------------

/// Servicio de personas falso: registra el orden de las llamadas y las
/// operaciones enviadas; sus resultados se programan en cola.
final class _FakePeopleService implements PeopleService {
  /// `lookup` o `send`, en el orden en que se llamaron.
  final List<String> order = [];

  /// Operaciones enviadas, en orden.
  final List<PeopleOperation> sent = [];

  /// Identificadores consultados, en orden.
  final List<String> lookups = [];

  /// Resultados de `send`; vacío equivale a aplicado.
  final List<PeopleWriteResult> sendResults = [];

  /// Resultados de `lookupReceipt`; vacío equivale a acuse inexistente.
  final List<ReceiptLookupResult> lookupResults = [];

  /// Si hay alguno, el próximo `send` espera a que se complete.
  final List<Completer<PeopleWriteResult>> sendGates = [];

  /// Si hay alguno, la próxima consulta espera a que se complete.
  final List<Completer<ReceiptLookupResult>> lookupGates = [];

  Exception? sendError;
  Exception? lookupError;

  /// Se llama al recibir un `send`, antes de responder.
  void Function(PeopleOperation operation)? onSend;

  @override
  Future<PeopleWriteResult> send(PeopleOperation operation) async {
    order.add('send');
    sent.add(operation);
    onSend?.call(operation);
    if (sendGates.isNotEmpty) {
      return sendGates.removeAt(0).future;
    }
    final error = sendError;
    if (error != null) throw error;
    return sendResults.isEmpty
        ? const PeopleWriteApplied()
        : sendResults.removeAt(0);
  }

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) async {
    order.add('lookup');
    lookups.add(operationId);
    if (lookupGates.isNotEmpty) {
      return lookupGates.removeAt(0).future;
    }
    final error = lookupError;
    if (error != null) throw error;
    return lookupResults.isEmpty
        ? const ReceiptAbsent()
        : lookupResults.removeAt(0);
  }

  @override
  Future<PeopleListResult<RanchMember>> listMembers(
    String ranchId, {
    int page = 1,
  }) => throw UnimplementedError();

  @override
  Future<PeopleListResult<RanchInvitation>> listRanchInvitations(
    String ranchId, {
    int page = 1,
  }) => throw UnimplementedError();

  @override
  Future<PeopleListResult<RanchInvitation>> listOwnInvitations({
    int page = 1,
  }) => throw UnimplementedError();

  @override
  Future<PermissionProfilesResult> loadPermissionProfiles() =>
      throw UnimplementedError();

  @override
  Future<RanchDetailResult> loadRanch(String ranchId) =>
      throw UnimplementedError();
}

/// Lo guardado en el teléfono para [accountId], ya decodificado.
List<Map<String, Object?>> _storedOperations(
  MemoryPendingIntentStore store,
  String accountId,
) {
  final text = store.entries[_entryOf(accountId)];
  if (text == null) return const [];
  final json = jsonDecode(text) as Map<String, Object?>;
  return [
    for (final item in json['operations']! as List<Object?>)
      item! as Map<String, Object?>,
  ];
}

void main() {
  final firstSent = DateTime.utc(2026, 11, 23, 16);

  late MemoryPendingIntentStore store;
  final created = <PendingPeopleOperations>[];

  /// Instancia nueva (un «proceso») con la cuenta [accounts] ya leída.
  Future<PendingPeopleOperations> open({
    List<String> accounts = const [_accountA],
  }) async {
    final operations = PendingPeopleOperations(
      store: store,
      now: () => firstSent,
    );
    created.add(operations);
    for (final account in accounts) {
      await operations.restore(account);
      expect(operations.restoreStateFor(account), PeopleRestoreState.ready);
    }
    return operations;
  }

  /// Envía [operation] con resultado desconocido: queda en duda.
  Future<void> sendInDoubt(
    PendingPeopleOperations operations,
    _FakePeopleService service,
    PeopleOperation operation, {
    String accountId = _accountA,
  }) async {
    service.sendResults.add(_unknown);
    final result = await operations.submit(
      service,
      accountId: accountId,
      operation: operation,
    );
    expect(
      (result as PeopleWriteFailed).kind,
      PeopleFailureKind.outcomeUnknown,
    );
    expect(operations.pendingOn(accountId, operation.targetKey)!.inDoubt, true);
  }

  setUp(() {
    store = MemoryPendingIntentStore();
  });

  /// Termina el «proceso» [operations]: lo que no esté guardado se pierde.
  void end(PendingPeopleOperations operations) {
    created.remove(operations);
    operations.dispose();
  }

  tearDown(() {
    final pending = [...created];
    created.clear();
    pending.forEach(end);
  });

  group('Envío normal', () {
    test('guarda la intención en el teléfono, en duda, antes de llamar al '
        'servicio', () async {
      final operations = await open();
      final service = _FakePeopleService();
      final operation = _invite();
      List<Map<String, Object?>>? storedAtSend;
      service.onSend = (_) =>
          storedAtSend = _storedOperations(store, _accountA);

      final result = await operations.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );

      expect(result, isA<PeopleWriteApplied>());
      expect(storedAtSend, hasLength(1));
      expect(storedAtSend!.single['operation_id'], _op1);
      expect(storedAtSend!.single['in_doubt'], isTrue);
      expect(storedAtSend!.single['kind'], 'invite');
      expect(service.order, ['send']);
      expect(service.sent.single.toRequestBody(), operation.toRequestBody());
    });

    test('aplicado: no queda nada pendiente y la entrada del teléfono se '
        'borra', () async {
      final operations = await open();
      final service = _FakePeopleService();

      await operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );

      expect(operations.pendingFor(_accountA), isEmpty);
      expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
      expect(operations.canStart(_accountA, _invite().targetKey), isTrue);
    });

    test('durante el envío la cuenta está ocupada con ese destino y se avisa '
        'a los oyentes', () async {
      final operations = await open();
      final service = _FakePeopleService();
      final gate = Completer<PeopleWriteResult>();
      service.sendGates.add(gate);
      var notifications = 0;
      operations.addListener(() => notifications++);
      final operation = _cancel();

      final future = operations.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );

      expect(operations.isBusy(_accountA), isTrue);
      expect(operations.inFlightTarget(_accountA), operation.targetKey);
      expect(notifications, greaterThan(0));
      await pumpEventQueue();
      expect(service.order, ['send']);
      expect(operations.isBusy(_accountA), isTrue);
      final before = notifications;

      gate.complete(const PeopleWriteApplied());
      await future;

      expect(operations.isBusy(_accountA), isFalse);
      expect(operations.inFlightTarget(_accountA), isNull);
      expect(notifications, greaterThan(before));
    });

    test('aplicado con otra acción en duda de la cuenta: la entrada conserva '
        'solo la que sigue en duda', () async {
      final operations = await open();
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _cancel());

      await operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );

      final stored = _storedOperations(store, _accountA);
      expect(stored.map((item) => item['operation_id']), [_op2]);
      expect(stored.single['in_doubt'], isTrue);
    });
  });

  group('Si no se puede guardar en el teléfono', () {
    test('no se llama al servicio, responde notSent y no queda nada '
        'pendiente', () async {
      final operations = await open();
      final service = _FakePeopleService();
      store.failWrites = true;

      final result = await operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );

      expect((result as PeopleWriteFailed).kind, PeopleFailureKind.notSent);
      expect(service.order, isEmpty);
      expect(operations.pendingFor(_accountA), isEmpty);
      expect(store.entries, isEmpty);
      expect(operations.isBusy(_accountA), isFalse);
      expect(operations.canStart(_accountA, _invite().targetKey), isTrue);
    });
  });

  group('Resultado desconocido', () {
    test('queda pendiente, en duda y guardado', () async {
      final operations = await open();
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _cancel());

      final pending = operations.pendingFor(_accountA).single;
      expect(pending.operation.operationId, _op2);
      expect(pending.inDoubt, isTrue);
      expect(pending.firstSentAt, firstSent);
      final stored = _storedOperations(store, _accountA).single;
      expect(stored['operation_id'], _op2);
      expect(stored['in_doubt'], isTrue);
    });

    test('si el servicio lanza al enviar, también queda en duda', () async {
      final operations = await open();
      final service = _FakePeopleService()
        ..sendError = Exception('fallo ficticio');

      final result = await operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );

      expect(
        (result as PeopleWriteFailed).kind,
        PeopleFailureKind.outcomeUnknown,
      );
      expect(operations.pendingFor(_accountA).single.inDoubt, isTrue);
      expect(_storedOperations(store, _accountA).single['in_doubt'], isTrue);
    });

    test('no se inicia otra acción sobre el mismo destino; sobre otro destino '
        'sí', () async {
      final operations = await open();
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _cancel());

      // Reenviar la misma invitación es otro identificador sobre el mismo
      // destino.
      final other = _resend(id: _op3);
      expect(other.targetKey, _cancel().targetKey);
      expect(operations.canStart(_accountA, other.targetKey), isFalse);
      expect(
        () =>
            operations.submit(service, accountId: _accountA, operation: other),
        throwsStateError,
      );
      expect(service.order, ['send']);

      expect(operations.canStart(_accountA, _invite().targetKey), isTrue);
      final result = await operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(id: _op4),
      );
      expect(result, isA<PeopleWriteApplied>());
      // La que estaba en duda no se tocó.
      expect(
        operations.pendingFor(_accountA).single.operation.operationId,
        _op2,
      );
    });
  });

  group('Envío que nunca estuvo en duda y recibe una respuesta conocida', () {
    final cases = <String, PeopleWriteResult>{
      '403': _failure(PeopleFailureKind.denied),
      '404': _failure(PeopleFailureKind.notFound),
      '409 estado': _failure(PeopleFailureKind.stateConflict),
      '409 versión': _failure(PeopleFailureKind.versionConflict),
      '409 idempotencia': _failure(PeopleFailureKind.idempotencyConflict),
      'otro 4xx': _failure(PeopleFailureKind.otherRejection),
      '400 de validación': _rejected,
    };
    for (final MapEntry(key: label, value: response) in cases.entries) {
      test('$label: termina y se borra la entrada', () async {
        final operations = await open();
        final service = _FakePeopleService()..sendResults.add(response);

        final result = await operations.submit(
          service,
          accountId: _accountA,
          operation: _invite(),
        );

        expect(identical(result, response), isTrue);
        expect(operations.pendingFor(_accountA), isEmpty);
        expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
        expect(operations.canStart(_accountA, _invite().targetKey), isTrue);
      });
    }
  });

  group('401 o 429 en el primer envío (el servidor no la procesó)', () {
    test('se conserva sin duda, con su identificador y contenido, y no se '
        'inicia otra sobre el mismo destino', () async {
      final operations = await open();
      final response = _failure(PeopleFailureKind.notProcessed);
      final service = _FakePeopleService()..sendResults.add(response);
      final operation = _invite();

      final result = await operations.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );

      expect(identical(result, response), isTrue);
      final kept = operations.pendingFor(_accountA).single;
      expect(kept.operation.operationId, operation.operationId);
      expect(kept.inDoubt, isFalse);
      expect(operations.canStart(_accountA, operation.targetKey), isFalse);
      // En el teléfono queda como en duda: tras un cierre de la aplicación
      // se consulta su acuse antes de reenviarla.
      expect(_storedOperations(store, _accountA).single['in_doubt'], isTrue);
    });

    test('retomarla reenvía la misma operación sin consultar un acuse que no '
        'puede existir', () async {
      final operations = await open();
      final service = _FakePeopleService()
        ..sendResults.add(_failure(PeopleFailureKind.notProcessed));
      final operation = _invite();
      await operations.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );

      final result = await operations.resolve(
        service,
        accountId: _accountA,
        targetKey: operation.targetKey,
      );

      expect(result, isA<PeopleWriteApplied>());
      expect(service.order, ['send', 'send']);
      expect(service.sent[1].operationId, service.sent[0].operationId);
      expect(service.sent[1].toRequestBody(), service.sent[0].toRequestBody());
      expect(operations.pendingFor(_accountA), isEmpty);
      expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
    });

    test('si el reenvío queda sin respuesta pasa a estar en duda y la '
        'siguiente vez consulta primero el acuse', () async {
      final operations = await open();
      final service = _FakePeopleService()
        ..sendResults.addAll([
          _failure(PeopleFailureKind.notProcessed),
          _unknown,
        ]);
      final operation = _invite();
      await operations.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );
      await operations.resolve(
        service,
        accountId: _accountA,
        targetKey: operation.targetKey,
      );
      expect(operations.pendingFor(_accountA).single.inDoubt, isTrue);

      service.lookupResults.add(
        _receipt(operation.operationId, ApiReceiptStatus.confirmed),
      );
      await operations.resolve(
        service,
        accountId: _accountA,
        targetKey: operation.targetKey,
      );

      expect(service.order, ['send', 'send', 'lookup']);
      expect(operations.pendingFor(_accountA), isEmpty);
    });
  });

  group('Retomar una acción en duda: primero el acuse', () {
    late PendingPeopleOperations operations;
    late _FakePeopleService service;
    final operation = _changePermissions();

    setUp(() async {
      operations = await open();
      service = _FakePeopleService();
      await sendInDoubt(operations, service, operation);
    });

    Future<PeopleWriteResult> resolve() => operations.resolve(
      service,
      accountId: _accountA,
      targetKey: operation.targetKey,
    );

    void expectSettled() {
      expect(operations.pendingFor(_accountA), isEmpty);
      expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
    }

    void expectKeptInDoubt() {
      final kept = operations.pendingOn(_accountA, operation.targetKey)!;
      expect(kept.operation.operationId, operation.operationId);
      expect(kept.operation.toRequestBody(), operation.toRequestBody());
      expect(kept.inDoubt, isTrue);
      final stored = _storedOperations(store, _accountA).single;
      expect(stored['operation_id'], operation.operationId);
      expect(stored['in_doubt'], isTrue);
    }

    for (final status in [
      ApiReceiptStatus.confirmed,
      ApiReceiptStatus.evidencePending,
    ]) {
      test('acuse ${status.code}: se aplica sin reenviar', () async {
        service.lookupResults.add(_receipt(operation.operationId, status));

        final result = await resolve();

        expect((result as PeopleWriteApplied).confirmedByReceipt, isTrue);
        expect(service.order, ['send', 'lookup']);
        expect(service.lookups, [operation.operationId]);
        expect(service.sent, hasLength(1));
        expectSettled();
      });
    }

    test('acuse REJECTED con VALIDATION_ERROR: rechazo de datos, termina y no '
        'reenvía', () async {
      service.lookupResults.add(
        _receipt(
          operation.operationId,
          ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'VALIDATION_ERROR',
            message: 'Datos ficticios no válidos.',
            details: [
              ApiErrorDetail(
                field: 'permissions',
                code: 'invalid',
                message: 'Permiso ficticio no admitido.',
              ),
            ],
          ),
        ),
      );

      final result = await resolve();

      final rejected = result as PeopleWriteRejected;
      expect(rejected.fieldMessages, {
        'permissions': 'Permiso ficticio no admitido.',
      });
      expect(service.order, ['send', 'lookup']);
      expectSettled();
    });

    final settledReceipts = <String, ReceiptFound Function(String)>{
      'REJECTED con otro código': (id) => _receipt(
        id,
        ApiReceiptStatus.rejected,
        error: const ReceiptError(
          code: 'PERMISSION_DENIED',
          message: 'Ficticio.',
          details: [],
        ),
      ),
      'REJECTED sin error': (id) => _receipt(id, ApiReceiptStatus.rejected),
      'CONFLICT': (id) => _receipt(
        id,
        ApiReceiptStatus.conflict,
        error: const ReceiptError(
          code: 'VERSION_CONFLICT',
          message: 'Ficticio.',
          details: [],
        ),
      ),
      'CONFLICT de idempotencia': (id) => _receipt(
        id,
        ApiReceiptStatus.conflict,
        error: const ReceiptError(
          code: 'IDEMPOTENCY_CONFLICT',
          message: 'Ficticio.',
          details: [],
        ),
      ),
    };
    for (final MapEntry(key: label, value: build) in settledReceipts.entries) {
      test('acuse $label: termina como resuelta por el acuse y no '
          'reenvía', () async {
        service.lookupResults.add(build(operation.operationId));

        final result = await resolve();

        final failed = result as PeopleWriteFailed;
        expect(failed.kind, PeopleFailureKind.settledByReceipt);
        expect(failed.durable, isTrue);
        expect(service.order, ['send', 'lookup']);
        expectSettled();
      });
    }

    test('acuse UNDER_REVIEW: se conserva y no reenvía', () async {
      service.lookupResults.add(
        _receipt(operation.operationId, ApiReceiptStatus.underReview),
      );

      final result = await resolve();

      expect((result as PeopleWriteFailed).kind, PeopleFailureKind.underReview);
      expect(service.order, ['send', 'lookup']);
      expectKeptInDoubt();
    });

    test('sin acuse (404): reenvía la MISMA operación, con el mismo '
        'identificador y el mismo cuerpo', () async {
      final result = await resolve();

      expect(result, isA<PeopleWriteApplied>());
      expect(service.order, ['send', 'lookup', 'send']);
      expect(service.lookups, [operation.operationId]);
      expect(service.sent, hasLength(2));
      expect(service.sent[1].operationId, service.sent[0].operationId);
      expect(service.sent[1].operationId, operation.operationId);
      expect(service.sent[1].toRequestBody(), service.sent[0].toRequestBody());
      expect(service.sent[1].toRequestBody(), operation.toRequestBody());
      expectSettled();
    });

    test('sin acuse (404): el reenvío ocurre con la intención todavía '
        'guardada en duda', () async {
      List<Map<String, Object?>>? storedAtResend;
      service.onSend = (_) =>
          storedAtResend = _storedOperations(store, _accountA);

      await resolve();

      expect(storedAtResend!.single['operation_id'], operation.operationId);
      expect(storedAtResend!.single['in_doubt'], isTrue);
    });

    for (final problem in ReceiptLookupProblem.values) {
      test('consulta fallida (${problem.name}): se conserva, no reenvía y '
          'responde resultUnavailable', () async {
        service.lookupResults.add(_lookupFailed(problem));

        final result = await resolve();

        expect(
          (result as PeopleWriteFailed).kind,
          PeopleFailureKind.resultUnavailable,
        );
        expect(service.order, ['send', 'lookup']);
        expectKeptInDoubt();
      });
    }

    test('si la consulta lanza: igual que una consulta fallida', () async {
      service.lookupError = Exception('consulta ficticia fallida');

      final result = await resolve();

      expect(
        (result as PeopleWriteFailed).kind,
        PeopleFailureKind.resultUnavailable,
      );
      expect(service.order, ['send', 'lookup']);
      expect(service.sent, hasLength(1));
      expectKeptInDoubt();
    });

    test('tras una consulta fallida, la siguiente vuelve a consultar antes '
        'de enviar', () async {
      service.lookupResults.add(
        _lookupFailed(ReceiptLookupProblem.unavailable),
      );
      await resolve();
      service.lookupResults.add(
        _receipt(operation.operationId, ApiReceiptStatus.confirmed),
      );

      final result = await resolve();

      expect(result, isA<PeopleWriteApplied>());
      expect(service.order, ['send', 'lookup', 'lookup']);
      expectSettled();
    });

    group('respuesta del reenvío tras el 404 del acuse', () {
      final settles = <String, PeopleWriteResult>{
        'aplicado': const PeopleWriteApplied(),
        '403 con acuse': _failure(PeopleFailureKind.denied, durable: true),
        '404 con acuse': _failure(PeopleFailureKind.notFound, durable: true),
        '409 estado': _failure(PeopleFailureKind.stateConflict),
        '409 versión': _failure(PeopleFailureKind.versionConflict),
        '409 idempotencia': _failure(PeopleFailureKind.idempotencyConflict),
        '400 de validación': _rejected,
      };
      for (final MapEntry(key: label, value: response) in settles.entries) {
        test('$label: termina', () async {
          service.sendResults.add(response);

          final result = await resolve();

          expect(identical(result, response), isTrue);
          expect(service.order, ['send', 'lookup', 'send']);
          expectSettled();
        });
      }

      final keeps = <String, PeopleWriteResult>{
        'otra vez desconocido': _unknown,
        '401/429': _failure(PeopleFailureKind.notProcessed),
        '403 sin acuse': _failure(PeopleFailureKind.denied),
        '404 sin acuse': _failure(PeopleFailureKind.notFound),
      };
      for (final MapEntry(key: label, value: response) in keeps.entries) {
        test('$label: sigue en duda', () async {
          service.sendResults.add(response);

          final result = await resolve();

          expect(identical(result, response), isTrue);
          expect(service.order, ['send', 'lookup', 'send']);
          expectKeptInDoubt();
          // Y la siguiente vez vuelve a consultar antes de enviar.
          service.lookupResults.add(
            _receipt(operation.operationId, ApiReceiptStatus.confirmed),
          );
          await resolve();
          expect(service.order, ['send', 'lookup', 'send', 'lookup']);
          expectSettled();
        });
      }

      test('si el reenvío lanza: sigue en duda', () async {
        service.sendError = Exception('envío ficticio fallido');

        final result = await resolve();

        expect(
          (result as PeopleWriteFailed).kind,
          PeopleFailureKind.outcomeUnknown,
        );
        expectKeptInDoubt();
      });
    });

    test('si no se puede guardar antes del reenvío: no envía y la conserva '
        'en duda', () async {
      store.failWrites = true;

      final result = await resolve();

      expect((result as PeopleWriteFailed).kind, PeopleFailureKind.notSent);
      expect(service.order, ['send', 'lookup']);
      final kept = operations.pendingOn(_accountA, operation.targetKey)!;
      expect(kept.inDoubt, isTrue);
      expect(_storedOperations(store, _accountA).single['in_doubt'], isTrue);
    });

    test('resolve sin acción sobre ese destino lanza StateError', () {
      expect(
        () => operations.resolve(
          service,
          accountId: _accountA,
          targetKey: _invite().targetKey,
        ),
        throwsStateError,
      );
    });
  });

  group('Persistencia y reinicio del proceso', () {
    test('una acción con resultado desconocido se recupera en otro proceso '
        'con el mismo identificador y contenido, en duda', () async {
      final first = await open();
      final service = _FakePeopleService();
      final operation = _changePermissions();
      await sendInDoubt(first, service, operation);
      end(first);

      final second = await open();

      final restored = second.pendingFor(_accountA).single;
      expect(restored.operation.operationId, operation.operationId);
      expect(restored.operation.kind, operation.kind);
      expect(restored.operation.targetKey, operation.targetKey);
      expect(restored.operation.toRequestBody(), operation.toRequestBody());
      expect(restored.operation.ranchName, operation.ranchName);
      expect(restored.firstSentAt, firstSent);
      expect(restored.inDoubt, isTrue);
      expect(second.awaitsReturnCheck(_accountA), isTrue);
      expect(second.canStart(_accountA, operation.targetKey), isFalse);
    });

    test('un envío que nunca recibió respuesta (proceso terminado) también '
        'se recupera en duda', () async {
      final first = await open();
      final service = _FakePeopleService();
      final gate = Completer<PeopleWriteResult>();
      service.sendGates.add(gate);
      final operation = _invite();
      final unanswered = first.submit(
        service,
        accountId: _accountA,
        operation: operation,
      );
      await pumpEventQueue();
      expect(service.order, ['send']);
      end(first);

      final second = await open();

      final restored = second.pendingFor(_accountA).single;
      expect(restored.operation.operationId, operation.operationId);
      expect(restored.operation.toRequestBody(), operation.toRequestBody());
      expect(restored.inDoubt, isTrue);
      expect(second.awaitsReturnCheck(_accountA), isTrue);

      // El proceso anterior ya no existe: su respuesta tardía no cambia nada.
      gate.complete(const PeopleWriteApplied());
      await unanswered;
      expect(_storedOperations(store, _accountA).single['in_doubt'], isTrue);
    });

    test('al volver, si el acuse confirma, la termina y la devuelve sin '
        'enviar', () async {
      final first = await open();
      final service = _FakePeopleService();
      final operation = _revoke();
      await sendInDoubt(first, service, operation);
      end(first);
      final second = await open();
      final returning = _FakePeopleService()
        ..lookupResults.add(
          _receipt(operation.operationId, ApiReceiptStatus.confirmed),
        );

      final confirmed = await second.checkOnReturn(
        returning,
        accountId: _accountA,
      );

      expect(confirmed, hasLength(1));
      expect(confirmed.single.operation.operationId, operation.operationId);
      expect(
        (confirmed.single.result as PeopleWriteApplied).confirmedByReceipt,
        isTrue,
      );
      expect(returning.order, ['lookup']);
      expect(returning.lookups, [operation.operationId]);
      expect(second.pendingFor(_accountA), isEmpty);
      expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
      expect(second.awaitsReturnCheck(_accountA), isFalse);
    });

    final notConfirmed = <String, ReceiptLookupResult Function(String)>{
      'sin acuse (404)': (_) => const ReceiptAbsent(),
      'consulta fallida': (_) =>
          _lookupFailed(ReceiptLookupProblem.unavailable),
      'acuse UNDER_REVIEW': (id) => _receipt(id, ApiReceiptStatus.underReview),
    };
    for (final status in [
      ApiReceiptStatus.rejected,
      ApiReceiptStatus.conflict,
    ]) {
      test(
        'al volver, si el acuse existe con estado ${status.code}, se '
        'aplica ese estado: la termina sin enviar y devuelve el resultado',
        () async {
          final first = await open();
          final service = _FakePeopleService();
          final operation = _revoke();
          await sendInDoubt(first, service, operation);
          end(first);
          final second = await open();
          final returning = _FakePeopleService()
            ..lookupResults.add(_receipt(operation.operationId, status));

          final settled = await second.checkOnReturn(
            returning,
            accountId: _accountA,
          );

          expect(settled.single.operation.operationId, operation.operationId);
          final result = settled.single.result as PeopleWriteFailed;
          expect(result.kind, PeopleFailureKind.settledByReceipt);
          expect(result.durable, isTrue);
          expect(returning.order, ['lookup']);
          expect(second.pendingFor(_accountA), isEmpty);
          expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
        },
      );
    }
    for (final MapEntry(key: label, value: build) in notConfirmed.entries) {
      test('al volver, $label: la deja en duda, no envía y no vuelve a '
          'consultar sola', () async {
        final first = await open();
        final service = _FakePeopleService();
        final operation = _revoke();
        await sendInDoubt(first, service, operation);
        end(first);
        final second = await open();
        final returning = _FakePeopleService()
          ..lookupResults.add(build(operation.operationId));

        final confirmed = await second.checkOnReturn(
          returning,
          accountId: _accountA,
        );

        expect(confirmed, isEmpty);
        expect(returning.order, ['lookup']);
        final kept = second.pendingFor(_accountA).single;
        expect(kept.operation.operationId, operation.operationId);
        expect(kept.inDoubt, isTrue);
        expect(_storedOperations(store, _accountA).single['in_doubt'], isTrue);
        expect(second.awaitsReturnCheck(_accountA), isFalse);

        // Una segunda llamada no vuelve a consultar.
        expect(
          await second.checkOnReturn(returning, accountId: _accountA),
          isEmpty,
        );
        expect(returning.order, ['lookup']);

        // La persona la retoma: consulta y, sin acuse, reenvía la misma.
        final result = await second.resolve(
          returning,
          accountId: _accountA,
          targetKey: operation.targetKey,
        );
        expect(result, isA<PeopleWriteApplied>());
        expect(returning.order, ['lookup', 'lookup', 'send']);
        expect(returning.sent.single.operationId, operation.operationId);
        expect(
          returning.sent.single.toRequestBody(),
          operation.toRequestBody(),
        );
        expect(second.pendingFor(_accountA), isEmpty);
        expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
      });
    }

    test(
      'al volver, si la consulta lanza, la deja en duda sin enviar',
      () async {
        final first = await open();
        final service = _FakePeopleService();
        await sendInDoubt(first, service, _revoke());
        end(first);
        final second = await open();
        final returning = _FakePeopleService()
          ..lookupError = Exception('consulta ficticia fallida');

        final confirmed = await second.checkOnReturn(
          returning,
          accountId: _accountA,
        );

        expect(confirmed, isEmpty);
        expect(returning.order, ['lookup']);
        expect(second.pendingFor(_accountA).single.inDoubt, isTrue);
      },
    );

    test('al volver con varias en duda, consulta cada una una vez', () async {
      final first = await open();
      final service = _FakePeopleService();
      await sendInDoubt(first, service, _invite());
      await sendInDoubt(first, service, _cancel());
      end(first);
      final second = await open();
      final returning = _FakePeopleService()
        ..lookupResults.addAll([
          _receipt(_op1, ApiReceiptStatus.confirmed),
          const ReceiptAbsent(),
        ]);

      final confirmed = await second.checkOnReturn(
        returning,
        accountId: _accountA,
      );

      expect(confirmed.map((item) => item.operation.operationId), [_op1]);
      expect(returning.lookups, [_op1, _op2]);
      expect(returning.sent, isEmpty);
      expect(second.pendingFor(_accountA).map((p) => p.operation.operationId), [
        _op2,
      ]);
      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op2],
      );
    });

    test('una acción que quedó en duda en este mismo proceso no se consulta '
        'sola al volver', () async {
      final operations = await open();
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _invite());

      expect(operations.awaitsReturnCheck(_accountA), isFalse);
      expect(
        await operations.checkOnReturn(service, accountId: _accountA),
        isEmpty,
      );
      expect(service.order, ['send']);
    });
  });

  group('Aislamiento por cuenta', () {
    test('lo pendiente de una cuenta no aparece en otra', () async {
      final operations = await open(accounts: const [_accountA, _accountB]);
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _invite());

      expect(operations.pendingFor(_accountB), isEmpty);
      expect(operations.pendingOn(_accountB, _invite().targetKey), isNull);
      expect(operations.canStart(_accountB, _invite().targetKey), isTrue);
      expect(store.entries.containsKey(_entryOf(_accountB)), isFalse);
      expect(
        () => operations.resolve(
          service,
          accountId: _accountB,
          targetKey: _invite().targetKey,
        ),
        throwsStateError,
      );

      // Tras el reinicio, tampoco.
      end(operations);
      final second = await open(accounts: const [_accountB, _accountA]);
      expect(second.pendingFor(_accountB), isEmpty);
      expect(second.pendingFor(_accountA), hasLength(1));
    });

    test(
      'una entrada ilegible deja la lectura fallida y no se borra',
      () async {
        store.entries[_entryOf(_accountA)] = 'no es json {';
        final operations = PendingPeopleOperations(store: store);
        created.add(operations);

        await operations.restore(_accountA);

        expect(
          operations.restoreStateFor(_accountA),
          PeopleRestoreState.failed,
        );
        expect(operations.canStart(_accountA, _invite().targetKey), isFalse);
        expect(
          () => operations.submit(
            _FakePeopleService(),
            accountId: _accountA,
            operation: _invite(),
          ),
          throwsStateError,
        );
        expect(store.entries[_entryOf(_accountA)], 'no es json {');
      },
    );

    test('una entrada con una operación incompleta deja la lectura '
        'fallida', () async {
      final first = await open();
      await sendInDoubt(first, _FakePeopleService(), _invite());
      end(first);
      final json = jsonDecode(
        store.entries[_entryOf(_accountA)]!,
      ) as Map<String, Object?>;
      ((json['operations']! as List<Object?>).single! as Map<String, Object?>)
          .remove('in_doubt');
      final damaged = jsonEncode(json);
      store.entries[_entryOf(_accountA)] = damaged;
      final second = PendingPeopleOperations(store: store);
      created.add(second);

      await second.restore(_accountA);

      expect(second.restoreStateFor(_accountA), PeopleRestoreState.failed);
      expect(second.pendingFor(_accountA), isEmpty);
      expect(store.entries[_entryOf(_accountA)], damaged);
    });

    test('una entrada de otra cuenta deja la lectura fallida y no se '
        'borra', () async {
      final first = await open();
      await sendInDoubt(first, _FakePeopleService(), _invite());
      end(first);
      final ofA = store.entries[_entryOf(_accountA)]!;
      store.entries[_entryOf(_accountB)] = ofA;
      final second = PendingPeopleOperations(store: store);
      created.add(second);

      await second.restore(_accountB);

      expect(second.restoreStateFor(_accountB), PeopleRestoreState.failed);
      expect(second.pendingFor(_accountB), isEmpty);
      expect(second.canStart(_accountB, _cancel().targetKey), isFalse);
      expect(store.entries[_entryOf(_accountB)], ofA);
    });

    test('si la lectura falla queda fallida; una lectura sana posterior la '
        'deja lista', () async {
      final first = await open();
      await sendInDoubt(first, _FakePeopleService(), _invite());
      end(first);
      final second = PendingPeopleOperations(store: store);
      created.add(second);
      expect(second.restoreStateFor(_accountA), PeopleRestoreState.loading);
      expect(second.canStart(_accountA, _cancel().targetKey), isFalse);
      store.failReads = true;

      await second.restore(_accountA);

      expect(second.restoreStateFor(_accountA), PeopleRestoreState.failed);
      expect(second.canStart(_accountA, _cancel().targetKey), isFalse);
      expect(store.entries.containsKey(_entryOf(_accountA)), isTrue);

      store.failReads = false;
      await second.restore(_accountA);

      expect(second.restoreStateFor(_accountA), PeopleRestoreState.ready);
      expect(second.pendingFor(_accountA).single.operation.operationId, _op1);
      expect(second.canStart(_accountA, _cancel().targetKey), isTrue);
      expect(second.canStart(_accountA, _invite().targetKey), isFalse);
    });
  });

  group('Varias acciones pendientes', () {
    test('pendingFor filtra por rancho y por área de cuenta, y todas '
        'sobreviven juntas al reinicio', () async {
      final first = await open();
      final service = _FakePeopleService();
      final inviteA = _invite();
      final cancelB = _cancel(ranchId: _ranchB);
      final accept = _accept();
      await sendInDoubt(first, service, inviteA);
      await sendInDoubt(first, service, cancelB);
      await sendInDoubt(first, service, accept);

      void expectFilters(PendingPeopleOperations operations) {
        List<String> ids(Iterable<PendingPeopleOperation> list) => [
          for (final item in list) item.operation.operationId,
        ];
        expect(ids(operations.pendingFor(_accountA)), [_op1, _op2, _op3]);
        expect(ids(operations.pendingFor(_accountA, ranchId: _ranchA)), [_op1]);
        expect(ids(operations.pendingFor(_accountA, ranchId: _ranchB)), [_op2]);
        expect(ids(operations.pendingFor(_accountA, accountScoped: true)), [
          _op3,
        ]);
      }

      expectFilters(first);
      // Una sola entrada para la cuenta con las tres.
      expect(store.entries.keys, [_entryOf(_accountA)]);
      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op1, _op2, _op3],
      );
      end(first);

      final second = await open();
      expectFilters(second);
      for (final operation in [inviteA, cancelB, accept]) {
        final restored = second.pendingOn(_accountA, operation.targetKey)!;
        expect(restored.operation.toRequestBody(), operation.toRequestBody());
        expect(restored.inDoubt, isTrue);
      }
    });
  });

  group('Una acción a la vez por cuenta', () {
    test('con un envío en curso no se inicia otra ni se retoma una en duda; '
        'otra cuenta no se ve afectada', () async {
      final operations = await open(accounts: const [_accountA, _accountB]);
      final service = _FakePeopleService();
      await sendInDoubt(operations, service, _cancel());
      final gate = Completer<PeopleWriteResult>();
      service.sendGates.add(gate);
      final running = operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );

      expect(operations.canStart(_accountA, _revoke().targetKey), isFalse);
      expect(
        () => operations.submit(
          service,
          accountId: _accountA,
          operation: _revoke(),
        ),
        throwsStateError,
      );
      expect(
        () => operations.resolve(
          service,
          accountId: _accountA,
          targetKey: _cancel().targetKey,
        ),
        throwsStateError,
      );

      expect(operations.isBusy(_accountB), isFalse);
      expect(operations.canStart(_accountB, _revoke().targetKey), isTrue);
      final other = await operations.submit(
        service,
        accountId: _accountB,
        operation: _revoke(),
      );
      expect(other, isA<PeopleWriteApplied>());

      gate.complete(const PeopleWriteApplied());
      await running;
      expect(operations.isBusy(_accountA), isFalse);
      expect(operations.canStart(_accountA, _revoke().targetKey), isTrue);
    });

    test(
      'con una consulta del acuse en curso tampoco se inicia otra',
      () async {
        final operations = await open();
        final service = _FakePeopleService();
        await sendInDoubt(operations, service, _cancel());
        final gate = Completer<ReceiptLookupResult>();
        service.lookupGates.add(gate);

        final running = operations.resolve(
          service,
          accountId: _accountA,
          targetKey: _cancel().targetKey,
        );

        expect(operations.inFlightTarget(_accountA), _cancel().targetKey);
        expect(operations.canStart(_accountA, _invite().targetKey), isFalse);
        expect(
          () => operations.resolve(
            service,
            accountId: _accountA,
            targetKey: _cancel().targetKey,
          ),
          throwsStateError,
        );

        gate.complete(_receipt(_op2, ApiReceiptStatus.confirmed));
        await running;
        expect(service.order, ['send', 'lookup']);
        expect(operations.canStart(_accountA, _invite().targetKey), isTrue);
      },
    );
  });

  group('Tras dispose', () {
    test('la respuesta tardía no toca lo guardado ni revienta al '
        'notificar', () async {
      final operations = await open();
      final service = _FakePeopleService();
      final gate = Completer<PeopleWriteResult>();
      service.sendGates.add(gate);
      var notifications = 0;
      operations.addListener(() => notifications++);
      final running = operations.submit(
        service,
        accountId: _accountA,
        operation: _invite(),
      );
      await pumpEventQueue();
      final writes = store.writes.length;
      end(operations);
      final before = notifications;

      gate.complete(const PeopleWriteApplied());
      final result = await running;

      expect(result, isA<PeopleWriteApplied>());
      expect(notifications, before);
      expect(store.writes, hasLength(writes));
      final stored = _storedOperations(store, _accountA).single;
      expect(stored['operation_id'], _op1);
      expect(stored['in_doubt'], isTrue);
    });

    test('la respuesta tardía de un envío no pisa lo que guardó el proceso '
        'nuevo', () async {
      final old = await open();
      final oldService = _FakePeopleService();
      final gate = Completer<PeopleWriteResult>();
      oldService.sendGates.add(gate);
      final running = old.submit(
        oldService,
        accountId: _accountA,
        operation: _invite(),
      );
      await pumpEventQueue();
      end(old);

      final current = await open();
      final service = _FakePeopleService();
      await sendInDoubt(current, service, _revoke());
      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op1, _op4],
      );

      gate.complete(const PeopleWriteApplied());
      await running;

      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op1, _op4],
      );
    });

    test('una consulta del acuse que responde después de dispose no reenvía ni '
        'pisa lo que guardó el proceso nuevo', () async {
      final old = await open();
      final oldService = _FakePeopleService();
      final operation = _cancel();
      await sendInDoubt(old, oldService, operation);
      final lookupGate = Completer<ReceiptLookupResult>();
      oldService.lookupGates.add(lookupGate);
      final running = old.resolve(
        oldService,
        accountId: _accountA,
        targetKey: operation.targetKey,
      );
      await pumpEventQueue();
      expect(oldService.order, ['send', 'lookup']);
      end(old);

      // El proceso nuevo recupera la acción en duda e inicia otra.
      final current = await open();
      final service = _FakePeopleService();
      await sendInDoubt(current, service, _revoke());
      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op2, _op4],
      );

      // Llega tarde la respuesta de la consulta del proceso desechado.
      lookupGate.complete(const ReceiptAbsent());
      await running;

      // El proceso desechado no debe reenviar ni reescribir el teléfono con
      // su vista vieja: la acción del proceso nuevo seguiría guardada.
      expect(
        _storedOperations(store, _accountA).map((p) => p['operation_id']),
        [_op2, _op4],
      );
      expect(oldService.order, ['send', 'lookup']);
    });
  });

  group('Identificador de la operación', () {
    test('submit con un identificador que no es UUID v4 lanza '
        'ArgumentError', () async {
      final operations = await open();
      final service = _FakePeopleService();
      for (final id in [
        'no-es-uuid',
        '3f2b8c1e-4d5a-1b6c-8d7e-9f0a1b2c3d4e', // versión 1
        '3f2b8c1e-4d5a-4b6c-7d7e-9f0a1b2c3d4e', // variante no válida
      ]) {
        expect(
          () => operations.submit(
            service,
            accountId: _accountA,
            operation: _invite(id: id),
          ),
          throwsArgumentError,
        );
      }
      expect(service.order, isEmpty);
      expect(operations.pendingFor(_accountA), isEmpty);
      expect(store.entries, isEmpty);
    });
  });

  group('PeopleOperation.toStorage / fromStorage', () {
    final all = <String, PeopleOperation>{
      'invitar': _invite(),
      'cancelar': _cancel(),
      'reenviar': _resend(),
      'cambiar permisos': _changePermissions(),
      'retirar': _revoke(),
      'aceptar': _accept(),
      'rechazar con motivo': _reject(reason: 'Motivo ficticio de rechazo'),
      'rechazar sin motivo': _reject(),
    };
    for (final MapEntry(key: label, value: operation) in all.entries) {
      test('$label: ida y vuelta conserva cuerpo y destino', () {
        final copy = PeopleOperation.fromStorage(
          jsonDecode(jsonEncode(operation.toStorage())),
        )!;

        expect(copy.operationId, operation.operationId);
        expect(copy.kind, operation.kind);
        expect(copy.targetKey, operation.targetKey);
        expect(copy.toRequestBody(), operation.toRequestBody());
        expect(copy.ranchId, operation.ranchId);
        expect(copy.ranchName, operation.ranchName);
        expect(copy.isAccountScoped, operation.isAccountScoped);
      });
    }

    test('aceptar sin rancho informado también se lee', () {
      final invitation = RanchInvitation(
        id: _invitationId2,
        version: 1,
        profile: 'WORKER',
        permissions: const [],
        status: InvitationStatus.pending,
        expiresAt: DateTime.utc(2026, 12, 8, 18),
      );
      final operation = PeopleOperation.acceptInvitation(
        operationId: _op1,
        invitation: invitation,
      );

      final copy = PeopleOperation.fromStorage(
        jsonDecode(jsonEncode(operation.toStorage())),
      )!;

      expect(copy.toRequestBody(), operation.toRequestBody());
      expect(copy.targetKey, operation.targetKey);
    });

    Map<String, Object?> stored(PeopleOperation operation) =>
        jsonDecode(jsonEncode(operation.toStorage())) as Map<String, Object?>;

    final malformed = <String, Object? Function()>{
      'no es un objeto': () => ['invite'],
      'nulo': () => null,
      'sin operation_id': () => stored(_invite())..remove('operation_id'),
      'operation_id numérico': () => stored(_invite())..['operation_id'] = 1234,
      'tipo desconocido': () => stored(_invite())..['kind'] = 'borrar_todo',
      'invitar sin teléfono': () => stored(_invite())..['phone'] = null,
      'invitar sin perfil': () => stored(_invite())..['profile'] = null,
      'invitar sin permisos': () => stored(_invite())..['permissions'] = null,
      'permisos con un elemento no textual': () =>
          stored(_invite())..['permissions'] = ['animals.view', 7],
      'permisos que no son lista': () =>
          stored(_invite())..['permissions'] = 'animals.view',
      'cancelar sin versión': () => stored(_cancel())..['base_version'] = null,
      'cancelar sin invitación': () =>
          stored(_cancel())..['resource_id'] = null,
      'versión como texto': () => stored(_cancel())..['base_version'] = '3',
      'acción de rancho sin rancho': () =>
          stored(_revoke())..['ranch_id'] = null,
      'retirar con permisos': () =>
          stored(_revoke())..['permissions'] = ['animals.view'],
      'cambiar permisos sin permisos': () =>
          stored(_changePermissions())..['permissions'] = null,
      'motivo no textual': () => stored(_revoke())..['reason'] = 10,
    };
    for (final MapEntry(key: label, value: build) in malformed.entries) {
      test('mal formada ($label): null', () {
        expect(PeopleOperation.fromStorage(build()), isNull);
      });
    }
  });
}
