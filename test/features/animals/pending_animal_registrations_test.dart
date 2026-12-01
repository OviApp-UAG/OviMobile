// Altas de animales con resultado desconocido (ADR-005): mismo
// operation_id y contenido al reintentar, bloqueo por folio normalizado en
// el mismo rancho, separación por cuenta y rancho, retiro solo con
// resultado conocido.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/pending_animal_registrations.dart';

import '../../support/animal_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';
const _ranchA = 'rancho-ficticio-a';
const _ranchB = 'rancho-ficticio-b';

const _unknown = AnimalRegistrationFailed(
  message: UserMessageFixture.timeout,
  kind: AnimalRegistrationFailureKind.outcomeUnknown,
);

const _forbidden = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'No tienes permiso para esta acción en el rancho activo.',
    action: 'Si lo necesitas, pide al dueño del rancho que te lo conceda.',
  ),
  kind: AnimalRegistrationFailureKind.knownRejection,
);

const _unauthorized = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'Tu acceso ya no es válido.',
    action: 'Vuelve a iniciar sesión para continuar.',
  ),
  kind: AnimalRegistrationFailureKind.notProcessed,
);

const _rateLimited = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'Se hicieron demasiadas solicitudes en poco tiempo.',
    action: 'Espera unos minutos antes de intentar de nuevo.',
  ),
  kind: AnimalRegistrationFailureKind.notProcessed,
);

void main() {
  late FakeAnimalService service;
  late PendingAnimalRegistrations pending;

  setUp(() {
    service = FakeAnimalService();
    pending = PendingAnimalRegistrations(
      now: () => DateTime.utc(2026, 11, 23, 18),
    );
  });
  tearDown(() => pending.dispose());

  Future<AnimalRegistrationResult> start({
    String account = _accountA,
    String ranch = _ranchA,
    AnimalRegistrationDraft? draft,
  }) => pending.register(
    service,
    accountId: account,
    ranchId: ranch,
    draft: draft ?? completeDraft(),
  );

  test('se registra antes de enviar y conserva identificador y contenido '
      'al reintentar', () async {
    service.registerResults.add(_unknown);
    final draft = completeDraft();
    final sending = start(draft: draft);
    final item = pending.pendingFor(_accountA, _ranchA).single;
    expect(item.draft, same(draft));
    expect(pending.inFlight(item.operationId), isNotNull);
    expect(await sending, _unknown);

    expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
    expect(pending.inFlight(item.operationId), isNull);

    service.registerResults.add(_unknown);
    await pending.retry(
      service,
      accountId: _accountA,
      ranchId: _ranchA,
      operationId: item.operationId,
    );
    await pending.retry(
      service,
      accountId: _accountA,
      ranchId: _ranchA,
      operationId: item.operationId,
    );
    expect(service.registerCalls, hasLength(3));
    for (final call in service.registerCalls) {
      expect(call.operationId, item.operationId);
      expect(call.draft, same(draft));
      expect(call.ranchId, _ranchA);
      expect(call.responsibleId, _accountA);
    }
    // El tercer envío creó el animal: se retira.
    expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
  });

  test('cada alta nueva usa un identificador UUID v4 nuevo', () async {
    await start(draft: completeDraft(folio: 'OV-1'));
    await start(draft: completeDraft(folio: 'OV-2'));
    final ids = service.registerCalls.map((call) => call.operationId).toSet();
    expect(ids, hasLength(2));
    for (final id in ids) {
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ).hasMatch(id),
        isTrue,
      );
    }
  });

  test(
    'el folio normalizado en duda bloquea otra alta en el mismo rancho',
    () async {
      service.registerResults.add(_unknown);
      await start(draft: completeDraft(folio: 'ABC-1'));
      expect(
        pending.folioAwaitingResult(_accountA, _ranchA, ' abc-1 '),
        isTrue,
      );
      expect(
        () => start(draft: completeDraft(folio: 'abc-1')),
        throwsA(isA<FolioAwaitingResult>()),
      );
      // Otro folio en el mismo rancho sí.
      expect(
        await start(draft: completeDraft(folio: 'ABC-2')),
        isA<AnimalRegistered>(),
      );
      // El mismo folio en otro rancho sí (A-04).
      expect(
        await start(
          ranch: _ranchB,
          draft: completeDraft(folio: 'ABC-1'),
        ),
        isA<AnimalRegistered>(),
      );
    },
  );

  test('un envío en curso también bloquea su folio', () async {
    final completer = Completer<AnimalRegistrationResult>();
    service.pendingRegistration = completer;
    final sending = start(draft: completeDraft(folio: 'OV-9'));
    expect(
      () => start(draft: completeDraft(folio: 'ov-9')),
      throwsA(isA<FolioAwaitingResult>()),
    );
    final operationId = pending
        .pendingFor(_accountA, _ranchA)
        .single
        .operationId;
    expect(
      () => pending.retry(
        service,
        accountId: _accountA,
        ranchId: _ranchA,
        operationId: operationId,
      ),
      throwsStateError,
    );
    completer.complete(_unknown);
    await sending;
  });

  test('separa por cuenta y por rancho', () async {
    service.registerResults.add(_unknown);
    await start();
    final item = pending.pendingFor(_accountA, _ranchA).single;
    expect(pending.pendingFor(_accountB, _ranchA), isEmpty);
    expect(pending.pendingFor(_accountA, _ranchB), isEmpty);
    expect(pending.find(_accountB, _ranchA, item.operationId), isNull);
    expect(pending.find(_accountA, _ranchB, item.operationId), isNull);
    expect(pending.folioAwaitingResult(_accountB, _ranchA, 'OV-010'), isFalse);
    expect(
      () => pending.retry(
        service,
        accountId: _accountB,
        ranchId: _ranchA,
        operationId: item.operationId,
      ),
      throwsStateError,
    );
    expect(
      () => pending.retry(
        service,
        accountId: _accountA,
        ranchId: _ranchB,
        operationId: item.operationId,
      ),
      throwsStateError,
    );
  });

  final known = <String, AnimalRegistrationResult>{
    'en revisión': const AnimalRegistrationUnderReview(folio: 'OV-010'),
    'rechazo por folio': const AnimalRegistrationRejected(
      fieldMessages: {AnimalFormField.folio: folioTakenMessage},
      folioConflict: true,
    ),
    'rechazo de validación': const AnimalRegistrationRejected(
      fieldMessages: {},
      generalMessages: ['Mensaje del servidor.'],
    ),
    'conflicto de idempotencia': const AnimalRegistrationConflict(
      message: UserMessageFixture.timeout,
    ),
    '403 en el primer envío': _forbidden,
  };
  for (final MapEntry(:key, :value) in known.entries) {
    test('se retira con resultado conocido: $key', () async {
      service.registerResults.add(value);
      await start();
      expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
    });
  }

  // Tras un resultado desconocido, estas respuestas responden sobre esta
  // operación y también la terminan.
  for (final MapEntry(:key, :value) in {
    'en revisión': known['en revisión']!,
    'rechazo por folio': known['rechazo por folio']!,
    'rechazo de validación': known['rechazo de validación']!,
    'conflicto de idempotencia': known['conflicto de idempotencia']!,
  }.entries) {
    test('un alta en duda se retira con: $key', () async {
      service.registerResults.addAll([_unknown, value]);
      await start();
      final item = pending.pendingFor(_accountA, _ranchA).single;
      expect(item.inDoubt, isTrue);
      await pending.retry(
        service,
        accountId: _accountA,
        ranchId: _ranchA,
        operationId: item.operationId,
      );
      expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
    });
  }

  test('403 tras un resultado desconocido conserva el alta en duda con el '
      'mismo identificador y contenido', () async {
    final draft = completeDraft();
    service.registerResults.addAll([_unknown, _forbidden, _unknown]);
    await start(draft: draft);
    final item = pending.pendingFor(_accountA, _ranchA).single;
    Future<AnimalRegistrationResult> retry() => pending.retry(
      service,
      accountId: _accountA,
      ranchId: _ranchA,
      operationId: item.operationId,
    );
    expect(await retry(), same(_forbidden));
    expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
    expect(item.inDoubt, isTrue);
    expect(item.lastFailure, same(_forbidden));
    expect(pending.folioAwaitingResult(_accountA, _ranchA, 'OV-010'), isTrue);

    await retry();
    expect(service.registerCalls, hasLength(3));
    for (final call in service.registerCalls) {
      expect(call.operationId, item.operationId);
      expect(call.draft, same(draft));
    }
    expect(pending.pendingFor(_accountA, _ranchA).single.inDoubt, isTrue);
  });

  for (final (label, failure) in [
    ('401', _unauthorized),
    ('429', _rateLimited),
  ]) {
    test(
      '$label en el primer envío conserva el alta sin marcarla en duda',
      () async {
        final draft = completeDraft();
        service.registerResults.addAll([failure, failure]);
        await start(draft: draft);
        final item = pending.pendingFor(_accountA, _ranchA).single;
        expect(item.inDoubt, isFalse);
        expect(item.lastFailure, same(failure));
        expect(pending.inFlight(item.operationId), isNull);

        // Se reintenta la misma solicitud; sigue sin procesarse y sin duda.
        await pending.retry(
          service,
          accountId: _accountA,
          ranchId: _ranchA,
          operationId: item.operationId,
        );
        expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
        expect(item.inDoubt, isFalse);
        expect(service.registerCalls.map((call) => call.operationId).toSet(), {
          item.operationId,
        });
        expect(service.registerCalls.last.draft, same(draft));

        // Sin duda, un 403 posterior sí lo termina como rechazo conocido.
        service.registerResults.add(_forbidden);
        await pending.retry(
          service,
          accountId: _accountA,
          ranchId: _ranchA,
          operationId: item.operationId,
        );
        expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
      },
    );

    test('$label al reintentar un alta en duda la conserva en duda', () async {
      service.registerResults.addAll([_unknown, failure, _forbidden]);
      await start();
      final item = pending.pendingFor(_accountA, _ranchA).single;
      Future<void> retry() => pending.retry(
        service,
        accountId: _accountA,
        ranchId: _ranchA,
        operationId: item.operationId,
      );
      await retry();
      expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
      expect(item.inDoubt, isTrue);
      expect(item.lastFailure, same(failure));
      // La marca no se borra: un 403 después tampoco la termina.
      await retry();
      expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
      expect(item.inDoubt, isTrue);
      expect(
        service.registerCalls.map((call) => call.operationId).toSet(),
        hasLength(1),
      );
    });
  }

  test('settles aplica la tabla de ADR-005 según el historial', () {
    for (final inDoubt in [false, true]) {
      expect(
        PendingAnimalRegistrations.settles(_unknown, inDoubt: inDoubt),
        isFalse,
      );
      expect(
        PendingAnimalRegistrations.settles(_unauthorized, inDoubt: inDoubt),
        isFalse,
      );
      expect(
        PendingAnimalRegistrations.settles(_rateLimited, inDoubt: inDoubt),
        isFalse,
      );
    }
    expect(
      PendingAnimalRegistrations.settles(_forbidden, inDoubt: false),
      isTrue,
    );
    expect(
      PendingAnimalRegistrations.settles(_forbidden, inDoubt: true),
      isFalse,
    );
  });

  test('un Error del servicio no deja el alta «Enviando» y llega a quien '
      'espera', () async {
    final throwing = _ErrorService();
    final sending = pending.register(
      throwing,
      accountId: _accountA,
      ranchId: _ranchA,
      draft: completeDraft(),
    );
    final item = pending.pendingFor(_accountA, _ranchA).single;
    await expectLater(sending, throwsA(isA<StateError>()));
    expect(pending.inFlight(item.operationId), isNull);
    expect(pending.pendingFor(_accountA, _ranchA).single, same(item));
    expect(item.inDoubt, isTrue);
    // Se puede reintentar con el mismo identificador.
    service.registerResults.add(
      AnimalRegistered(animal: registeredFrom(completeDraft())),
    );
    await pending.retry(
      service,
      accountId: _accountA,
      ranchId: _ranchA,
      operationId: item.operationId,
    );
    expect(service.registerCalls.single.operationId, item.operationId);
    expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
  });

  test(
    'se conserva con resultado desconocido o si el servicio lanza',
    () async {
      service.registerResults.add(_unknown);
      await start(draft: completeDraft(folio: 'OV-1'));
      final throwing = _ThrowingService();
      final result = await pending.register(
        throwing,
        accountId: _accountA,
        ranchId: _ranchA,
        draft: completeDraft(folio: 'OV-2'),
      );
      expect((result as AnimalRegistrationFailed).outcomeUnknown, isTrue);
      expect(pending.pendingFor(_accountA, _ranchA), hasLength(2));
    },
  );

  test('el resultado llega a su cuenta aunque nadie lo esté mirando', () async {
    final completer = Completer<AnimalRegistrationResult>();
    service.pendingRegistration = completer;
    final sending = start();
    var notified = 0;
    pending.addListener(() => notified++);
    completer.complete(
      AnimalRegistered(animal: registeredFrom(completeDraft())),
    );
    await sending;
    expect(pending.pendingFor(_accountA, _ranchA), isEmpty);
    expect(notified, greaterThan(0));
  });
}

/// Lanza un `Error` (no una `Exception`), incluso sin esperar.
final class _ErrorService extends FakeAnimalService {
  @override
  Future<AnimalRegistrationResult> registerAnimal({
    required String ranchId,
    required AnimalRegistrationDraft draft,
    required String operationId,
    required String responsibleId,
  }) => throw StateError('falla ficticia de programación');
}

final class _ThrowingService extends FakeAnimalService {
  @override
  Future<AnimalRegistrationResult> registerAnimal({
    required String ranchId,
    required AnimalRegistrationDraft draft,
    required String operationId,
    required String responsibleId,
  }) => Future.error(Exception('falla ficticia'));
}
