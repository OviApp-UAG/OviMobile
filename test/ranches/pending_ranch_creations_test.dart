// Altas de rancho sin resultado conocido (ADR-005).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';

import '../support/ranch_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';

const _unknown = RanchCreationFailed(
  message: UserMessage(title: 'Título ficticio.', action: 'Acción ficticia.'),
  outcomeUnknown: true,
);

const _knownFailure = RanchCreationFailed(
  message: UserMessage(title: 'Título ficticio.', action: 'Acción ficticia.'),
  outcomeUnknown: false,
);

/// Servicio que lanza una excepción, como no debería hacerlo.
final class _ThrowingRanchService implements RanchService {
  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async => throw Exception('fallo ficticio');
}

void main() {
  late PendingRanchCreations creations;
  final firstSent = DateTime.utc(2026, 11, 23, 16);

  setUp(() => creations = PendingRanchCreations(now: () => firstSent));
  tearDown(() => creations.dispose());

  test('registra el alta antes de enviar, con su instante', () async {
    final service = FakeRanchService()
      ..pending = Completer<RanchCreationResult>();
    final waiting = service.pending!;
    final sending = creations.create(
      service,
      accountId: _accountA,
      draft: draftNamed(newRanchName),
    );
    final pending = creations.pendingFor(_accountA)!;
    expect(pending.operationId, service.calls.single.operationId);
    expect(pending.draft.name, newRanchName);
    expect(pending.firstSentAt, firstSent);
    expect(creations.inFlightFor(_accountA), isNotNull);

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
    },
  );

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
