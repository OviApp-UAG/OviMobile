// Alta de rancho en duda: consulta del acuse antes de reenviar y
// conservación de la intención entre reinicios del proceso (ADR-005,
// «Reintentos» y «Cola local»).
//
// Un «reinicio del proceso» se modela con un `PendingRanchCreations` nuevo
// sobre el mismo almacén: la memoria del anterior se pierde y lo único que
// queda es lo guardado en el teléfono.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import '../support/pending_intent_fakes.dart';
import '../support/ranch_fakes.dart';

const _accountA = 'cuenta-ficticia-a';
const _accountB = 'cuenta-ficticia-b';

const _unknown = RanchCreationFailed(
  message: UserMessage(title: 'Título ficticio.', action: 'Acción ficticia.'),
  kind: RanchCreationFailureKind.outcomeUnknown,
);

final _rateLimited = RanchCreationFailed(
  message: describeErrorCode('RATE_LIMITED'),
  kind: RanchCreationFailureKind.retryLater,
);

final _forbidden = RanchCreationFailed(
  message: describeErrorCode('PERMISSION_DENIED'),
  kind: RanchCreationFailureKind.knownRejection,
);

String _entryOf(String accountId) => pendingIntentEntry(
  kind: PendingRanchCreations.intentKind,
  accountId: accountId,
);

void main() {
  final firstSent = DateTime.utc(2026, 11, 23, 16);

  group('Consulta del acuse antes de reenviar un alta en duda', () {
    late PendingRanchCreations creations;

    setUp(() => creations = PendingRanchCreations(now: () => firstSent));
    tearDown(() => creations.dispose());

    /// Primer envío con resultado desconocido: el alta queda en duda.
    Future<PendingRanchCreation> sendInDoubt(FakeRanchService service) async {
      service.results.add(_unknown);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      final pending = creations.pendingFor(_accountA)!;
      expect(pending.inDoubt, isTrue);
      return pending;
    }

    test(
      'si el acuse existe y está confirmado, se aplica y no se reenvía',
      () async {
        final service = FakeRanchService();
        final pending = await sendInDoubt(service);
        service.receipts.add(confirmedReceipt(pending.operationId));

        final result = await creations.retry(service, accountId: _accountA);

        final created = result as RanchCreated;
        expect(created.ranch.id, serverRanchId);
        expect(created.ranch.name, newRanchName);
        expect(created.ranch.version, 1);
        // Se consultó exactamente esa operación y no hubo un segundo envío.
        expect(service.lookups, [pending.operationId]);
        expect(service.calls, hasLength(1));
        expect(service.order, ['create', 'lookup']);
        expect(creations.pendingFor(_accountA), isNull);
      },
    );

    test('solo si el servidor confirma que no existe (404) se reenvía la '
        'misma operación', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);

      final result = await creations.retry(service, accountId: _accountA);

      expect(result, isA<RanchCreated>());
      expect(service.order, ['create', 'lookup', 'create']);
      expect(service.lookups, [pending.operationId]);
      expect(service.calls[1].operationId, pending.operationId);
      expect(identical(service.calls[1].draft, pending.draft), isTrue);
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('si la consulta falla, no se reenvía y el alta se conserva', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.receipts.add(lookupUnavailable);

      final result = await creations.retry(service, accountId: _accountA);

      final failed = result as RanchCreationFailed;
      expect(failed.kind, RanchCreationFailureKind.resultUnavailable);
      expect(failed.outcomeUnknown, isFalse);
      expect(service.calls, hasLength(1));
      final kept = creations.pendingFor(_accountA)!;
      expect(kept.operationId, pending.operationId);
      expect(identical(kept.draft, pending.draft), isTrue);
      expect(kept.inDoubt, isTrue);

      // Cuando la consulta vuelve a funcionar, el acuse se aplica.
      service.receipts.add(confirmedReceipt(pending.operationId));
      expect(
        await creations.retry(service, accountId: _accountA),
        isA<RanchCreated>(),
      );
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('si la consulta lanza, tampoco se reenvía', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.lookupThrows = true;

      final result = await creations.retry(service, accountId: _accountA);

      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.resultUnavailable,
      );
      expect(service.lookups, [pending.operationId]);
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
    });

    test('un alta que quedó en duda en este mismo proceso no se consulta '
        'sola: la retoma la persona', () async {
      final service = FakeRanchService();
      await sendInDoubt(service);
      expect(creations.awaitsReturnCheck(_accountA), isFalse);
      expect(
        await creations.checkOnReturn(service, accountId: _accountA),
        isNull,
      );
      expect(service.lookups, isEmpty);
    });

    test('cada reintento vuelve a consultar antes de reenviar', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      // Sin acuse y el reenvío recibe 403: sigue en duda.
      service.results.add(_forbidden);
      await creations.retry(service, accountId: _accountA);
      expect(creations.pendingFor(_accountA)!.inDoubt, isTrue);
      // El primer envío sí había llegado: la consulta siguiente lo dice.
      service.receipts.add(confirmedReceipt(pending.operationId));
      expect(
        await creations.retry(service, accountId: _accountA),
        isA<RanchCreated>(),
      );
      expect(service.order, ['create', 'lookup', 'create', 'lookup']);
    });

    test(
      'un acuse rechazado por validación deja corregir cada campo',
      () async {
        final service = FakeRanchService();
        final pending = await sendInDoubt(service);
        service.receipts.add(
          confirmedReceipt(
            pending.operationId,
            status: ApiReceiptStatus.rejected,
            resourceId: null,
            error: const ReceiptError(
              code: 'VALIDATION_ERROR',
              message: 'Datos ficticios no válidos.',
              details: [
                ApiErrorDetail(
                  field: 'nombre',
                  code: 'INVALID_VALUE',
                  message: 'Nombre ficticio no admitido.',
                ),
              ],
            ),
          ),
        );

        final result = await creations.retry(service, accountId: _accountA);

        expect((result as RanchRejected).fieldMessages, {
          RanchField.name: 'Nombre ficticio no admitido.',
        });
        expect(service.calls, hasLength(1));
        expect(creations.pendingFor(_accountA), isNull);
      },
    );

    test('un acuse rechazado por otra regla termina el alta aunque estuviera '
        'en duda', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.receipts.add(
        confirmedReceipt(
          pending.operationId,
          status: ApiReceiptStatus.rejected,
          resourceId: null,
          error: const ReceiptError(
            code: 'PERMISSION_DENIED',
            message: 'Sin permiso ficticio.',
            details: [],
          ),
        ),
      );

      final result = await creations.retry(service, accountId: _accountA);

      final failed = result as RanchCreationFailed;
      expect(failed.kind, RanchCreationFailureKind.knownRejection);
      expect(
        failed.message.title,
        describeErrorCode('PERMISSION_DENIED').title,
      );
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('un acuse en conflicto termina el alta sin afirmar que no se '
        'creó', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.receipts.add(
        confirmedReceipt(
          pending.operationId,
          status: ApiReceiptStatus.conflict,
          resourceId: null,
        ),
      );

      final result = await creations.retry(service, accountId: _accountA);

      expect(result, isA<RanchCreationSettledByReceipt>());
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('un acuse confirmado sin rancho consultable termina el alta y no se '
        'reenvía', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.receipts.add(
        confirmedReceipt(pending.operationId, resourceId: null),
      );

      final result = await creations.retry(service, accountId: _accountA);

      expect(result, isA<RanchCreationSettledByReceipt>());
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA), isNull);
    });

    test('un acuse en revisión conserva el alta y no se reenvía', () async {
      final service = FakeRanchService();
      final pending = await sendInDoubt(service);
      service.receipts.add(
        confirmedReceipt(
          pending.operationId,
          status: ApiReceiptStatus.underReview,
          resourceId: null,
        ),
      );

      final result = await creations.retry(service, accountId: _accountA);

      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.underReview,
      );
      expect(service.calls, hasLength(1));
      expect(creations.pendingFor(_accountA)!.operationId, pending.operationId);
    });

    test('un alta que el servidor dijo no haber procesado (429) se reenvía '
        'sin consultar: no hay resultado que buscar', () async {
      final service = FakeRanchService()..results.add(_rateLimited);
      await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect(creations.pendingFor(_accountA)!.inDoubt, isFalse);

      expect(
        await creations.retry(service, accountId: _accountA),
        isA<RanchCreated>(),
      );
      expect(service.lookups, isEmpty);
      expect(service.order, ['create', 'create']);
    });
  });

  group('La intención se conserva por cuenta entre reinicios', () {
    late MemoryPendingIntentStore phone;
    final opened = <PendingRanchCreations>[];

    /// Arranca un «proceso» nuevo sobre el mismo teléfono.
    PendingRanchCreations startProcess() {
      final creations = PendingRanchCreations(
        store: phone,
        now: () => firstSent,
      );
      opened.add(creations);
      return creations;
    }

    /// Termina un «proceso»: su memoria se pierde.
    void stopProcess(PendingRanchCreations creations) {
      opened.remove(creations);
      creations.dispose();
    }

    setUp(() => phone = MemoryPendingIntentStore());
    tearDown(() {
      for (final creations in opened) {
        creations.dispose();
      }
      opened.clear();
    });

    test('se guarda en el teléfono antes de que salga la solicitud', () async {
      final service = FakeRanchService()
        ..pending = Completer<RanchCreationResult>();
      final waiting = service.pending!;
      final creations = startProcess();
      await creations.restore(_accountA);

      final sending = creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      // Todavía no sale la solicitud y ya se pidió guardar.
      expect(service.calls, isEmpty);
      await pumpEventQueue();

      final pending = creations.pendingFor(_accountA)!;
      final stored = jsonDecode(
        phone.entries[_entryOf(_accountA)]!,
      ) as Map<String, Object?>;
      expect(stored['operation_id'], pending.operationId);
      expect(stored['account_id'], _accountA);
      // Con la solicitud en vuelo, lo guardado ya dice «en duda»: si el
      // proceso termina ahora, al volver se consulta el acuse.
      expect(stored['in_doubt'], isTrue);
      expect(
        RanchDraft.fromStorage(stored['draft'])!.sameContentAs(pending.draft),
        isTrue,
      );
      expect(service.calls.single.operationId, pending.operationId);
      // El nombre de la entrada no revela la cuenta.
      expect(_entryOf(_accountA), isNot(contains(_accountA)));

      waiting.complete(createdFrom(pending.draft));
      await sending;
    });

    test('si no se puede guardar, no se envía nada', () async {
      final service = FakeRanchService();
      final creations = startProcess();
      await creations.restore(_accountA);
      phone.failWrites = true;

      final result = await creations.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );

      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.notSent,
      );
      expect(service.calls, isEmpty);
      expect(creations.pendingFor(_accountA), isNull);
      expect(phone.entries, isEmpty);
    });

    test('creación exitosa con respuesta perdida y reinicio del proceso: al '
        'volver se aplica el acuse y no se reenvía', () async {
      final server = FakeRanchServer()
        ..hangNextResponse = Completer<RanchCreationResult>();
      final before = startProcess();
      await before.restore(_accountA);

      // El servidor crea el rancho; la respuesta nunca llega y el proceso
      // termina con el envío en vuelo.
      unawaited(
        before.create(
          server,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        ),
      );
      await pumpEventQueue();
      final sent = before.pendingFor(_accountA)!;
      expect(server.ranchCount, 1);
      stopProcess(before);

      // Proceso nuevo: no recuerda nada salvo lo guardado en el teléfono.
      final after = startProcess();
      expect(after.pendingFor(_accountA), isNull);
      expect(after.restoreStateFor(_accountA), PendingRestoreState.loading);
      await after.restore(_accountA);
      expect(after.restoreStateFor(_accountA), PendingRestoreState.ready);
      final restored = after.pendingFor(_accountA)!;
      expect(restored.operationId, sent.operationId);
      expect(restored.draft.sameContentAs(sent.draft), isTrue);
      expect(restored.firstSentAt, sent.firstSentAt);
      expect(restored.inDoubt, isTrue);
      // No puede empezar otra alta: solo retomar esta.
      expect(
        () => after.create(
          server,
          accountId: _accountA,
          draft: draftNamed('Rancho Ficticio Distinto'),
        ),
        throwsStateError,
      );

      final result = await after.retry(server, accountId: _accountA);

      final created = result as RanchCreated;
      expect(created.ranch.id, serverRanchId);
      expect(created.ranch.name, newRanchName);
      // Se consultó el acuse de esa operación y no hubo un segundo POST.
      expect(server.lookups, [sent.operationId]);
      expect(server.posts, hasLength(1));
      expect(server.order, ['create', 'lookup']);
      expect(server.ranchCount, 1);
      // Con el resultado aplicado, la intención sale del teléfono.
      expect(after.pendingFor(_accountA), isNull);
      expect(phone.entries, isEmpty);
    });

    group('consulta automática al volver', () {
      /// Alta con respuesta perdida, proceso terminado y proceso nuevo con
      /// lo guardado ya leído.
      Future<(PendingRanchCreations, PendingRanchCreation)> comeBack(
        FakeRanchServer server,
      ) async {
        final before = startProcess();
        await before.restore(_accountA);
        await before.create(
          server,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        final sent = before.pendingFor(_accountA)!;
        stopProcess(before);
        final after = startProcess();
        expect(after.awaitsReturnCheck(_accountA), isFalse);
        await after.restore(_accountA);
        return (after, sent);
      }

      test('el rancho sí se creó: el acuse se aplica sin que nadie lo pida '
          'y sin enviar nada', () async {
        final server = FakeRanchServer()..loseNextResponse = true;
        final (after, sent) = await comeBack(server);
        expect(after.awaitsReturnCheck(_accountA), isTrue);

        final created = await after.checkOnReturn(server, accountId: _accountA);

        expect(created!.ranch.id, serverRanchId);
        expect(created.ranch.name, newRanchName);
        expect(server.lookups, [sent.operationId]);
        expect(server.posts, hasLength(1));
        expect(server.ranchCount, 1);
        expect(after.pendingFor(_accountA), isNull);
        expect(phone.entries, isEmpty);
        expect(after.awaitsReturnCheck(_accountA), isFalse);
      });

      test('sin acuse: solo consulta, nunca reenvía por su cuenta', () async {
        final server = FakeRanchServer()..loseNextRequest = true;
        final (after, sent) = await comeBack(server);

        expect(await after.checkOnReturn(server, accountId: _accountA), isNull);

        expect(server.order, ['create', 'lookup']);
        expect(server.posts, isEmpty);
        final kept = after.pendingFor(_accountA)!;
        expect(kept.operationId, sent.operationId);
        expect(kept.inDoubt, isTrue);
        expect(phone.entries, hasLength(1));
        // Una sola vez por proceso; después la retoma la persona.
        expect(after.awaitsReturnCheck(_accountA), isFalse);
        expect(await after.checkOnReturn(server, accountId: _accountA), isNull);
        expect(server.lookups, hasLength(1));
      });

      test('consulta fallida: conserva el alta y no envía nada', () async {
        final server = FakeRanchServer()..loseNextResponse = true;
        final (after, sent) = await comeBack(server);
        server.lookupUnavailable = true;

        expect(await after.checkOnReturn(server, accountId: _accountA), isNull);

        expect(server.posts, hasLength(1));
        expect(after.pendingFor(_accountA)!.operationId, sent.operationId);
        expect(phone.entries, hasLength(1));
      });

      test('un acuse rechazado no se aplica a espaldas de la persona: queda '
          'para cuando retome el alta', () async {
        final service = FakeRanchService()..results.add(_unknown);
        final before = startProcess();
        await before.restore(_accountA);
        await before.create(
          service,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        final sent = before.pendingFor(_accountA)!;
        stopProcess(before);
        final after = startProcess();
        await after.restore(_accountA);
        ReceiptFound rejected() => confirmedReceipt(
          sent.operationId,
          status: ApiReceiptStatus.rejected,
          resourceId: null,
          error: const ReceiptError(
            code: 'PERMISSION_DENIED',
            message: 'Sin permiso ficticio.',
            details: [],
          ),
        );
        service.receipts.addAll([rejected(), rejected()]);

        expect(
          await after.checkOnReturn(service, accountId: _accountA),
          isNull,
        );
        expect(after.pendingFor(_accountA)!.inDoubt, isTrue);

        final result = await after.retry(service, accountId: _accountA);
        expect(
          (result as RanchCreationFailed).kind,
          RanchCreationFailureKind.knownRejection,
        );
        expect(after.pendingFor(_accountA), isNull);
        expect(service.calls, hasLength(1));
      });

      test('un alta no procesada (429) no se consulta al volver', () async {
        final service = FakeRanchService()..results.add(_rateLimited);
        final before = startProcess();
        await before.restore(_accountA);
        await before.create(
          service,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        stopProcess(before);
        final after = startProcess();
        await after.restore(_accountA);

        expect(after.awaitsReturnCheck(_accountA), isFalse);
        expect(
          await after.checkOnReturn(service, accountId: _accountA),
          isNull,
        );
        expect(service.lookups, isEmpty);
        expect(service.calls, hasLength(1));
      });
    });

    test('si el teléfono deja de guardar, tras un 404 del acuse tampoco se '
        'reenvía', () async {
      final server = FakeRanchServer()..loseNextRequest = true;
      final before = startProcess();
      await before.restore(_accountA);
      await before.create(
        server,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      phone.failWrites = true;

      final result = await before.retry(server, accountId: _accountA);

      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.notSent,
      );
      expect(server.order, ['create', 'lookup']);
      expect(server.posts, isEmpty);
      expect(before.pendingFor(_accountA)!.inDoubt, isTrue);
    });

    test('respuesta perdida conocida (tiempo agotado) y reinicio: mismo '
        'resultado', () async {
      final server = FakeRanchServer()..loseNextResponse = true;
      final before = startProcess();
      await before.restore(_accountA);
      final first = await before.create(
        server,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      expect((first as RanchCreationFailed).outcomeUnknown, isTrue);
      final sent = before.pendingFor(_accountA)!;
      stopProcess(before);

      final after = startProcess();
      await after.restore(_accountA);
      expect(after.pendingFor(_accountA)!.inDoubt, isTrue);
      final result = await after.retry(server, accountId: _accountA);

      expect((result as RanchCreated).ranch.id, serverRanchId);
      expect(server.lookups, [sent.operationId]);
      expect(server.posts, hasLength(1));
      expect(server.ranchCount, 1);
      expect(phone.entries, isEmpty);
    });

    test(
      'solicitud que nunca llegó y reinicio: solo tras confirmar la '
      'ausencia del acuse se reenvía el mismo identificador y contenido',
      () async {
        final server = FakeRanchServer()..loseNextRequest = true;
        final before = startProcess();
        await before.restore(_accountA);
        await before.create(
          server,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        final sent = before.pendingFor(_accountA)!;
        expect(server.ranchCount, 0);
        stopProcess(before);

        final after = startProcess();
        await after.restore(_accountA);
        final result = await after.retry(server, accountId: _accountA);

        expect((result as RanchCreated).ranch.id, serverRanchId);
        // Primero la consulta (404) y solo después el reenvío.
        expect(server.order, ['create', 'lookup', 'create']);
        expect(server.lookups, [sent.operationId]);
        expect(server.posts.single.operationId, sent.operationId);
        expect(server.posts.single.draft.sameContentAs(sent.draft), isTrue);
        expect(server.ranchCount, 1);
        expect(phone.entries, isEmpty);
      },
    );

    test('tras el reinicio, si la consulta falla no se reenvía y la '
        'intención sigue guardada', () async {
      final server = FakeRanchServer()..loseNextResponse = true;
      final before = startProcess();
      await before.restore(_accountA);
      await before.create(
        server,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      final sent = before.pendingFor(_accountA)!;
      final stored = phone.entries[_entryOf(_accountA)];
      stopProcess(before);

      final after = startProcess();
      await after.restore(_accountA);
      server.lookupUnavailable = true;
      final result = await after.retry(server, accountId: _accountA);

      expect(
        (result as RanchCreationFailed).kind,
        RanchCreationFailureKind.resultUnavailable,
      );
      expect(server.posts, hasLength(1));
      expect(after.pendingFor(_accountA)!.operationId, sent.operationId);
      expect(phone.entries[_entryOf(_accountA)], stored);

      // Otro reinicio más y la consulta ya responde: se aplica el acuse.
      stopProcess(after);
      final later = startProcess();
      await later.restore(_accountA);
      server.lookupUnavailable = false;
      expect(
        await later.retry(server, accountId: _accountA),
        isA<RanchCreated>(),
      );
      expect(server.posts, hasLength(1));
      expect(server.ranchCount, 1);
      expect(phone.entries, isEmpty);
    });

    test('un alta no procesada (429) vuelve sin duda; si el proceso termina '
        'durante su reenvío, vuelve en duda', () async {
      final service = FakeRanchService()..results.add(_rateLimited);
      final first = startProcess();
      await first.restore(_accountA);
      await first.create(
        service,
        accountId: _accountA,
        draft: draftNamed(newRanchName),
      );
      final sent = first.pendingFor(_accountA)!;
      expect(sent.inDoubt, isFalse);
      stopProcess(first);

      final second = startProcess();
      await second.restore(_accountA);
      expect(second.pendingFor(_accountA)!.operationId, sent.operationId);
      expect(second.pendingFor(_accountA)!.inDoubt, isFalse);
      // El reenvío sale y el proceso termina sin respuesta.
      service.pending = Completer<RanchCreationResult>();
      unawaited(second.retry(service, accountId: _accountA));
      await pumpEventQueue();
      expect(service.calls, hasLength(2));
      stopProcess(second);

      final third = startProcess();
      await third.restore(_accountA);
      expect(third.pendingFor(_accountA)!.operationId, sent.operationId);
      expect(third.pendingFor(_accountA)!.inDoubt, isTrue);
    });

    for (final (label, result) in <(String, RanchCreationResult)>[
      ('201', createdFrom(draftNamed(newRanchName))),
      ('400 VALIDATION_ERROR', const RanchRejected(fieldMessages: {})),
      ('403 en el primer envío', _forbidden),
    ]) {
      test('un resultado final ($label) retira lo guardado', () async {
        final creations = startProcess();
        await creations.restore(_accountA);
        await creations.create(
          FakeRanchService()..results.add(result),
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        );
        expect(phone.entries, isEmpty);

        final after = startProcess();
        await after.restore(_accountA);
        expect(after.pendingFor(_accountA), isNull);
      });
    }

    test('si no se pudo retirar lo guardado, al volver el acuse lleva al '
        'mismo resultado sin otro envío', () async {
      final server = FakeRanchServer();
      final before = startProcess();
      await before.restore(_accountA);
      phone.failDeletes = true;
      expect(
        await before.create(
          server,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        ),
        isA<RanchCreated>(),
      );
      expect(before.pendingFor(_accountA), isNull);
      expect(phone.entries, isNotEmpty);
      stopProcess(before);

      phone.failDeletes = false;
      final after = startProcess();
      await after.restore(_accountA);
      expect(after.pendingFor(_accountA)!.inDoubt, isTrue);
      expect(
        await after.retry(server, accountId: _accountA),
        isA<RanchCreated>(),
      );
      expect(server.posts, hasLength(1));
      expect(server.ranchCount, 1);
      expect(phone.entries, isEmpty);
    });

    test('cada cuenta tiene su entrada y nunca recupera la de otra', () async {
      final service = FakeRanchService()..results.addAll([_unknown, _unknown]);
      final before = startProcess();
      await before.restore(_accountA);
      await before.restore(_accountB);
      await before.create(
        service,
        accountId: _accountA,
        draft: draftNamed('Rancho Ficticio A'),
      );
      await before.create(
        service,
        accountId: _accountB,
        draft: draftNamed('Rancho Ficticio B'),
      );
      expect(phone.entries.keys, {_entryOf(_accountA), _entryOf(_accountB)});
      stopProcess(before);

      final after = startProcess();
      await after.restore(_accountB);
      expect(after.pendingFor(_accountA), isNull);
      expect(after.pendingFor(_accountB)!.draft.name, 'Rancho Ficticio B');

      // Una entrada copiada a la clave de otra cuenta no se acepta.
      phone.entries[_entryOf('cuenta-ficticia-c')] =
          phone.entries[_entryOf(_accountA)]!;
      await after.restore('cuenta-ficticia-c');
      expect(after.pendingFor('cuenta-ficticia-c'), isNull);
      expect(
        after.restoreStateFor('cuenta-ficticia-c'),
        PendingRestoreState.failed,
      );
    });

    test('sin haber leído lo guardado no se puede empezar un alta', () async {
      final service = FakeRanchService();
      final creations = startProcess();
      expect(creations.restoreStateFor(_accountA), PendingRestoreState.loading);
      expect(
        () => creations.create(
          service,
          accountId: _accountA,
          draft: draftNamed(newRanchName),
        ),
        throwsStateError,
      );
      expect(service.calls, isEmpty);
    });

    test(
      'si la lectura falla no se permite otra alta hasta poder leer',
      () async {
        final service = FakeRanchService();
        phone.failReads = true;
        final creations = startProcess();
        var notifications = 0;
        creations.addListener(() => notifications++);

        await creations.restore(_accountA);
        expect(
          creations.restoreStateFor(_accountA),
          PendingRestoreState.failed,
        );
        expect(notifications, 1);
        expect(
          () => creations.create(
            service,
            accountId: _accountA,
            draft: draftNamed(newRanchName),
          ),
          throwsStateError,
        );

        phone.failReads = false;
        await creations.restore(_accountA);
        expect(creations.restoreStateFor(_accountA), PendingRestoreState.ready);
        expect(
          await creations.create(
            service,
            accountId: _accountA,
            draft: draftNamed(newRanchName),
          ),
          isA<RanchCreated>(),
        );
      },
    );

    test('una entrada ilegible no se borra ni se ignora', () async {
      phone.entries[_entryOf(_accountA)] = '{"v":1,"operation_id":"x"}';
      final creations = startProcess();
      await creations.restore(_accountA);

      expect(creations.restoreStateFor(_accountA), PendingRestoreState.failed);
      expect(creations.pendingFor(_accountA), isNull);
      expect(phone.entries[_entryOf(_accountA)], isNotNull);
    });

    test('sin almacén (pruebas de pantallas) todo está listo de inmediato', () {
      final creations = PendingRanchCreations();
      addTearDown(creations.dispose);
      expect(creations.restoreStateFor(_accountA), PendingRestoreState.ready);
    });
  });
}
