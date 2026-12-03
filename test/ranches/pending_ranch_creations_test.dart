// Altas de rancho sin resultado conocido (ADR-005).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';

import '../support/ranch_fakes.dart';
import '../support/pending_intent_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';

const _unknown = RanchCreationFailed(
  message: UserMessage(title: 'Título ficticio.', action: 'Acción ficticia.'),
  kind: RanchCreationFailureKind.outcomeUnknown,
);

const _knownFailure = RanchCreationFailed(
  message: UserMessage(title: 'Título ficticio.', action: 'Acción ficticia.'),
  kind: RanchCreationFailureKind.knownRejection,
);

final _forbidden = RanchCreationFailed(
  message: describeErrorCode('PERMISSION_DENIED'),
  kind: RanchCreationFailureKind.knownRejection,
);

final _notFound = RanchCreationFailed(
  message: describeErrorCode('NOT_FOUND'),
  kind: RanchCreationFailureKind.knownRejection,
);

final _rateLimited = RanchCreationFailed(
  message: describeErrorCode('RATE_LIMITED'),
  kind: RanchCreationFailureKind.retryLater,
);

final _accessExpired = RanchCreationFailed(
  message: describeErrorCode('AUTHENTICATION_REQUIRED'),
  kind: RanchCreationFailureKind.retryLater,
);

/// Servicio que lanza una excepción, como no debería hacerlo.
final class _ThrowingRanchService implements RanchService {
  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async => throw Exception('fallo ficticio');

  @override
  Future<ReceiptLookupResult> lookupCreation(String operationId) async =>
      const ReceiptAbsent();
}

/// Servicio con un error de programación: lanza un [Error], no una
/// [Exception].
final class _ErrorRanchService implements RanchService {
  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async => throw UnsupportedError('error ficticio');

  @override
  Future<ReceiptLookupResult> lookupCreation(String operationId) async =>
      const ReceiptAbsent();
}

void main() {
  late PendingRanchCreations creations;
  final firstSent = DateTime.utc(2026, 11, 23, 16);

  setUp(() => creations = PendingRanchCreations(now: () => firstSent));
  tearDown(() => creations.dispose());

  test('un alta confirmada conserva su operación si no se pudo guardar el rancho para revalidación', () async {
    final store = MemoryPendingIntentStore();
    final service = FakeRanchService();
    final pending = PendingRanchCreations(
      store: store,
      rememberMembership: (account, ranch) async {
        expect(account, _accountA);
        expect(ranch, serverRanchId);
        expect(store.entries, isNotEmpty);
        throw Exception('Almacenamiento de sesión no disponible');
      },
    );
    addTearDown(pending.dispose);
    await pending.restore(_accountA);
    expect(
      await pending.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      ),
      isA<RanchCreated>(),
    );
    final operationId = service.calls.single.operationId;
    expect(pending.pendingFor(_accountA)?.operationId, operationId);
    final reopened = PendingRanchCreations(store: store);
    addTearDown(reopened.dispose);
    await reopened.restore(_accountA);
    expect(reopened.pendingFor(_accountA)?.operationId, operationId);
    expect(reopened.pendingFor(_accountA)?.inDoubt, isTrue);
    expect(service.calls, hasLength(1));
  });

  test('registra el alta antes de enviar, con su instante', () async {
    final service = FakeRanchService()
      ..pending = Completer<RanchCreationResult>();
    final waiting = service.pending!;
    final sending = creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    // Registrada en cuanto se pide, antes de que salga la solicitud.
    final pending = creations.pendingFor(_accountA)!;
    expect(service.calls, isEmpty);
    expect(pending.draft.name, newRanchName);
    expect(pending.firstSentAt, firstSent);
    expect(creations.inFlightFor(_accountA), isNotNull);
    await pumpEventQueue();
    expect(pending.operationId, service.calls.single.operationId);

    waiting.complete(createdFrom(pending.draft));
    expect(await sending, isA<RanchCreated>());
    expect(creations.pendingFor(_accountA), isNull);
    expect(creations.inFlightFor(_accountA), isNull);
  });

  test('con resultado desconocido se conserva y el reintento usa el mismo '
      'identificador y contenido', () async {
    final service = FakeRanchService()..results.addAll([_unknown, _unknown]);
    await creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    final pending = creations.pendingFor(_accountA)!;
    await creations.retry(service, accountId: _accountA);
    expect(identical(creations.pendingFor(_accountA), pending), isTrue);
    await creations.retry(service, accountId: _accountA);

    expect(service.calls, hasLength(3));
    for (final call in service.calls) {
      expect(call.operationId, pending.operationId);
      expect(identical(call.draft, pending.draft), isTrue);
    }
    expect(creations.pendingFor(_accountA), isNull);
  });

  for (final (label, result) in <(String, RanchCreationResult)>[
    ('rechazo de validación', const RanchRejected(fieldMessages: {})),
    ('otro rechazo conocido', _knownFailure),
    (
      'conflicto de idempotencia',
      RanchCreationConflict(message: describeErrorCode('IDEMPOTENCY_CONFLICT')),
    ),
  ]) {
    test('se retira con $label', () async {
      final service = FakeRanchService()..results.add(result);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect(creations.pendingFor(_accountA), isNull);
    });
  }

  test(
    'una excepción del servicio cuenta como resultado desconocido',
    () async {
      final result = await creations.create(
        _ThrowingRanchService(),
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect((result as RanchCreationFailed).outcomeUnknown, isTrue);
      expect(creations.pendingFor(_accountA), isNotNull);
      expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
    },
  );

  test('un Error del servicio no deja el alta «enviando»: se conserva en '
      'duda y se puede reintentar con el mismo identificador', () async {
    await expectLater(
      creations.create(
        _ErrorRanchService(),
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      ),
      throwsUnsupportedError,
    );
    expect(creations.inFlightFor(_accountA), isNull);
    final pending = creations.pendingFor(_accountA)!;
    expect(pending.inDoubt, isTrue);

    final service = FakeRanchService();
    expect(
      await creations.retry(service, accountId: _accountA),
      isA<RanchCreated>(),
    );
    expect(service.calls.single.operationId, pending.operationId);
    expect(identical(service.calls.single.draft, pending.draft), isTrue);
    expect(creations.pendingFor(_accountA), isNull);
  });

  group('Primer envío (el alta nunca estuvo en duda)', () {
    for (final (label, result) in [
      ('401', _accessExpired),
      ('429', _rateLimited),
    ]) {
      test('$label conserva el alta, sin marcarla en duda, y el reintento '
          'usa el mismo identificador y contenido', () async {
        final service = FakeRanchService()..results.add(result);
        await creations.create(
          service,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        final pending = creations.pendingFor(_accountA)!;
        expect(pending.inDoubt, isFalse);
        expect(pending.operationId, service.calls.single.operationId);

        await creations.retry(service, accountId: _accountA);
        expect(service.calls, hasLength(2));
        expect(service.calls[1].operationId, pending.operationId);
        expect(identical(service.calls[1].draft, pending.draft), isTrue);
        expect(creations.pendingFor(_accountA), isNull);
      });
    }

    test('403 retira el alta (rechazo conocido)', () async {
      final service = FakeRanchService()..results.add(_forbidden);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('429 y luego 403: nunca estuvo en duda, así que el 403 la '
        'retira', () async {
      final service = FakeRanchService()
        ..results.addAll([_rateLimited, _forbidden]);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      await creations.retry(service, accountId: _accountA);
      expect(creations.pendingFor(_accountA), isNull);
    });
  });

  group('Reintento de un alta que ya tuvo un resultado desconocido', () {
    Future<PendingRanchCreation> sendUnknownFirst(
      FakeRanchService service,
    ) async {
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      final pending = creations.pendingFor(_accountA)!;
      expect(pending.inDoubt, isTrue);
      return pending;
    }

    for (final (label, result) in [
      ('403', _forbidden),
      ('404', _notFound),
      ('401', _accessExpired),
      ('429', _rateLimited),
      ('otro resultado desconocido', _unknown),
    ]) {
      test('$label conserva el alta en duda con el mismo identificador y '
          'contenido', () async {
        final service = FakeRanchService()..results.addAll([_unknown, result]);
        final pending = await sendUnknownFirst(service);

        final answer = await creations.retry(service, accountId: _accountA);
        expect(answer, same(result));
        final kept = creations.pendingFor(_accountA)!;
        expect(kept.inDoubt, isTrue);
        expect(kept.operationId, pending.operationId);
        expect(identical(kept.draft, pending.draft), isTrue);
        expect(kept.firstSentAt, pending.firstSentAt);

        // El siguiente reintento sigue siendo la misma operación.
        await creations.retry(service, accountId: _accountA);
        expect(service.calls, hasLength(3));
        for (final call in service.calls) {
          expect(call.operationId, pending.operationId);
          expect(identical(call.draft, pending.draft), isTrue);
        }
        expect(creations.pendingFor(_accountA), isNull);
      });
    }

    test('la marca de duda no se borra con 429 ni con 403', () async {
      final service = FakeRanchService()
        ..results.addAll([_unknown, _rateLimited, _forbidden, _forbidden]);
      await sendUnknownFirst(service);
      for (var i = 0; i < 3; i++) {
        await creations.retry(service, accountId: _accountA);
        expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
      }
    });

    test('429 en el primer envío y luego tiempo agotado: queda en duda y un '
        '403 posterior ya no la retira', () async {
      final service = FakeRanchService()
        ..results.addAll([_rateLimited, _unknown, _forbidden]);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect(creations.pendingFor(_accountA)!.inDoubt, isFalse);
      await creations.retry(service, accountId: _accountA);
      expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
      await creations.retry(service, accountId: _accountA);
      expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
    });

    for (final (label, result) in <(String, RanchCreationResult)>[
      ('201', createdFrom(draftNamed(newRanchName))),
      ('400 VALIDATION_ERROR', const RanchRejected(fieldMessages: {})),
      (
        '409 IDEMPOTENCY_CONFLICT',
        RanchCreationConflict(
          message: describeErrorCode('IDEMPOTENCY_CONFLICT'),
        ),
      ),
    ]) {
      test('$label termina el alta', () async {
        final service = FakeRanchService()..results.addAll([_unknown, result]);
        await sendUnknownFirst(service);
        await creations.retry(service, accountId: _accountA);
        expect(creations.pendingFor(_accountA), isNull);
      });
    }
  });

  test('con un alta en duda no se puede empezar otra; sin ella no se puede '
      'reintentar', () async {
    final service = FakeRanchService()..results.add(_unknown);
    expect(
      () => creations.retry(service, accountId: _accountA),
      throwsStateError,
    );
    await creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    expect(
      () => creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed('Rancho Ficticio Distinto'),
      ),
      throwsStateError,
    );
    expect(service.calls, hasLength(1));
  });

  test('un envío en curso no admite otro reintento simultáneo', () async {
    final service = FakeRanchService()
      ..pending = Completer<RanchCreationResult>();
    final waiting = service.pending!;
    final sending = creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    expect(
      () => creations.retry(service, accountId: _accountA),
      throwsStateError,
    );
    waiting.complete(_unknown);
    await sending;
    expect(service.calls, hasLength(1));
  });

  test('cada cuenta tiene la suya y nunca ve la de otra', () async {
    final service = FakeRanchService()..results.addAll([_unknown, _unknown]);
    await creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed('Rancho Ficticio A'),
    );
    expect(creations.pendingFor(_accountB), isNull);
    await creations.create(
      service,
      accountId: _accountB,
      draft: draftNamed('Rancho Ficticio B'),
    );
    expect(creations.pendingFor(_accountA)!.draft.name, 'Rancho Ficticio A');
    expect(creations.pendingFor(_accountB)!.draft.name, 'Rancho Ficticio B');
    expect(
      creations.pendingFor(_accountA)!.operationId,
      isNot(creations.pendingFor(_accountB)!.operationId),
    );
  });

  test('notifica al registrar y al conocer el resultado', () async {
    var notifications = 0;
    creations.addListener(() => notifications++);
    await creations.create(
      FakeRanchService(),
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    expect(notifications, 2);
  });
}
