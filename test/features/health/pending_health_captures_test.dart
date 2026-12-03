// Capturas de sanidad pendientes y sus reintentos (ADR-005, «Reintentos»):
// se registran antes de enviar, una captura en duda consulta primero su
// acuse, todo reenvío conserva identificador y contenido, y nunca se exponen
// a otra cuenta ni a otro rancho. Servicio y servidor simulados; datos
// ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_service.dart';
import 'package:ovimobile/features/health/pending_health_captures.dart';

import '../../support/animal_fakes.dart' show animalLookupUnavailable;
import '../../support/health_fakes.dart';

const _ranch = 'rancho-ficticio-1';
const _otherRanch = 'rancho-ficticio-2';
final _account = healthAccount.id;
final _otherAccount = otherHealthAccount.id;

ReceiptError _receiptError(
  String code, {
  List<ApiErrorDetail> details = const [],
}) => ReceiptError(
  code: code,
  message: 'Mensaje ficticio conservado en el acuse.',
  details: details,
);

void main() {
  late PendingHealthCaptures captures;
  late FakeHealthService service;

  setUp(() {
    captures = PendingHealthCaptures(now: () => DateTime.utc(2026, 11, 23, 18));
    service = FakeHealthService();
  });

  tearDown(() => captures.dispose());

  Future<HealthSubmitResult> submit({
    HealthCapture? capture,
    String? operationId = healthOperationOne,
    String? account,
  }) => captures.submit(
    service,
    accountId: account ?? _account,
    capture: capture ?? batchCapture(),
    operationId: operationId,
  );

  Future<HealthSubmitResult> retry({
    String operationId = healthOperationOne,
    String? account,
    String ranch = _ranch,
  }) => captures.retry(
    service,
    accountId: account ?? _account,
    ranchId: ranch,
    operationId: operationId,
  );

  /// Deja la captura en duda: el primer envío no tuvo resultado conocido.
  Future<void> leaveInDoubt({HealthCapture? capture}) async {
    service.submitResults.add(healthLostResponse);
    await submit(capture: capture);
    final pending = captures.pendingFor(_account, _ranch).single;
    expect(pending.inDoubt, isTrue);
  }

  group('registro y envío', () {
    test('se registra antes de enviar', () async {
      List<PendingHealthCapture>? seenAtSubmit;
      bool? busyAtSubmit;
      service.onSubmit = (operationId) {
        seenAtSubmit = captures.pendingFor(_account, _ranch);
        busyAtSubmit = captures.isBusy(operationId);
      };
      service.pendingSubmit = Completer<HealthSubmitResult>();
      final waiting = service.pendingSubmit!;
      final future = submit();
      expect(seenAtSubmit, hasLength(1));
      expect(seenAtSubmit!.single.operationId, healthOperationOne);
      expect(busyAtSubmit, isTrue);
      expect(captures.isConsulting(healthOperationOne), isFalse);
      expect(captures.pendingFor(_account, _ranch).single.lastFailure, isNull);

      waiting.complete(const HealthCaptureAccepted());
      expect(await future, isA<HealthCaptureAccepted>());
      expect(captures.pendingFor(_account, _ranch), isEmpty);
      expect(captures.isBusy(healthOperationOne), isFalse);
    });

    test(
      'sin identificador externo genera uno v4 y lo usa en el cuerpo',
      () async {
        await submit(operationId: null);
        final call = service.submitCalls.single;
        expect(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
            r'[0-9a-f]{12}$',
          ).hasMatch(call.operationId),
          isTrue,
        );
        expect(call.body['operation_id'], call.operationId);
      },
    );

    test('resultado desconocido la deja en duda con su contenido', () async {
      final capture = batchCapture();
      service.submitResults.add(healthLostResponse);
      final result = await submit(capture: capture);
      expect((result as HealthCaptureFailed).outcomeUnknown, isTrue);
      final pending = captures.pendingFor(_account, _ranch).single;
      expect(pending.inDoubt, isTrue);
      expect(pending.capture, same(capture));
      expect(pending.lastFailure, same(healthLostResponse));
      expect(pending.confirmedAt, DateTime.utc(2026, 11, 23, 18));
    });

    test(
      'si el servicio lanza, queda en duda y no se queda «Enviando»',
      () async {
        final throwing = _ThrowingService();
        final result = await captures.submit(
          throwing,
          accountId: _account,
          capture: batchCapture(),
          operationId: healthOperationOne,
        );
        expect((result as HealthCaptureFailed).outcomeUnknown, isTrue);
        expect(captures.isBusy(healthOperationOne), isFalse);
        expect(captures.pendingFor(_account, _ranch).single.inDoubt, isTrue);
      },
    );

    test('operationId externo no válido o repetido lanza', () async {
      expect(() => submit(operationId: 'no-es-uuid'), throwsArgumentError);
      expect(
        () => submit(operationId: 'c3d4e5f6-0301-1c3d-8e4f-000000000301'),
        throwsArgumentError,
      );
      expect(service.submitCalls, isEmpty);
      await leaveInDoubt();
      expect(() => submit(), throwsArgumentError);
      expect(service.submitCalls, hasLength(1));
    });

    test('un envío en curso no admite retry', () async {
      service.pendingSubmit = Completer<HealthSubmitResult>();
      final waiting = service.pendingSubmit!;
      final future = submit();
      expect(() => retry(), throwsStateError);
      waiting.complete(healthLostResponse);
      await future;
    });
  });

  group('retry de una captura en duda (ADR-005)', () {
    test('(a) acuse CONFIRMED: termina sin segundo envío', () async {
      await leaveInDoubt();
      service.lookupResults.add(healthReceipt(healthOperationOne));
      final result = await retry();
      expect(result, isA<HealthCaptureAccepted>());
      expect(service.order, ['submit', 'lookup']);
      expect(service.submitCalls, hasLength(1));
      expect(service.lookupCalls, [healthOperationOne]);
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });

    test(
      'acuse EVIDENCE_PENDING y UNDER_REVIEW: terminan sin reenvío',
      () async {
        await leaveInDoubt();
        service.lookupResults.add(
          healthReceipt(
            healthOperationOne,
            status: ApiReceiptStatus.evidencePending,
          ),
        );
        expect(await retry(), isA<HealthCaptureAccepted>());

        await leaveInDoubt(capture: batchCapture());
        service.lookupResults.add(
          healthReceipt(
            healthOperationOne,
            status: ApiReceiptStatus.underReview,
          ),
        );
        expect(await retry(), isA<HealthCaptureUnderReview>());
        expect(service.order, ['submit', 'lookup', 'submit', 'lookup']);
        expect(captures.pendingFor(_account, _ranch), isEmpty);
      },
    );

    test('(b) 404: reenvía con el MISMO operation_id y el mismo cuerpo byte '
        'a byte', () async {
      await leaveInDoubt();
      service.lookupResults.add(const ReceiptAbsent());
      bool? consultingAtResend;
      service.onSubmit = (id) => consultingAtResend = captures.isConsulting(id);
      final result = await retry();
      expect(result, isA<HealthCaptureAccepted>());
      expect(service.order, ['submit', 'lookup', 'submit']);
      expect(service.submitCalls, hasLength(2));
      final first = service.submitCalls[0];
      final second = service.submitCalls[1];
      expect(second.operationId, first.operationId);
      expect(second.capture, same(first.capture));
      expect(second.encodedBody, first.encodedBody);
      expect(consultingAtResend, isFalse);
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });

    test('(c) consulta fallida: se conserva y cero reenvíos', () async {
      await leaveInDoubt();
      service.lookupResults.add(animalLookupUnavailable);
      final result = await retry() as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.resultUnavailable);
      expect(result.supportReference, 'req-ficticia-acuse');
      expect(service.submitCalls, hasLength(1));
      final pending = captures.pendingFor(_account, _ranch).single;
      expect(pending.inDoubt, isTrue);
      expect(pending.lastFailure!.kind, HealthFailureKind.resultUnavailable);
    });

    test('(c) la consulta lanza: cuenta como fallida, cero reenvíos', () async {
      await leaveInDoubt();
      final throwing = _ThrowingService(lookupThrows: true);
      final result = await captures.retry(
        throwing,
        accountId: _account,
        ranchId: _ranch,
        operationId: healthOperationOne,
      ) as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.resultUnavailable);
      expect(throwing.submits, 0);
      expect(captures.pendingFor(_account, _ranch), hasLength(1));
    });

    test('mientras consulta, isConsulting es verdadero', () async {
      await leaveInDoubt();
      final lookup = Completer<ReceiptLookupResult>();
      final slow = _SlowLookupService(lookup.future);
      final future = captures.retry(
        slow,
        accountId: _account,
        ranchId: _ranch,
        operationId: healthOperationOne,
      );
      expect(captures.isBusy(healthOperationOne), isTrue);
      expect(captures.isConsulting(healthOperationOne), isTrue);
      lookup.complete(healthReceipt(healthOperationOne));
      await future;
      expect(captures.isConsulting(healthOperationOne), isFalse);
    });

    test('(d) acuse rechazado con VALIDATION_ERROR: rechazo con su dato, '
        'termina sin reenvío', () async {
      await leaveInDoubt();
      service.lookupResults.add(
        healthReceipt(
          healthOperationOne,
          status: ApiReceiptStatus.rejected,
          resourceId: null,
          error: _receiptError(
            'VALIDATION_ERROR',
            details: const [
              ApiErrorDetail(
                field: 'cantidad',
                code: 'INVALID',
                message: 'Cantidad ficticia no válida.',
              ),
            ],
          ),
        ),
      );
      final result = await retry() as HealthCaptureRejected;
      expect(result.fieldMessages, {
        HealthField.quantity: 'Cantidad ficticia no válida.',
      });
      expect(service.submitCalls, hasLength(1));
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });

    test('(d) acuse rechazado con STATE_CONFLICT o PERMISSION_DENIED: '
        'rechazo conocido con su mensaje, termina sin reenvío', () async {
      for (final (code, message) in [
        ('STATE_CONFLICT', healthStateConflictMessage),
        ('PERMISSION_DENIED', healthDeniedMessage),
      ]) {
        await leaveInDoubt();
        service.lookupResults.add(
          healthReceipt(
            healthOperationOne,
            status: ApiReceiptStatus.rejected,
            resourceId: null,
            error: _receiptError(code),
          ),
        );
        final result = await retry() as HealthCaptureFailed;
        expect(result.kind, HealthFailureKind.knownRejection, reason: code);
        expect(result.message, same(message), reason: code);
        expect(captures.pendingFor(_account, _ranch), isEmpty, reason: code);
      }
      expect(service.order, ['submit', 'lookup', 'submit', 'lookup']);
    });

    test('(d) acuse rechazado sin error: rechazo conocido genérico', () async {
      await leaveInDoubt();
      service.lookupResults.add(
        healthReceipt(
          healthOperationOne,
          status: ApiReceiptStatus.rejected,
          resourceId: null,
        ),
      );
      final result = await retry() as HealthCaptureFailed;
      expect(result.kind, HealthFailureKind.knownRejection);
      expect(result.message.action, contains('No se registró nada'));
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });

    test('(d) acuse en conflicto: conflicto, termina sin reenvío', () async {
      for (final error in [null, _receiptError('VERSION_CONFLICT')]) {
        await leaveInDoubt();
        service.lookupResults.add(
          healthReceipt(
            healthOperationOne,
            status: ApiReceiptStatus.conflict,
            resourceId: null,
            error: error,
          ),
        );
        expect(await retry(), isA<HealthCaptureConflict>());
        expect(captures.pendingFor(_account, _ranch), isEmpty);
      }
      expect(service.submitCalls, hasLength(2));
    });

    test(
      'un 403 tras el 404 sobre una captura en duda la conserva en duda',
      () async {
        await leaveInDoubt();
        service.lookupResults.add(const ReceiptAbsent());
        service.submitResults.add(healthDenied);
        final result = await retry() as HealthCaptureFailed;
        expect(result.kind, HealthFailureKind.knownRejection);
        final pending = captures.pendingFor(_account, _ranch).single;
        expect(pending.inDoubt, isTrue);
        expect(pending.lastFailure, same(healthDenied));
        // El siguiente reintento vuelve a consultar primero.
        service.lookupResults.add(healthReceipt(healthOperationOne));
        expect(await retry(), isA<HealthCaptureAccepted>());
        expect(service.order, ['submit', 'lookup', 'submit', 'lookup']);
      },
    );
  });

  group('retry sin duda previa', () {
    test(
      '401/429: se conserva sin duda y retry reenvía sin consultar',
      () async {
        service.submitResults.add(healthNotProcessed);
        final first = await submit() as HealthCaptureFailed;
        expect(first.kind, HealthFailureKind.notProcessed);
        final pending = captures.pendingFor(_account, _ranch).single;
        expect(pending.inDoubt, isFalse);
        expect(pending.lastFailure, same(healthNotProcessed));

        final result = await retry();
        expect(result, isA<HealthCaptureAccepted>());
        expect(service.lookupCalls, isEmpty);
        expect(service.order, ['submit', 'submit']);
        expect(
          service.submitCalls[1].encodedBody,
          service.submitCalls[0].encodedBody,
        );
        expect(captures.pendingFor(_account, _ranch), isEmpty);
      },
    );

    test('un 403 sin duda previa termina la captura', () async {
      service.submitResults.add(healthDenied);
      await submit();
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });
  });

  group('tabla settles', () {
    const unavailable = HealthCaptureFailed(
      message: UserMessage(title: 'Sin acuse.', action: 'Espera.'),
      kind: HealthFailureKind.resultUnavailable,
    );
    final cases = <String, (HealthSubmitResult, bool, bool)>{
      // resultado: (respuesta, nunca en duda, en duda)
      '201/aceptada': (const HealthCaptureAccepted(), true, true),
      '202/en revisión': (const HealthCaptureUnderReview(), true, true),
      '400 de validación': (
        const HealthCaptureRejected(fieldMessages: {}),
        true,
        true,
      ),
      '409 de idempotencia': (
        const HealthCaptureConflict(message: idempotencyConflictMessage),
        true,
        true,
      ),
      '401/429': (healthNotProcessed, false, false),
      '403': (healthDenied, true, false),
      '409 de estado': (healthStateConflict, true, false),
      '5xx, transporte, fuera de contrato': (healthLostResponse, false, false),
      'acuse no disponible': (unavailable, false, false),
    };
    for (final MapEntry(:key, value: (result, fresh, doubt)) in cases.entries) {
      test(key, () {
        expect(
          PendingHealthCaptures.settles(result, inDoubt: false),
          fresh,
          reason: 'nunca en duda',
        );
        expect(
          PendingHealthCaptures.settles(result, inDoubt: true),
          doubt,
          reason: 'en duda',
        );
      });
    }
  });

  group('aislamiento por cuenta y rancho', () {
    test(
      'pendingFor no muestra capturas de otra cuenta ni de otro rancho',
      () async {
        await leaveInDoubt();
        service.submitResults.add(healthLostResponse);
        await submit(
          capture: batchCapture(ranchId: _otherRanch),
          operationId: healthOperationTwo,
        );
        service.submitResults.add(healthLostResponse);
        await submit(operationId: healthOperationThree, account: _otherAccount);

        expect(
          [
            for (final p in captures.pendingFor(_account, _ranch))
              p.operationId,
          ],
          [healthOperationOne],
        );
        expect(
          [
            for (final p in captures.pendingFor(_account, _otherRanch))
              p.operationId,
          ],
          [healthOperationTwo],
        );
        expect(
          [
            for (final p in captures.pendingFor(_otherAccount, _ranch))
              p.operationId,
          ],
          [healthOperationThree],
        );
        expect(captures.pendingFor(_otherAccount, _otherRanch), isEmpty);
        expect(
          captures.find(_otherAccount, _ranch, healthOperationOne),
          isNull,
        );
        expect(
          captures.find(_account, _otherRanch, healthOperationOne),
          isNull,
        );
        expect(captures.find(_account, _ranch, healthOperationOne), isNotNull);
      },
    );

    test('retry desde otra cuenta u otro rancho lanza StateError', () async {
      await leaveInDoubt();
      expect(() => retry(account: _otherAccount), throwsStateError);
      expect(() => retry(ranch: _otherRanch), throwsStateError);
      expect(() => retry(operationId: healthOperationTwo), throwsStateError);
      expect(service.lookupCalls, isEmpty);
      expect(service.submitCalls, hasLength(1));
    });

    test('la lista expuesta no se puede modificar', () async {
      await leaveInDoubt();
      final list = captures.pendingFor(_account, _ranch);
      expect(list.clear, throwsUnsupportedError);
      expect(captures.pendingFor(_account, _ranch), hasLength(1));
    });
  });

  group('capturas cerradas sin aplicarse (closedFor y dismiss)', () {
    ReceiptFound rejectedReceipt(String code) => healthReceipt(
      healthOperationOne,
      status: ApiReceiptStatus.rejected,
      resourceId: null,
      error: _receiptError(code),
    );

    test('acuse REJECTED tras quedar en duda: se conserva con su captura y '
        'su resultado hasta descartarla', () async {
      final capture = batchCapture();
      await leaveInDoubt(capture: capture);
      service.lookupResults.add(rejectedReceipt('STATE_CONFLICT'));
      final result = await retry();
      expect(captures.pendingFor(_account, _ranch), isEmpty);
      final closed = captures.closedFor(_account, _ranch).single;
      expect(closed.pending.capture, same(capture));
      expect(closed.pending.operationId, healthOperationOne);
      expect(closed.result, same(result));
      expect(
        (closed.result as HealthCaptureFailed).message,
        same(healthStateConflictMessage),
      );

      var notified = 0;
      captures.addListener(() => notified++);
      captures.dismiss(closed);
      expect(captures.closedFor(_account, _ranch), isEmpty);
      expect(notified, 1);
      // Descartar otra vez no cambia nada ni avisa.
      captures.dismiss(closed);
      expect(notified, 1);
    });

    test('rechazo de validación y conflicto tras estar pendientes también '
        'se conservan', () async {
      await leaveInDoubt();
      service.lookupResults.add(rejectedReceipt('VALIDATION_ERROR'));
      await retry();
      await leaveInDoubt(capture: batchCapture(quantity: '3'));
      // Otro identificador para no repetir el que sigue cerrado.
      service.lookupResults.add(
        healthReceipt(
          healthOperationOne,
          status: ApiReceiptStatus.conflict,
          resourceId: null,
        ),
      );
      await retry();
      final closed = captures.closedFor(_account, _ranch);
      expect(closed, hasLength(2));
      expect(closed[0].result, isA<HealthCaptureRejected>());
      expect(closed[1].result, isA<HealthCaptureConflict>());
    });

    test('401 en el primer envío y 400 en el reintento: se conserva', () async {
      service.submitResults
        ..add(healthNotProcessed)
        ..add(const HealthCaptureRejected(fieldMessages: {}));
      await submit();
      await retry();
      expect(captures.pendingFor(_account, _ranch), isEmpty);
      expect(
        captures.closedFor(_account, _ranch).single.result,
        isA<HealthCaptureRejected>(),
      );
    });

    test('un rechazo en el primer envío no se registra (lo maneja el '
        'formulario)', () async {
      for (final rejection in <HealthSubmitResult>[
        const HealthCaptureRejected(fieldMessages: {}),
        healthDenied,
        healthStateConflict,
        const HealthCaptureConflict(message: idempotencyConflictMessage),
      ]) {
        service.submitResults.add(rejection);
        await submit();
        expect(captures.pendingFor(_account, _ranch), isEmpty);
        expect(captures.closedFor(_account, _ranch), isEmpty);
      }
    });

    test('los éxitos no se registran, ni en el primer envío ni tras la '
        'duda', () async {
      await submit();
      await leaveInDoubt();
      service.lookupResults.add(healthReceipt(healthOperationOne));
      await retry();
      await leaveInDoubt();
      service.lookupResults.add(
        healthReceipt(healthOperationOne, status: ApiReceiptStatus.underReview),
      );
      await retry();
      expect(captures.closedFor(_account, _ranch), isEmpty);
    });

    test('aislado por cuenta y rancho', () async {
      await leaveInDoubt();
      service.lookupResults.add(rejectedReceipt('PERMISSION_DENIED'));
      await retry();
      expect(captures.closedFor(_account, _ranch), hasLength(1));
      expect(captures.closedFor(_otherAccount, _ranch), isEmpty);
      expect(captures.closedFor(_account, _otherRanch), isEmpty);
      expect(
        () => captures.closedFor(_account, _ranch).clear(),
        throwsUnsupportedError,
      );
    });
  });

  group('lote reenviado no aplica dos veces (servidor idempotente)', () {
    test('respuesta perdida con la solicitud aplicada, acuse 404 por una '
        'consulta adelantada y reenvío: una aplicación por incluido y '
        'ninguna para el excluido', () async {
      final server = FakeHealthServer()..loseNextResponse = true;
      service = FakeHealthService(server: server);
      final capture = batchCapture();
      final first = await submit(capture: capture) as HealthCaptureFailed;
      expect(first.outcomeUnknown, isTrue);
      expect(server.applyCount, {healthOperationOne: 1});

      // ADR-005: un 404 no demuestra que la petición previa no exista.
      service.lookupResults.add(const ReceiptAbsent());
      final result = await retry();
      expect(result, isA<HealthCaptureAccepted>());
      expect(service.order, ['submit', 'lookup', 'submit']);
      expect(server.received, 2);
      expect(server.applyCount, {healthOperationOne: 1});
      expect(server.treatmentsPerAnimal, {animalIdOne: 1, animalIdThree: 1});
      expect(server.treatmentsPerAnimal.containsKey(animalIdTwo), isFalse);
      expect(server.records[healthOperationOne]!.excluded, [animalIdTwo]);
      expect(captures.pendingFor(_account, _ranch), isEmpty);
    });

    test('solicitud perdida antes de llegar, acuse 404 y reenvío: se aplica '
        'una sola vez', () async {
      final server = FakeHealthServer()..dropNextRequest = true;
      service = FakeHealthService(server: server);
      await submit();
      expect(server.applyCount, isEmpty);
      final result = await retry();
      expect(result, isA<HealthCaptureAccepted>());
      expect(service.order, ['submit', 'lookup', 'submit']);
      expect(server.applyCount, {healthOperationOne: 1});
      expect(server.treatmentsPerAnimal, {animalIdOne: 1, animalIdThree: 1});
    });

    test('respuesta perdida con la solicitud aplicada y acuse existente: '
        'termina sin reenviar', () async {
      final server = FakeHealthServer()..loseNextResponse = true;
      service = FakeHealthService(server: server);
      await submit();
      expect(await retry(), isA<HealthCaptureAccepted>());
      expect(service.order, ['submit', 'lookup']);
      expect(server.received, 1);
      expect(server.applyCount, {healthOperationOne: 1});
    });

    test('el servidor ficticio da conflicto si el mismo id llega con otro '
        'cuerpo', () {
      final server = FakeHealthServer();
      server.receive(healthOperationOne, batchCapture());
      expect(
        server.receive(healthOperationOne, batchCapture(quantity: '3')),
        isA<HealthCaptureConflict>(),
      );
      expect(server.applyCount, {healthOperationOne: 1});
    });
  });
}

/// Servicio que lanza al enviar (y, si se pide, al consultar el acuse).
class _ThrowingService implements HealthService {
  _ThrowingService({this.lookupThrows = false});

  final bool lookupThrows;
  int submits = 0;

  @override
  Future<HealthTreatmentsResult> listTreatments({
    required String ranchId,
    required String animalId,
  }) => throw UnimplementedError();

  @override
  Future<HealthProductsResult> listProducts({String? name}) =>
      throw UnimplementedError();

  @override
  Future<ApplicatorsResult> loadApplicators({
    required String ranchId,
    required String accountId,
  }) => throw UnimplementedError();

  @override
  Future<HealthSubmitResult> submit({
    required String operationId,
    required HealthCapture capture,
  }) async {
    submits++;
    throw Exception('fallo ficticio al enviar');
  }

  @override
  Future<ReceiptLookupResult> lookupCapture(String operationId) async {
    if (lookupThrows) throw Exception('fallo ficticio al consultar');
    return const ReceiptAbsent();
  }
}

/// Servicio cuya consulta de acuse espera a [lookup].
class _SlowLookupService extends FakeHealthService {
  _SlowLookupService(this.lookup);

  final Future<ReceiptLookupResult> lookup;

  @override
  Future<ReceiptLookupResult> lookupCapture(String operationId) => lookup;
}
