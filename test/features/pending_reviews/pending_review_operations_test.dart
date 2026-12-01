// Registro de escrituras en línea sin resultado de «Pendientes del rancho»
// (MOB-018): resoluciones de posibles duplicados y cargas de fotografías
// (ADR-005, «Reintentos»; ADR-006).
//
// Un «reinicio del proceso» se modela con otro `PendingReviewOperations`
// sobre el mismo `MemoryPendingIntentStore`: la memoria del anterior se
// pierde (incluidos los bytes de las fotografías) y lo único que queda es lo
// guardado en el teléfono. Todos los datos son ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_operations.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import '../../support/fixtures.dart';
import '../../support/pending_intent_fakes.dart';
import '../../support/pending_review_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';

final DateTime _firstSent = DateTime.utc(2026, 11, 23, 16);

const UserMessage _fakeMessage = UserMessage(
  title: 'Título ficticio del servidor.',
  action: 'Acción ficticia del servidor.',
);

/// Respuesta de un envío que no se aplicó.
ReviewWriteFailed _failed(
  ReviewFailureKind kind, {
  int? status,
  String? code,
  bool acknowledged = false,
}) => ReviewWriteFailed(
  kind: kind,
  message: _fakeMessage,
  statusCode: status,
  code: code,
  acknowledged: acknowledged,
);

String _entryOf(String accountId) => pendingIntentEntry(
  kind: PendingReviewOperations.intentKind,
  accountId: accountId,
);

/// Operaciones guardadas de [accountId] en [store].
List<Map<String, Object?>> _storedOps(
  MemoryPendingIntentStore store,
  String accountId,
) {
  final json =
      jsonDecode(store.entries[_entryOf(accountId)]!) as Map<String, Object?>;
  return [
    for (final item in json['operations']! as List<Object?>)
      item! as Map<String, Object?>,
  ];
}

/// Deja correr las tareas pendientes (guardado, envío) sin completarlas
/// cuando esperan una compuerta.
Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Excepción ficticia que lanza el servicio cuando no debería.
final class _FakeServiceException implements Exception {
  const _FakeServiceException();
}

/// Doble que además registra el orden de envíos y consultas, permite
/// inspeccionar el teléfono justo al enviar y puede lanzar una excepción.
class _RecordingService extends FakePendingReviewService {
  final List<String> events = [];

  /// Se llama al empezar cada envío, antes de responder.
  void Function()? onSend;

  bool throwOnSend = false;
  bool throwOnLookup = false;

  @override
  Future<ReviewWriteResult> send(
    ReviewWrite write, {
    ProcessedEvidenceImage? image,
  }) async {
    events.add('envío');
    onSend?.call();
    if (throwOnSend) {
      sendCalls.add((write: write, image: image));
      throw const _FakeServiceException();
    }
    return super.send(write, image: image);
  }

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) async {
    events.add('consulta');
    if (throwOnLookup) {
      lookupCalls.add(operationId);
      throw const _FakeServiceException();
    }
    return super.lookupReceipt(operationId);
  }
}

final Set<PendingReviewOperations> _closed = {};

/// Registro nuevo sobre [store]; se descarta al terminar la prueba si la
/// prueba no lo descartó antes.
PendingReviewOperations _open(MemoryPendingIntentStore? store) {
  final ops = PendingReviewOperations(store: store, now: () => _firstSent);
  addTearDown(() {
    if (_closed.add(ops)) ops.dispose();
  });
  return ops;
}

/// Descarta [ops] como al cerrar el proceso.
void _close(PendingReviewOperations ops) {
  if (_closed.add(ops)) ops.dispose();
}

/// Abre y lee lo guardado de las cuentas indicadas.
Future<PendingReviewOperations> _ready(
  MemoryPendingIntentStore store, {
  List<String> accounts = const [_accountA],
}) async {
  final ops = _open(store);
  for (final account in accounts) {
    await ops.restore(account);
    expect(ops.restoreStateFor(account), PendingReviewRestoreState.ready);
  }
  return ops;
}

/// Primer envío con la respuesta perdida: la escritura queda en duda.
Future<void> _submitLost(
  PendingReviewOperations ops,
  FakePendingReviewService service,
  ReviewWrite write, {
  String accountId = _accountA,
  ProcessedEvidenceImage? image,
}) async {
  service.sendResults.add(lostReviewResponse);
  final result = await ops.submit(
    service,
    accountId: accountId,
    write: write,
    image: image,
  );
  expect(
    result,
    isA<ReviewWriteFailed>().having(
      (failure) => failure.kind,
      'kind',
      ReviewFailureKind.outcomeUnknown,
    ),
  );
  expect(ops.pendingOn(accountId, write.targetKey)?.inDoubt, isTrue);
}

Matcher _failedWith(ReviewFailureKind kind) =>
    isA<ReviewWriteFailed>().having((failure) => failure.kind, 'kind', kind);

void main() {
  tearDown(_closed.clear);

  group('Envío inicial', () {
    test('guarda la intención en duda en el teléfono antes de enviar y la '
        'retira con el resultado aplicado', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = _RecordingService();
      final write = testResolution();
      String? storedAtSend;
      service.onSend = () => storedAtSend = store.entries[_entryOf(_accountA)];
      service.sendGate = Completer<void>();
      service.sendResults.add(const ResolutionApplied());

      final future = ops.submit(service, accountId: _accountA, write: write);
      await _settle();

      // Al enviar, lo guardado ya existe y dice que está en duda.
      expect(storedAtSend, isNotNull);
      expect(service.sendCalls, hasLength(1));
      final stored = _storedOps(store, _accountA);
      expect(stored, hasLength(1));
      expect(stored.single['in_doubt'], isTrue);
      expect(stored.single['write'], write.toJson());
      expect(stored.single['first_sent_at'], _firstSent.toIso8601String());
      final atSend = jsonDecode(storedAtSend!) as Map<String, Object?>;
      expect(
        ((atSend['operations']! as List).single as Map)['in_doubt'],
        isTrue,
      );
      // Mientras está en vuelo la cuenta está ocupada.
      expect(ops.isBusy(_accountA), isTrue);
      expect(ops.inFlightTarget(_accountA), write.targetKey);
      expect(ops.canStart(_accountA, write.targetKey), isFalse);
      expect(ops.pendingOn(_accountA, write.targetKey), isNotNull);

      service.sendGate!.complete();
      final result = await future;

      expect(result, isA<ResolutionApplied>());
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
      expect(ops.isBusy(_accountA), isFalse);
      expect(ops.inFlightTarget(_accountA), isNull);
      expect(ops.canStart(_accountA, write.targetKey), isTrue);
    });

    test(
      'una fotografía guardada se retira y el teléfono suelta sus bytes',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = FakePendingReviewService();
        final image = testImage();
        final write = testUpload(image: image);
        service.sendGate = Completer<void>();
        service.sendResults.add(const EvidenceStored());

        final future = ops.submit(
          service,
          accountId: _accountA,
          write: write,
          image: image,
        );
        await _settle();
        expect(ops.hasImage(write.operationId), isTrue);
        service.sendGate!.complete();

        expect(await future, isA<EvidenceStored>());
        expect(service.sendCalls.single.write, same(write));
        expect(service.sendCalls.single.image?.hash, image.hash);
        expect(ops.hasImage(write.operationId), isFalse);
        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
        expect(store.entries, isEmpty);
      },
    );

    test('si no se puede guardar la intención no se envía nada y no queda '
        'pendiente', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService();
      store.failWrites = true;
      final write = testResolution();

      final result = await ops.submit(
        service,
        accountId: _accountA,
        write: write,
      );

      expect(result, _failedWith(ReviewFailureKind.notSent));
      expect(service.sendCalls, isEmpty);
      expect(service.lookupCalls, isEmpty);
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      expect(ops.pendingFor(_accountA, ranchId: ranchOne.id), isEmpty);
      expect(ops.isBusy(_accountA), isFalse);
      expect(ops.canStart(_accountA, write.targetKey), isTrue);
      expect(store.entries, isEmpty);
    });

    test('una fotografía que no se pudo guardar tampoco se envía ni conserva '
        'sus bytes', () async {
      final store = MemoryPendingIntentStore()..failWrites = true;
      final ops = _open(store);
      await ops.restore(_accountA);
      final service = FakePendingReviewService();
      final image = testImage();
      final write = testUpload(image: image);

      final result = await ops.submit(
        service,
        accountId: _accountA,
        write: write,
        image: image,
      );

      expect(result, _failedWith(ReviewFailureKind.notSent));
      expect(service.sendCalls, isEmpty);
      expect(ops.hasImage(write.operationId), isFalse);
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
    });

    test(
      'no inicia otra escritura sobre un destino que sigue sin resultado',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = FakePendingReviewService();
        await _submitLost(ops, service, testResolution());

        expect(ops.canStart(_accountA, testResolution().targetKey), isFalse);
        expect(
          () => ops.submit(
            service,
            accountId: _accountA,
            // Otra operación sobre la misma revisión.
            write: testResolution(operationId: operationIdTwo),
          ),
          throwsStateError,
        );
        expect(service.sendCalls, hasLength(1));
        expect(
          ops
              .pendingOn(_accountA, testResolution().targetKey)!
              .write
              .operationId,
          operationIdOne,
        );
      },
    );

    test(
      'no inicia otra escritura mientras la cuenta tiene un envío en curso',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = FakePendingReviewService()
          ..sendGate = Completer<void>()
          ..sendResults.add(const ResolutionApplied());
        final first = ops.submit(
          service,
          accountId: _accountA,
          write: testResolution(),
        );
        await _settle();

        final other = testResolution(
          operationId: operationIdTwo,
          reviewId: reviewIdTwo,
        );
        expect(ops.canStart(_accountA, other.targetKey), isFalse);
        expect(
          () => ops.submit(service, accountId: _accountA, write: other),
          throwsStateError,
        );
        expect(
          () => ops.resolve(
            service,
            accountId: _accountA,
            targetKey: testResolution().targetKey,
          ),
          throwsStateError,
        );

        service.sendGate!.complete();
        await first;
        expect(service.sendCalls, hasLength(1));
      },
    );

    test(
      'no inicia una escritura mientras no termina la lectura de lo guardado '
      'ni si la lectura falló',
      () async {
        final store = MemoryPendingIntentStore();
        final service = FakePendingReviewService();
        final write = testResolution();

        final notRead = _open(store);
        expect(
          notRead.restoreStateFor(_accountA),
          PendingReviewRestoreState.loading,
        );
        expect(notRead.canStart(_accountA, write.targetKey), isFalse);
        expect(
          () => notRead.submit(service, accountId: _accountA, write: write),
          throwsStateError,
        );

        store.failReads = true;
        final failed = _open(store);
        await failed.restore(_accountA);
        expect(
          failed.restoreStateFor(_accountA),
          PendingReviewRestoreState.failed,
        );
        expect(
          () => failed.submit(service, accountId: _accountA, write: write),
          throwsStateError,
        );
        expect(service.sendCalls, isEmpty);
        expect(store.writes, isEmpty);
      },
    );

    test('rechaza un operation_id que no es UUID versión 4', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService();

      for (final operationId in [
        'no-es-un-uuid',
        '',
        // Versión 1.
        'a3b4c5d6-0001-13a4-8fb6-000000000501',
      ]) {
        expect(
          () => ops.submit(
            service,
            accountId: _accountA,
            write: testResolution(operationId: operationId),
          ),
          throwsArgumentError,
          reason: operationId,
        );
      }
      expect(service.sendCalls, isEmpty);
      expect(store.writes, isEmpty);
      expect(ops.pendingFor(_accountA, ranchId: ranchOne.id), isEmpty);
    });

    test(
      'rechaza una carga sin imagen o con una imagen de otra huella',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = FakePendingReviewService();
        final write = testUpload();

        expect(
          () => ops.submit(service, accountId: _accountA, write: write),
          throwsArgumentError,
        );
        expect(
          () => ops.submit(
            service,
            accountId: _accountA,
            write: write,
            image: otherTestImage(),
          ),
          throwsArgumentError,
        );
        expect(service.sendCalls, isEmpty);
        expect(store.writes, isEmpty);
        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
        expect(ops.hasImage(write.operationId), isFalse);
      },
    );

    test('lo guardado no contiene los bytes de la fotografía, solo su '
        'identidad y su huella', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService();
      final image = testImage();
      final write = testUpload(image: image);
      await _submitLost(ops, service, write, image: image);

      final text = store.entries[_entryOf(_accountA)]!;
      expect(text.contains(base64Encode(image.bytes)), isFalse);
      expect(text.contains(base64Encode(testPngBytes)), isFalse);
      final stored = _storedOps(store, _accountA).single;
      expect(stored['write'], write.toJson());
      final storedWrite = stored['write']! as Map<String, Object?>;
      expect(storedWrite.keys.toSet(), {
        'kind',
        'operation_id',
        'ranch_id',
        'label',
        'file_id',
        'resource_id',
        'purpose',
        'sha256',
      });
      expect(storedWrite['sha256'], image.hash);
      expect(stored.keys.toSet(), {'write', 'first_sent_at', 'in_doubt'});
      // Ni rastro de los bytes en otra forma (lista de enteros).
      expect(text.length, lessThan(1000));
    });
  });

  group('Tabla de effectOf', () {
    const settle = ReviewWriteEffect.settle;
    const keep = ReviewWriteEffect.keep;
    const keepInDoubt = ReviewWriteEffect.keepInDoubt;
    const keepNotProcessed = ReviewWriteEffect.keepNotProcessed;

    // (fila, resultado, nunca en duda, ya en duda). La regla es la misma
    // para resoluciones y fotografías: effectOf no depende del tipo de
    // escritura.
    final rows =
        <
          ({
            String name,
            ReviewWriteResult result,
            ReviewWriteEffect never,
            ReviewWriteEffect doubt,
          })
        >[
          (
            name: '200 resolución aplicada',
            result: const ResolutionApplied(),
            never: settle,
            doubt: settle,
          ),
          (
            name: '201 fotografía guardada',
            result: const EvidenceStored(),
            never: settle,
            doubt: settle,
          ),
          (
            name: '400 VALIDATION_ERROR',
            result: const ReviewWriteRejected(fieldErrors: {}, general: []),
            never: settle,
            doubt: settle,
          ),
          for (final (status, code) in [
            (409, 'VERSION_CONFLICT'),
            (409, 'INVALID_STATE_TRANSITION'),
            (409, 'ANIMAL_FOLIO_CONFLICT'),
            (409, 'IDEMPOTENCY_CONFLICT'),
            (413, 'PAYLOAD_TOO_LARGE'),
            (415, 'UNSUPPORTED_MEDIA_TYPE'),
          ])
            (
              name: '$status $code',
              result: _failed(
                ReviewFailureKind.rejected,
                status: status,
                code: code,
              ),
              never: settle,
              doubt: settle,
            ),
          for (final status in [403, 404])
            (
              name: '$status con el acuse de la operación',
              result: _failed(
                ReviewFailureKind.rejected,
                status: status,
                acknowledged: true,
              ),
              never: settle,
              doubt: settle,
            ),
          for (final status in [403, 404])
            (
              name: '$status sin acuse',
              result: _failed(ReviewFailureKind.rejected, status: status),
              never: settle,
              doubt: keep,
            ),
          for (final status in [401, 429])
            (
              name: '$status no procesada',
              result: _failed(ReviewFailureKind.notProcessed, status: status),
              never: keepNotProcessed,
              doubt: keep,
            ),
          for (final status in [500, 503, null])
            (
              name: 'resultado desconocido (${status ?? 'transporte'})',
              result: _failed(ReviewFailureKind.outcomeUnknown, status: status),
              never: keepInDoubt,
              doubt: keep,
            ),
          for (final kind in [
            ReviewFailureKind.notSent,
            ReviewFailureKind.settledByReceipt,
            ReviewFailureKind.photoNeeded,
          ])
            (
              name: 'falla ${kind.name}',
              result: _failed(kind),
              never: settle,
              doubt: settle,
            ),
          for (final kind in [
            ReviewFailureKind.resultUnavailable,
            ReviewFailureKind.underReview,
          ])
            (
              name: 'falla ${kind.name}',
              result: _failed(kind),
              never: keep,
              doubt: keep,
            ),
        ];

    for (final row in rows) {
      test('${row.name}: nunca en duda y ya en duda', () {
        expect(
          PendingReviewOperations.effectOf(row.result, wasInDoubt: false),
          row.never,
          reason: 'nunca en duda',
        );
        expect(
          PendingReviewOperations.effectOf(row.result, wasInDoubt: true),
          row.doubt,
          reason: 'ya en duda',
        );
      });
    }
  });

  group('Resultado desconocido: se consulta primero el acuse', () {
    late MemoryPendingIntentStore store;
    late PendingReviewOperations ops;
    late _RecordingService service;

    setUp(() async {
      store = MemoryPendingIntentStore();
      ops = await _ready(store);
      service = _RecordingService();
    });

    test('la escritura queda pendiente, en duda, con su última respuesta y '
        'guardada como en duda', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);

      final pending = ops.pendingOn(_accountA, write.targetKey)!;
      expect(pending.inDoubt, isTrue);
      expect(pending.write, same(write));
      expect(pending.firstSentAt, _firstSent);
      expect(pending.lastFailure, same(lostReviewResponse));
      expect(ops.pendingFor(_accountA, ranchId: ranchOne.id), [pending]);
      expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
      expect(ops.isBusy(_accountA), isFalse);
      expect(ops.canStart(_accountA, write.targetKey), isFalse);
    });

    for (final status in [
      ApiReceiptStatus.confirmed,
      ApiReceiptStatus.evidencePending,
    ]) {
      test('acuse ${status.name}: la resolución se aplica por el acuse sin '
          'enviar de nuevo', () async {
        final write = testResolution();
        await _submitLost(ops, service, write);
        service.lookupResults.add(
          reviewReceipt(write.operationId, status: status),
        );

        final result = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );

        expect(
          result,
          isA<ResolutionApplied>().having(
            (applied) => applied.confirmedByReceipt,
            'confirmedByReceipt',
            isTrue,
          ),
        );
        expect(service.events, ['envío', 'consulta']);
        expect(service.lookupCalls, [write.operationId]);
        expect(service.sendCalls, hasLength(1));
        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
        expect(store.entries.containsKey(_entryOf(_accountA)), isFalse);
      });

      test(
        'acuse ${status.name}: la fotografía queda guardada por el acuse sin '
        'enviar de nuevo',
        () async {
          final image = testImage();
          final write = testUpload(image: image);
          await _submitLost(ops, service, write, image: image);
          service.lookupResults.add(
            reviewReceipt(write.operationId, status: status),
          );

          final result = await ops.resolve(
            service,
            accountId: _accountA,
            targetKey: write.targetKey,
          );

          expect(
            result,
            isA<EvidenceStored>().having(
              (stored) => stored.confirmedByReceipt,
              'confirmedByReceipt',
              isTrue,
            ),
          );
          expect(service.sendCalls, hasLength(1));
          expect(ops.pendingOn(_accountA, write.targetKey), isNull);
          expect(ops.hasImage(write.operationId), isFalse);
        },
      );
    }

    test('acuse rechazado con VALIDATION_ERROR: termina como rechazo con sus '
        'incidencias', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupResults.add(
        reviewReceipt(
          write.operationId,
          status: ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'VALIDATION_ERROR',
            message: 'Mensaje ficticio.',
            details: [
              ApiErrorDetail(
                field: 'motivo',
                code: 'TOO_SHORT',
                message: 'El motivo ficticio es muy corto.',
              ),
              ApiErrorDetail(
                field: null,
                code: 'INVALID',
                message: 'Incidencia general ficticia.',
              ),
            ],
          ),
        ),
      );

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      final rejected = result as ReviewWriteRejected;
      expect(rejected.fieldErrors, {
        'motivo': 'El motivo ficticio es muy corto.',
      });
      expect(rejected.general, ['Incidencia general ficticia.']);
      expect(service.sendCalls, hasLength(1));
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
    });

    test('acuse rechazado con otro código o sin error: termina como resuelto '
        'por el acuse', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupResults.add(
        reviewReceipt(
          write.operationId,
          status: ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'PERMISSION_DENIED',
            message: 'Mensaje ficticio.',
            details: [],
          ),
        ),
      );

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(
        result,
        isA<ReviewWriteFailed>()
            .having((f) => f.kind, 'kind', ReviewFailureKind.settledByReceipt)
            .having((f) => f.code, 'code', 'PERMISSION_DENIED')
            .having(
              (f) => f.message.title,
              'title',
              describeErrorCode('PERMISSION_DENIED').title,
            ),
      );
      expect(service.sendCalls, hasLength(1));
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);

      // Sin error conservado.
      final upload = testUpload();
      await _submitLost(ops, service, upload, image: testImage());
      service.lookupResults.add(
        reviewReceipt(upload.operationId, status: ApiReceiptStatus.rejected),
      );
      final second = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: upload.targetKey,
      );
      expect(
        second,
        isA<ReviewWriteFailed>()
            .having((f) => f.kind, 'kind', ReviewFailureKind.settledByReceipt)
            .having((f) => f.code, 'code', isNull),
      );
      expect(service.sendCalls, hasLength(2));
      expect(ops.pendingOn(_accountA, upload.targetKey), isNull);
    });

    test('acuse en conflicto: termina como resuelto por el acuse', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupResults.add(
        reviewReceipt(
          write.operationId,
          status: ApiReceiptStatus.conflict,
          error: const ReceiptError(
            code: 'IDEMPOTENCY_CONFLICT',
            message: 'Mensaje ficticio.',
            details: [],
          ),
        ),
      );

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(
        result,
        isA<ReviewWriteFailed>()
            .having((f) => f.kind, 'kind', ReviewFailureKind.settledByReceipt)
            .having((f) => f.code, 'code', 'IDEMPOTENCY_CONFLICT')
            .having(
              (f) => f.message.title,
              'title',
              describeErrorCode('IDEMPOTENCY_CONFLICT').title,
            ),
      );
      expect(service.sendCalls, hasLength(1));
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries, isEmpty);
    });

    test('acuse en revisión: se conserva en duda y no se envía', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupResults.add(
        reviewReceipt(write.operationId, status: ApiReceiptStatus.underReview),
      );

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(result, _failedWith(ReviewFailureKind.underReview));
      expect(service.sendCalls, hasLength(1));
      final pending = ops.pendingOn(_accountA, write.targetKey)!;
      expect(pending.inDoubt, isTrue);
      expect(pending.lastFailure?.kind, ReviewFailureKind.underReview);
      expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
    });

    test('acuse ausente (404): reenvía la MISMA operación, con el mismo '
        'contenido, y solo después de consultar', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupGate = Completer<void>();
      service.lookupResults.add(const ReceiptAbsent());
      service.sendResults.add(const ResolutionApplied());

      final future = ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );
      await _settle();
      // Mientras la consulta no responde, no se envía nada.
      expect(service.lookupCalls, [write.operationId]);
      expect(service.sendCalls, hasLength(1));
      expect(ops.isBusy(_accountA), isTrue);
      expect(ops.inFlightTarget(_accountA), write.targetKey);

      service.lookupGate!.complete();
      final result = await future;

      expect(result, isA<ResolutionApplied>());
      expect(service.events, ['envío', 'consulta', 'envío']);
      expect(service.sendCalls, hasLength(2));
      final resent = service.sendCalls[1].write;
      expect(resent.operationId, write.operationId);
      expect(resent.toJson(), write.toJson());
      expect((resent as DuplicateResolution).toBody(), write.toBody());
      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries, isEmpty);
    });

    test(
      'acuse ausente (404) de una fotografía: reenvía la misma operación con '
      'la misma imagen',
      () async {
        final image = testImage();
        final write = testUpload(image: image);
        await _submitLost(ops, service, write, image: image);
        service.lookupResults.add(const ReceiptAbsent());
        service.sendResults.add(const EvidenceStored());

        final result = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );

        expect(result, isA<EvidenceStored>());
        expect(service.events, ['envío', 'consulta', 'envío']);
        final resent = service.sendCalls[1];
        expect(resent.write.toJson(), write.toJson());
        expect((resent.write as EvidenceUpload).toFields(), write.toFields());
        expect(resent.image?.hash, image.hash);
        expect(resent.image?.bytes, image.bytes);
      },
    );

    test(
      'acuse ausente: antes de reenviar lo guardado sigue en duda',
      () async {
        final write = testResolution();
        await _submitLost(ops, service, write);
        service.lookupResults.add(const ReceiptAbsent());
        service.sendResults.add(const ResolutionApplied());
        Object? inDoubtAtResend;
        service.onSend = () =>
            inDoubtAtResend = _storedOps(store, _accountA).single['in_doubt'];

        await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );

        expect(inDoubtAtResend, isTrue);
      },
    );

    test('consulta fallida: se conserva en duda, no se envía nada y la '
        'siguiente vez se vuelve a consultar', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.lookupResults.add(
        const ReceiptLookupFailed(
          problem: ReceiptLookupProblem.unavailable,
          message: _fakeMessage,
          supportReference: 'req-ficticia-1',
        ),
      );

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(
        result,
        isA<ReviewWriteFailed>()
            .having((f) => f.kind, 'kind', ReviewFailureKind.resultUnavailable)
            .having(
              (f) => f.supportReference,
              'supportReference',
              'req-ficticia-1',
            ),
      );
      expect(service.sendCalls, hasLength(1));
      expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
      expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
      expect(ops.isBusy(_accountA), isFalse);

      service.lookupResults.add(reviewReceipt(write.operationId));
      final second = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );
      expect(second, isA<ResolutionApplied>());
      expect(service.lookupCalls, hasLength(2));
      expect(service.sendCalls, hasLength(1));
    });

    test('si el servicio lanza al consultar, cuenta como consulta fallida y no '
        'se envía nada', () async {
      final write = testResolution();
      await _submitLost(ops, service, write);
      service.throwOnLookup = true;

      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(result, _failedWith(ReviewFailureKind.resultUnavailable));
      expect(service.lookupCalls, hasLength(1));
      expect(service.sendCalls, hasLength(1));
      expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
      expect(ops.isBusy(_accountA), isFalse);
    });

    test('resolve sin escritura pendiente lanza StateError', () async {
      expect(
        () => ops.resolve(
          service,
          accountId: _accountA,
          targetKey: testResolution().targetKey,
        ),
        throwsStateError,
      );
      expect(service.events, isEmpty);
    });
  });

  group('Reenvío de una escritura en duda tras acuse ausente', () {
    late MemoryPendingIntentStore store;
    late PendingReviewOperations ops;
    late FakePendingReviewService service;

    setUp(() async {
      store = MemoryPendingIntentStore();
      ops = await _ready(store);
      service = FakePendingReviewService();
    });

    /// Deja [write] en duda y la retoma con acuse ausente y [resend] como
    /// respuesta del reenvío.
    Future<ReviewWriteResult> resendWith(
      ReviewWrite write,
      ReviewWriteResult resend, {
      ProcessedEvidenceImage? image,
    }) async {
      await _submitLost(ops, service, write, image: image);
      service.lookupResults.add(const ReceiptAbsent());
      service.sendResults.add(resend);
      final result = await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );
      expect(service.sendCalls, hasLength(2));
      return result;
    }

    for (final status in [403, 404]) {
      test('$status sin acuse: se conserva en duda y el siguiente intento '
          'vuelve a consultar', () async {
        final write = testResolution();
        final result = await resendWith(
          write,
          _failed(ReviewFailureKind.rejected, status: status),
        );

        expect(result, _failedWith(ReviewFailureKind.rejected));
        final pending = ops.pendingOn(_accountA, write.targetKey)!;
        expect(pending.inDoubt, isTrue);
        expect(pending.lastFailure?.statusCode, status);
        expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);

        service.lookupResults.add(reviewReceipt(write.operationId));
        final next = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );
        expect(next, isA<ResolutionApplied>());
        expect(service.lookupCalls, hasLength(2));
        expect(service.sendCalls, hasLength(2));
        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      });

      test('$status con el acuse de la operación: termina', () async {
        final write = testResolution();
        await resendWith(
          write,
          _failed(
            ReviewFailureKind.rejected,
            status: status,
            acknowledged: true,
          ),
        );

        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
        expect(store.entries, isEmpty);
      });
    }

    test('409: termina', () async {
      final write = testResolution();
      await resendWith(
        write,
        _failed(
          ReviewFailureKind.rejected,
          status: 409,
          code: 'VERSION_CONFLICT',
        ),
      );

      expect(ops.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries, isEmpty);
    });

    for (final status in [401, 429]) {
      test('$status: la resolución se conserva en duda', () async {
        final write = testResolution();
        await resendWith(
          write,
          _failed(ReviewFailureKind.notProcessed, status: status),
        );

        expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
        expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
      });

      test('$status: la fotografía se conserva en duda', () async {
        final image = testImage();
        final write = testUpload(image: image);
        await resendWith(
          write,
          _failed(ReviewFailureKind.notProcessed, status: status),
          image: image,
        );

        expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
        expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
        expect(ops.hasImage(write.operationId), isTrue);
      });
    }

    test('otra respuesta perdida: se conserva en duda con el mismo '
        'identificador', () async {
      final write = testResolution();
      await resendWith(write, lostReviewResponse);

      final pending = ops.pendingOn(_accountA, write.targetKey)!;
      expect(pending.inDoubt, isTrue);
      expect(pending.write.operationId, write.operationId);
      expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
    });
  });

  group('El servidor no procesó el primer envío (401/429)', () {
    late MemoryPendingIntentStore store;
    late PendingReviewOperations ops;
    late FakePendingReviewService service;

    setUp(() async {
      store = MemoryPendingIntentStore();
      ops = await _ready(store);
      service = FakePendingReviewService();
    });

    for (final status in [401, 429]) {
      test('$status: la fotografía se conserva SIN duda y se reenvía sin '
          'consultar el acuse, con la misma imagen', () async {
        final image = testImage();
        final write = testUpload(image: image);
        service.sendResults.add(
          _failed(ReviewFailureKind.notProcessed, status: status),
        );

        final first = await ops.submit(
          service,
          accountId: _accountA,
          write: write,
          image: image,
        );

        expect(first, _failedWith(ReviewFailureKind.notProcessed));
        final pending = ops.pendingOn(_accountA, write.targetKey)!;
        expect(pending.inDoubt, isFalse);
        expect(pending.lastFailure?.statusCode, status);
        // Se guardó en duda antes de enviar y se reescribió sin duda.
        expect(_storedOps(store, _accountA).single['in_doubt'], isFalse);
        final inDoubtFlags = [
          for (final text in store.writes)
            (((jsonDecode(text) as Map)['operations'] as List).single
                as Map)['in_doubt'],
        ];
        expect(inDoubtFlags, [true, false]);
        expect(ops.hasImage(write.operationId), isTrue);
        expect(ops.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isFalse);

        service.sendResults.add(const EvidenceStored());
        final second = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );

        expect(second, isA<EvidenceStored>());
        expect(service.lookupCalls, isEmpty);
        expect(service.sendCalls, hasLength(2));
        expect(service.sendCalls[1].write.toJson(), write.toJson());
        expect(service.sendCalls[1].image?.hash, image.hash);
        expect(ops.pendingOn(_accountA, write.targetKey), isNull);
        expect(ops.hasImage(write.operationId), isFalse);
        expect(store.entries, isEmpty);
      });

      test(
        '$status: la fotografía que vuelve a no procesarse sigue sin duda',
        () async {
          final image = testImage();
          final write = testUpload(image: image);
          service.sendResults
            ..add(_failed(ReviewFailureKind.notProcessed, status: status))
            ..add(_failed(ReviewFailureKind.notProcessed, status: status));

          await ops.submit(
            service,
            accountId: _accountA,
            write: write,
            image: image,
          );
          await ops.resolve(
            service,
            accountId: _accountA,
            targetKey: write.targetKey,
          );

          expect(service.lookupCalls, isEmpty);
          expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isFalse);
          expect(_storedOps(store, _accountA).single['in_doubt'], isFalse);
        },
      );

      test(
        '$status: la resolución se conserva SIN duda y se reenvía sin '
        'consultar el acuse, con el mismo identificador y contenido',
        () async {
          final write = testResolution();
          service.sendResults.add(
            _failed(ReviewFailureKind.notProcessed, status: status),
          );

          final first = await ops.submit(
            service,
            accountId: _accountA,
            write: write,
          );

          expect(first, _failedWith(ReviewFailureKind.notProcessed));
          final pending = ops.pendingOn(_accountA, write.targetKey)!;
          expect(pending.inDoubt, isFalse);
          expect(pending.write.toJson(), write.toJson());
          expect(pending.lastFailure?.statusCode, status);
          // No se puede empezar otra decisión sobre la misma captura.
          expect(ops.canStart(_accountA, write.targetKey), isFalse);
          // Se guardó en duda antes de enviar y se reescribió sin duda.
          expect(_storedOps(store, _accountA).single['in_doubt'], isFalse);
          expect(_storedOps(store, _accountA).single['write'], write.toJson());
          final inDoubtFlags = [
            for (final text in store.writes)
              (((jsonDecode(text) as Map)['operations'] as List).single
                  as Map)['in_doubt'],
          ];
          expect(inDoubtFlags, [true, false]);
          expect(
            ops.awaitsReturnCheck(_accountA, ranchId: ranchOne.id),
            isFalse,
          );

          service.sendResults.add(const ResolutionApplied());
          final second = await ops.resolve(
            service,
            accountId: _accountA,
            targetKey: write.targetKey,
          );

          expect(second, isA<ResolutionApplied>());
          expect(service.lookupCalls, isEmpty);
          expect(service.sendCalls, hasLength(2));
          expect(service.sendCalls[1].write.operationId, write.operationId);
          expect(service.sendCalls[1].write.toJson(), write.toJson());
          expect(ops.pendingOn(_accountA, write.targetKey), isNull);
          expect(ops.canStart(_accountA, write.targetKey), isTrue);
          expect(store.entries, isEmpty);
        },
      );

      test(
        '$status: la resolución que vuelve a no procesarse sigue sin duda',
        () async {
          final write = testResolution();
          service.sendResults
            ..add(_failed(ReviewFailureKind.notProcessed, status: status))
            ..add(_failed(ReviewFailureKind.notProcessed, status: status));

          await ops.submit(service, accountId: _accountA, write: write);
          final again = await ops.resolve(
            service,
            accountId: _accountA,
            targetKey: write.targetKey,
          );

          expect(again, _failedWith(ReviewFailureKind.notProcessed));
          expect(service.lookupCalls, isEmpty);
          expect(service.sendCalls, hasLength(2));
          expect(service.sendCalls[1].write.toJson(), write.toJson());
          expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isFalse);
          expect(_storedOps(store, _accountA).single['in_doubt'], isFalse);
        },
      );
    }
  });

  group('Reinicio del proceso', () {
    test('la intención guardada antes de enviar sobrevive al cierre con el '
        'envío en vuelo y reaparece en duda', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final service = FakePendingReviewService()..sendGate = Completer<void>();
      final write = testResolution();
      unawaited(
        before
            .submit(service, accountId: _accountA, write: write)
            .then((_) {}, onError: (_) {}),
      );
      await _settle();
      expect(service.sendCalls, hasLength(1));
      // El proceso termina sin respuesta.
      _close(before);

      final after = _open(store);
      await after.restore(_accountA);

      expect(after.restoreStateFor(_accountA), PendingReviewRestoreState.ready);
      final pending = after.pendingOn(_accountA, write.targetKey)!;
      expect(pending.inDoubt, isTrue);
      expect(pending.write.toJson(), write.toJson());
      expect(pending.firstSentAt, _firstSent);
      expect(pending.lastFailure, isNull);
      expect(after.canStart(_accountA, write.targetKey), isFalse);
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isTrue);
    });

    test('al volver se consulta el acuse una vez y uno encontrado se aplica '
        'sin enviar', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final write = testResolution();
      await _submitLost(before, FakePendingReviewService(), write);
      _close(before);

      final after = await _ready(store);
      final service = FakePendingReviewService();
      expect(after.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isTrue);
      service.lookupResults.add(reviewReceipt(write.operationId));

      final settled = await after.checkOnReturn(
        service,
        accountId: _accountA,
        ranchId: ranchOne.id,
      );

      expect(settled, hasLength(1));
      expect(settled.single.write.toJson(), write.toJson());
      expect(
        settled.single.result,
        isA<ResolutionApplied>().having(
          (applied) => applied.confirmedByReceipt,
          'confirmedByReceipt',
          isTrue,
        ),
      );
      expect(service.lookupCalls, [write.operationId]);
      expect(service.sendCalls, isEmpty);
      expect(after.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries, isEmpty);
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isFalse);
    });

    for (final (name, lookup) in <(String, ReceiptLookupResult)>[
      ('acuse ausente', const ReceiptAbsent()),
      ('consulta fallida', reviewLookupUnavailable),
    ]) {
      test('al volver con $name no se envía nada, sigue en duda y no se vuelve '
          'a consultar sola', () async {
        final store = MemoryPendingIntentStore();
        final before = await _ready(store);
        final write = testResolution();
        await _submitLost(before, FakePendingReviewService(), write);
        _close(before);

        final after = await _ready(store);
        final service = FakePendingReviewService();
        service.lookupResults.add(lookup);

        final settled = await after.checkOnReturn(
          service,
          accountId: _accountA,
          ranchId: ranchOne.id,
        );

        expect(settled, isEmpty);
        expect(service.lookupCalls, [write.operationId]);
        expect(service.sendCalls, isEmpty);
        expect(after.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
        expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);
        expect(after.isBusy(_accountA), isFalse);
        expect(
          after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id),
          isFalse,
        );
        final again = await after.checkOnReturn(
          service,
          accountId: _accountA,
          ranchId: ranchOne.id,
        );
        expect(again, isEmpty);
        expect(service.lookupCalls, hasLength(1));
      });
    }

    test('al volver solo se consultan las del rancho activo', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final write = testResolution(ranchId: ranchTwo.id);
      await _submitLost(before, FakePendingReviewService(), write);
      _close(before);

      final after = await _ready(store);
      final service = FakePendingReviewService();

      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isFalse);
      final settled = await after.checkOnReturn(
        service,
        accountId: _accountA,
        ranchId: ranchOne.id,
      );
      expect(settled, isEmpty);
      expect(service.lookupCalls, isEmpty);
      expect(after.pendingFor(_accountA, ranchId: ranchOne.id), isEmpty);
      expect(after.pendingFor(_accountA, ranchId: ranchTwo.id), hasLength(1));
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchTwo.id), isTrue);
    });

    test('una resolución recuperada con acuse ausente reenvía la misma '
        'operación', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final write = testResolution();
      await _submitLost(before, FakePendingReviewService(), write);
      _close(before);

      final after = await _ready(store);
      final service = _RecordingService()
        ..lookupResults.add(const ReceiptAbsent())
        ..sendResults.add(const ResolutionApplied());

      final result = await after.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(result, isA<ResolutionApplied>());
      expect(service.events, ['consulta', 'envío']);
      final resent = service.sendCalls.single.write as DuplicateResolution;
      expect(resent.operationId, write.operationId);
      expect(resent.toBody(), write.toBody());
      expect(resent.toJson(), write.toJson());
      expect(store.entries, isEmpty);
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isFalse);
    });

    test('una fotografía recuperada sin bytes y con acuse ausente termina '
        'pidiendo la fotografía, sin enviar', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final image = testImage();
      final write = testUpload(image: image);
      await _submitLost(
        before,
        FakePendingReviewService(),
        write,
        image: image,
      );
      _close(before);

      final after = await _ready(store);
      expect(after.hasImage(write.operationId), isFalse);
      final service = _RecordingService()
        ..lookupResults.add(const ReceiptAbsent());

      final result = await after.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(result, _failedWith(ReviewFailureKind.photoNeeded));
      expect(service.events, ['consulta']);
      expect(service.sendCalls, isEmpty);
      expect(after.pendingOn(_accountA, write.targetKey), isNull);
      expect(store.entries, isEmpty);
    });

    test('una fotografía recuperada sin bytes con acuse confirmado queda '
        'guardada por el acuse', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final image = testImage();
      final write = testUpload(image: image);
      await _submitLost(
        before,
        FakePendingReviewService(),
        write,
        image: image,
      );
      _close(before);

      final after = await _ready(store);
      final service = FakePendingReviewService()
        ..lookupResults.add(reviewReceipt(write.operationId));

      final result = await after.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(
        result,
        isA<EvidenceStored>().having(
          (stored) => stored.confirmedByReceipt,
          'confirmedByReceipt',
          isTrue,
        ),
      );
      expect(service.sendCalls, isEmpty);
      expect(after.pendingOn(_accountA, write.targetKey), isNull);
    });

    test(
      'una fotografía no procesada recuperada no se consulta al volver',
      () async {
        final store = MemoryPendingIntentStore();
        final before = await _ready(store);
        final image = testImage();
        final write = testUpload(image: image);
        final first = FakePendingReviewService()
          ..sendResults.add(
            _failed(ReviewFailureKind.notProcessed, status: 429),
          );
        await before.submit(
          first,
          accountId: _accountA,
          write: write,
          image: image,
        );
        _close(before);

        final after = await _ready(store);
        final pending = after.pendingOn(_accountA, write.targetKey)!;
        expect(pending.inDoubt, isFalse);
        expect(
          after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id),
          isFalse,
        );
        final service = FakePendingReviewService();
        expect(
          await after.checkOnReturn(
            service,
            accountId: _accountA,
            ranchId: ranchOne.id,
          ),
          isEmpty,
        );
        expect(service.lookupCalls, isEmpty);
      },
    );

    test('una resolución no procesada recuperada sigue sin duda y no se '
        'consulta al volver', () async {
      final store = MemoryPendingIntentStore();
      final before = await _ready(store);
      final write = testResolution();
      final first = FakePendingReviewService()
        ..sendResults.add(_failed(ReviewFailureKind.notProcessed, status: 401));
      await before.submit(first, accountId: _accountA, write: write);
      _close(before);

      final after = await _ready(store);
      final pending = after.pendingOn(_accountA, write.targetKey)!;
      expect(pending.inDoubt, isFalse);
      expect(pending.write.toJson(), write.toJson());
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isFalse);
      final service = FakePendingReviewService();
      expect(
        await after.checkOnReturn(
          service,
          accountId: _accountA,
          ranchId: ranchOne.id,
        ),
        isEmpty,
      );
      expect(service.lookupCalls, isEmpty);
      expect(service.sendCalls, isEmpty);
    });
  });

  group('Aislamiento por cuenta y por rancho', () {
    test('lo de una cuenta no aparece en otra', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store, accounts: [_accountA, _accountB]);
      final write = testResolution();
      await _submitLost(ops, FakePendingReviewService(), write);

      expect(ops.pendingFor(_accountB, ranchId: ranchOne.id), isEmpty);
      expect(ops.pendingOn(_accountB, write.targetKey), isNull);
      expect(ops.canStart(_accountB, write.targetKey), isTrue);
      expect(ops.awaitsReturnCheck(_accountB, ranchId: ranchOne.id), isFalse);
      expect(store.entries.containsKey(_entryOf(_accountB)), isFalse);
      expect(
        () => ops.resolve(
          FakePendingReviewService(),
          accountId: _accountB,
          targetKey: write.targetKey,
        ),
        throwsStateError,
      );

      // Tras reiniciar, tampoco.
      _close(ops);
      final after = await _ready(store, accounts: [_accountA, _accountB]);
      expect(after.pendingFor(_accountB, ranchId: ranchOne.id), isEmpty);
      expect(after.pendingFor(_accountA, ranchId: ranchOne.id), hasLength(1));
    });

    test('pendingFor filtra por rancho y conserva el orden', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService();
      final one = testResolution();
      final two = testResolution(
        operationId: operationIdTwo,
        reviewId: reviewIdTwo,
        ranchId: ranchTwo.id,
      );
      final photo = testUpload(
        operationId: 'c5d6e7f8-0001-45c6-81d8-000000000701',
      );
      await _submitLost(ops, service, one);
      await _submitLost(ops, service, two);
      await _submitLost(ops, service, photo, image: testImage());

      expect(
        [
          for (final p in ops.pendingFor(_accountA, ranchId: ranchOne.id))
            p.write.operationId,
        ],
        [one.operationId, photo.operationId],
      );
      expect(
        [
          for (final p in ops.pendingFor(_accountA, ranchId: ranchTwo.id))
            p.write.operationId,
        ],
        [two.operationId],
      );
    });

    test(
      'una sola escritura en vuelo por cuenta; otra cuenta no se bloquea',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store, accounts: [_accountA, _accountB]);
        final gated = FakePendingReviewService()
          ..sendGate = Completer<void>()
          ..sendResults.add(const ResolutionApplied());
        final write = testResolution();
        final future = ops.submit(gated, accountId: _accountA, write: write);
        await _settle();

        expect(ops.isBusy(_accountA), isTrue);
        expect(ops.inFlightTarget(_accountA), write.targetKey);
        expect(ops.isBusy(_accountB), isFalse);
        expect(ops.inFlightTarget(_accountB), isNull);
        expect(ops.canStart(_accountB, write.targetKey), isTrue);

        final free = FakePendingReviewService()
          ..sendResults.add(const ResolutionApplied());
        final resultB = await ops.submit(
          free,
          accountId: _accountB,
          write: write,
        );
        expect(resultB, isA<ResolutionApplied>());
        expect(ops.isBusy(_accountA), isTrue);

        gated.sendGate!.complete();
        await future;
        expect(ops.isBusy(_accountA), isFalse);
      },
    );
  });

  group('Lectura de lo guardado', () {
    test(
      'si la lectura falla no se puede iniciar nada y reintentar funciona',
      () async {
        final store = MemoryPendingIntentStore();
        final before = await _ready(store);
        final write = testResolution();
        await _submitLost(before, FakePendingReviewService(), write);
        _close(before);

        store.failReads = true;
        final ops = _open(store);
        await ops.restore(_accountA);
        final other = testResolution(
          operationId: operationIdTwo,
          reviewId: reviewIdTwo,
        );

        expect(
          ops.restoreStateFor(_accountA),
          PendingReviewRestoreState.failed,
        );
        expect(ops.canStart(_accountA, other.targetKey), isFalse);
        expect(ops.pendingFor(_accountA, ranchId: ranchOne.id), isEmpty);
        expect(store.entries.containsKey(_entryOf(_accountA)), isTrue);

        store.failReads = false;
        await ops.restore(_accountA);
        expect(ops.restoreStateFor(_accountA), PendingReviewRestoreState.ready);
        expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
        expect(ops.canStart(_accountA, other.targetKey), isTrue);
      },
    );

    test('restore no vuelve a leer una cuenta ya leída', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      store.failReads = true;
      await ops.restore(_accountA);
      expect(ops.restoreStateFor(_accountA), PendingReviewRestoreState.ready);
    });

    final validOperation = {
      'write': testResolution().toJson(),
      'first_sent_at': _firstSent.toIso8601String(),
      'in_doubt': true,
    };
    for (final (name, text) in <(String, String)>[
      ('ilegible', 'esto no es JSON {'),
      ('que no es un objeto', '[1, 2, 3]'),
      (
        'de otra cuenta',
        jsonEncode({
          'format': 1,
          'account_id': _accountB,
          'operations': [validOperation],
        }),
      ),
      (
        'de otro formato',
        jsonEncode({
          'format': 2,
          'account_id': _accountA,
          'operations': [validOperation],
        }),
      ),
      (
        'con una operación incompleta',
        jsonEncode({
          'format': 1,
          'account_id': _accountA,
          'operations': [
            {'write': testResolution().toJson(), 'in_doubt': true},
          ],
        }),
      ),
      (
        'con una escritura de otro tipo',
        jsonEncode({
          'format': 1,
          'account_id': _accountA,
          'operations': [
            {
              ...validOperation,
              'write': {...testResolution().toJson(), 'kind': 'otro_tipo'},
            },
          ],
        }),
      ),
    ]) {
      test('una entrada $name deja la lectura fallida y no se borra', () async {
        final store = MemoryPendingIntentStore();
        store.entries[_entryOf(_accountA)] = text;
        final ops = _open(store);

        await ops.restore(_accountA);

        expect(
          ops.restoreStateFor(_accountA),
          PendingReviewRestoreState.failed,
        );
        expect(ops.canStart(_accountA, testResolution().targetKey), isFalse);
        expect(store.entries[_entryOf(_accountA)], text);
        expect(store.writes, isEmpty);
        expect(
          () => ops.submit(
            FakePendingReviewService(),
            accountId: _accountA,
            write: testResolution(),
          ),
          throwsStateError,
        );
      });
    }

    test('una entrada válida se lee tal como se guardó', () async {
      final store = MemoryPendingIntentStore();
      store.entries[_entryOf(_accountA)] = jsonEncode({
        'format': 1,
        'account_id': _accountA,
        'operations': [validOperation],
      });
      final ops = _open(store);

      await ops.restore(_accountA);

      expect(ops.restoreStateFor(_accountA), PendingReviewRestoreState.ready);
      final pending = ops.pendingOn(_accountA, testResolution().targetKey)!;
      expect(pending.inDoubt, isTrue);
      expect(pending.write.toJson(), testResolution().toJson());
    });

    test('sin almacén vive en memoria y siempre está lista', () async {
      final ops = _open(null);
      expect(ops.restoreStateFor(_accountA), PendingReviewRestoreState.ready);
      final service = FakePendingReviewService()
        ..sendResults.add(lostReviewResponse);
      await ops.submit(service, accountId: _accountA, write: testResolution());
      expect(
        ops.pendingOn(_accountA, testResolution().targetKey)?.inDoubt,
        isTrue,
      );
    });
  });

  group('Fallos inesperados del servicio', () {
    test(
      'si el servicio lanza al enviar, queda en duda y la cuenta se libera',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = _RecordingService()..throwOnSend = true;
        final write = testResolution();

        final result = await ops.submit(
          service,
          accountId: _accountA,
          write: write,
        );

        expect(result, _failedWith(ReviewFailureKind.outcomeUnknown));
        expect(ops.isBusy(_accountA), isFalse);
        expect(ops.inFlightTarget(_accountA), isNull);
        final pending = ops.pendingOn(_accountA, write.targetKey)!;
        expect(pending.inDoubt, isTrue);
        expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);

        // Retomarla consulta el acuse primero.
        service.throwOnSend = false;
        service.lookupResults.add(reviewReceipt(write.operationId));
        final next = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );
        expect(next, isA<ResolutionApplied>());
        expect(service.events, ['envío', 'consulta']);
      },
    );

    test(
      'si el servicio lanza en el reenvío tras acuse ausente, sigue en duda',
      () async {
        final store = MemoryPendingIntentStore();
        final ops = await _ready(store);
        final service = _RecordingService();
        final write = testResolution();
        await _submitLost(ops, service, write);
        service
          ..throwOnSend = true
          ..lookupResults.add(const ReceiptAbsent());

        final result = await ops.resolve(
          service,
          accountId: _accountA,
          targetKey: write.targetKey,
        );

        expect(result, _failedWith(ReviewFailureKind.outcomeUnknown));
        expect(ops.isBusy(_accountA), isFalse);
        expect(ops.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
      },
    );
  });

  group('Tras dispose', () {
    test('una respuesta que llega después no notifica ni escribe', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService()
        ..sendGate = Completer<void>()
        ..sendResults.add(lostReviewResponse);
      var notifications = 0;
      ops.addListener(() => notifications++);
      final write = testResolution();

      final future = ops.submit(service, accountId: _accountA, write: write);
      await _settle();
      final writesBefore = store.writes.length;
      final storedBefore = store.entries[_entryOf(_accountA)];
      final notificationsBefore = notifications;
      expect(notificationsBefore, greaterThan(0));

      _close(ops);
      service.sendGate!.complete();
      await future;

      expect(notifications, notificationsBefore);
      expect(store.writes, hasLength(writesBefore));
      expect(store.entries[_entryOf(_accountA)], storedBefore);
    });

    test('si se descarta mientras guarda la intención, no envía y lo guardado '
        'queda en duda para el siguiente proceso', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final service = FakePendingReviewService()
        ..sendResults.add(const ResolutionApplied());
      final write = testResolution();

      final future = ops.submit(service, accountId: _accountA, write: write);
      _close(ops);
      final result = await future;

      expect(service.sendCalls, isEmpty);
      expect(result, _failedWith(ReviewFailureKind.resultUnavailable));
      expect(_storedOps(store, _accountA).single['in_doubt'], isTrue);

      final after = await _ready(store);
      expect(after.pendingOn(_accountA, write.targetKey)?.inDoubt, isTrue);
      expect(after.awaitsReturnCheck(_accountA, ranchId: ranchOne.id), isTrue);
    });

    test('tras dispose resolve no envía nada', () async {
      final store = MemoryPendingIntentStore();
      final ops = await _ready(store);
      final write = testResolution();
      await _submitLost(ops, FakePendingReviewService(), write);
      final writesBefore = store.writes.length;
      final service = FakePendingReviewService()
        ..lookupResults.add(const ReceiptAbsent())
        ..sendResults.add(const ResolutionApplied());

      _close(ops);
      await ops.resolve(
        service,
        accountId: _accountA,
        targetKey: write.targetKey,
      );

      expect(service.sendCalls, isEmpty);
      expect(store.writes, hasLength(writesBefore));
    });
  });
}
