// Reintentos, cierres abruptos y transacciones interrumpidas (RNF-07,
// MOB-003). Complementa repositories_test.dart y account_separation_test.dart:
// la conservación de pendientes al cerrar sesión ya está cubierta allí (A-22)
// y en local_store_controller_test.dart (A → B → A).
//
// El cierre abrupto real (proceso muerto con SQLCipher) se ensaya en el
// dispositivo con tool/ensayo_reinicio.dart.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:path/path.dart' as p;

import '../support/storage_fakes.dart';

const account = 'cuenta-ficticia-reinicio';
const ranch = 'rancho-ficticio-1';
const draftId = 'borrador-ficticio-reinicio';

Draft draftAt(int step) => Draft(
  draftId: draftId,
  ranchId: ranch,
  kind: 'BIRTH_CREATE',
  payload: {'paso': step, 'nota': 'borrador ficticio'},
);

Map<String, Object?> payloadFor(int n) => {
  'seq': n,
  'nota': 'captura ficticia $n',
};

/// Copia el archivo de la cuenta y sus archivos auxiliares de SQLite
/// (`-journal`, `-wal`, `-shm`) tal como están en disco en este instante:
/// lo que quedaría si el proceso muriera ahora. Copia también las claves.
Future<FakePhone> copyDiskOf(FakePhone phone) async {
  final copy = await FakePhone.create();
  final name = AccountStorageNames.forAccount(account).fileName;
  for (final entity in Directory(phone.directory).listSync()) {
    final base = p.basename(entity.path);
    if (entity is File && base.startsWith(name)) {
      await entity.copy(p.join(copy.directory, base));
    }
  }
  copy.keys.entries.addAll(phone.keys.entries);
  return copy;
}

Future<int> rawOperationCount(FakePhone phone) async {
  final db = await phone.rawOpen(phone.pathOf(account));
  try {
    final rows = await db.rawQuery('SELECT COUNT(*) AS n FROM operations');
    return rows.single['n']! as int;
  } finally {
    await db.close();
  }
}

Future<LocalStore> openScope(FakePhone phone) async {
  final store = await phone.factory().open(account);
  bindDraftAccess(
    store,
    ranch,
    allows: (permission) =>
        permission.ranchId == ranch &&
        (permission.section == 'weights' ||
            permission.section == 'reproduction'),
  );
  return store;
}

void main() {
  late FakePhone phone;

  setUp(() async {
    phone = await FakePhone.create();
  });

  tearDown(() async {
    await phone.dispose();
  });

  group('Misma intención repetida 20 veces (RNF-07)', () {
    test('en secuencia: un UUID, una fila y sin sobrescribir', () async {
      final store = await openScope(phone);
      addTearDown(store.close);
      final intent = await store.queue.registerIntent(ranch, 'WEIGHT_CREATE');
      final capture = fakeOperation(payload: payloadFor(1));

      final ids = [
        for (var attempt = 0; attempt < 20; attempt++)
          await store.queue.promoteIntent(intent, capture),
      ];
      expect(ids.toSet(), hasLength(1));
      await expectLater(
        store.queue.promoteIntent(
          intent,
          fakeOperation(payload: payloadFor(2)),
        ),
        throwsA(isA<CaptureIntentConflict>()),
      );
      expect(await store.queue.pendingCount(ranch), 1);
      expect(await rawOperationCount(phone), 1);
      final operation = await store.queue.find(ranch, ids.first);
      expect(operation!.payload, payloadFor(1));
      expect(operation.state, OperationState.onDevice);
    });

    test('tras cerrar y reabrir, 20 reintentos conservan el UUID', () async {
      final first = await openScope(phone);
      final intent = await first.queue.registerIntent(ranch, 'WEIGHT_CREATE');
      final capture = fakeOperation();
      final id = await first.queue.promoteIntent(intent, capture);
      await first.close();

      final reopened = await openScope(phone);
      addTearDown(reopened.close);
      final recovered = await reopened.queue.findIntent(
        ranch,
        'WEIGHT_CREATE',
        intent,
      );
      expect(recovered?.operationId, id);
      for (var attempt = 0; attempt < 20; attempt++) {
        expect(await reopened.queue.promoteIntent(intent, capture), id);
      }
      expect(await reopened.queue.pendingCount(ranch), 1);
      expect(await rawOperationCount(phone), 1);
    });

    test('20 capturas simultáneas con contenido distinto: una gana', () async {
      final store = await openScope(phone);
      addTearDown(store.close);
      final intent = await store.queue.registerIntent(ranch, 'WEIGHT_CREATE');

      final outcomes = await Future.wait([
        for (var attempt = 1; attempt <= 20; attempt++)
          store.queue
              .promoteIntent(
                intent,
                fakeOperation(payload: payloadFor(attempt)),
              )
              .then<Object?>((id) => (id: id, attempt: attempt))
              .catchError((Object error) => error),
      ]);
      expect(outcomes.whereType<CaptureIntentConflict>(), hasLength(19));
      final winner = outcomes.whereType<({String id, int attempt})>().single;
      expect(
        (await store.queue.find(ranch, winner.id))!.payload,
        payloadFor(winner.attempt),
      );
      expect(await rawOperationCount(phone), 1);
    });
  });

  group('Reapertura sin close() (cierre abrupto)', () {
    test(
      'una conexión nueva al mismo archivo ve la cola y el borrador completos',
      () async {
        final writer = await openScope(phone);
        addTearDown(writer.close); // solo al final; nunca antes de leer
        final ids = <String>[];
        for (var n = 1; n <= 10; n++) {
          await writer.drafts.save(draftAt(n));
          ids.add(
            await enqueueTestOperation(
              writer.queue,
              fakeOperation(payload: payloadFor(n)),
            ),
          );
        }

        // Sin cerrar `writer`: otra fábrica abre una conexión nueva.
        final reader = await openScope(phone);
        addTearDown(reader.close);
        final pending = await reader.queue.pending(ranch);
        expect(pending.map((o) => o.operationId), ids);
        for (final (i, op) in pending.indexed) {
          expect(op.payload, payloadFor(i + 1));
          expect(op.state, OperationState.onDevice);
        }
        expect((await reader.drafts.find(ranch, draftId))!.payload['paso'], 10);
      },
    );

    test(
      'la copia del disco tomada sin cerrar conserva todo lo guardado',
      () async {
        final store = await openScope(phone);
        addTearDown(store.close);
        final ids = <String>[];
        for (var n = 1; n <= 10; n++) {
          await store.drafts.save(draftAt(n));
          ids.add(
            await enqueueTestOperation(
              store.queue,
              fakeOperation(payload: payloadFor(n)),
            ),
          );
        }

        // Lo que hay en disco ahora es lo que sobreviviría a matar el proceso.
        final crashed = await copyDiskOf(phone);
        addTearDown(crashed.dispose);
        final recovered = await openScope(crashed);
        addTearDown(recovered.close);
        final pending = await recovered.queue.pending(ranch);
        expect(pending, hasLength(10));
        for (final (i, op) in pending.indexed) {
          expect(op.operationId, ids[i]);
          expect(op.payload, payloadFor(i + 1));
        }
        expect(
          (await recovered.drafts.find(ranch, draftId))!.payload['paso'],
          10,
        );
      },
    );

    test(
      'una transacción interrumpida a medias no deja operaciones parciales',
      () async {
        final store = await openScope(phone);
        addTearDown(store.close);
        final ids = <String>[];
        for (var n = 1; n <= 3; n++) {
          ids.add(
            await enqueueTestOperation(
              store.queue,
              fakeOperation(payload: payloadFor(n)),
            ),
          );
        }

        // Una escritura de varias filas que no llega a confirmarse. A la
        // mitad se toma la copia del disco (proceso muerto en ese momento) y
        // después la transacción falla y se revierte.
        late FakePhone crashed;
        final raw = await phone.rawOpen(phone.pathOf(account));
        addTearDown(raw.close);
        final relleno = 'x' * 4096; // páginas suficientes para tocar el disco
        await expectLater(
          raw.transaction((txn) async {
            for (var n = 4; n <= 60; n++) {
              await txn.insert('operations', {
                'operation_id': 'op-$n',
                'ranch_id': ranch,
                'device_id': 'dispositivo-ficticio-1',
                'kind': 'WEIGHT_CREATE',
                'payload': '{"seq":$n,"relleno":"$relleno"}',
                'state': 'ON_DEVICE',
                'created_at': '2026-11-19T12:00:00.000Z',
                'updated_at': '2026-11-19T12:00:00.000Z',
              });
            }
            crashed = await copyDiskOf(phone);
            throw StateError('falla ficticia a la mitad');
          }),
          throwsA(isA<StateError>()),
        );
        addTearDown(crashed.dispose);

        // La copia «tras el cierre abrupto» solo tiene lo confirmado.
        final recovered = await openScope(crashed);
        addTearDown(recovered.close);
        expect(
          (await recovered.queue.pending(ranch)).map((o) => o.operationId),
          ids,
        );
        expect(await recovered.queue.pendingCount(ranch), 3);

        // Y el archivo original, tras la reversión, tampoco.
        expect(
          (await store.queue.pending(ranch)).map((o) => o.operationId),
          ids,
        );
        expect(await rawOperationCount(phone), 3);
      },
    );
  });
}
