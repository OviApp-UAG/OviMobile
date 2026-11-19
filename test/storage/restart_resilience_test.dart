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
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:path/path.dart' as p;

import '../support/storage_fakes.dart';

const account = 'cuenta-ficticia-reinicio';
const ranch = 'rancho-ficticio-1';
const draftId = 'borrador-ficticio-reinicio';

Draft draftAt(int step) => Draft(
  draftId: draftId,
  ranchId: ranch,
  kind: 'PARTO_PRUEBA',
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

void main() {
  late FakePhone phone;

  setUp(() async {
    phone = await FakePhone.create();
  });

  tearDown(() async {
    await phone.dispose();
  });

  group('Mismo operation_id repetido 20 veces (RNF-07)', () {
    test(
      'en secuencia: una sola fila y 19 rechazos sin sobrescribir',
      () async {
        final store = await phone.factory().open(account);
        addTearDown(store.close);

        var accepted = 0;
        var duplicates = 0;
        for (var attempt = 1; attempt <= 20; attempt++) {
          try {
            await store.queue.enqueue(
              fakeOperation(
                'op-repetida',
                payload: {'intento': attempt, 'nota': 'dato ficticio'},
              ),
            );
            accepted++;
          } on DuplicateOperation catch (error) {
            expect(error.operationId, 'op-repetida');
            duplicates++;
          }
        }
        expect(accepted, 1);
        expect(duplicates, 19);
        expect(await store.queue.pendingCount(ranch), 1);
        expect(await rawOperationCount(phone), 1);
        final op = await store.queue.find(ranch, 'op-repetida');
        expect(op!.payload, {'intento': 1, 'nota': 'dato ficticio'});
        expect(op.state, OperationState.onDevice);
      },
    );

    test('tras cerrar y reabrir, 20 reintentos más se rechazan', () async {
      final factory = phone.factory();
      final first = await factory.open(account);
      await first.queue.enqueue(fakeOperation('op-repetida'));
      await first.close();

      final reopened = await factory.open(account);
      addTearDown(reopened.close);
      for (var attempt = 1; attempt <= 20; attempt++) {
        await expectLater(
          reopened.queue.enqueue(fakeOperation('op-repetida')),
          throwsA(isA<DuplicateOperation>()),
        );
      }
      expect(await reopened.queue.pendingCount(ranch), 1);
      expect(await rawOperationCount(phone), 1);
    });

    test('20 intentos simultáneos: uno se guarda y 19 se rechazan', () async {
      final store = await phone.factory().open(account);
      addTearDown(store.close);

      final outcomes = await Future.wait([
        for (var attempt = 1; attempt <= 20; attempt++)
          store.queue
              .enqueue(
                fakeOperation(
                  'op-simultanea',
                  payload: {'intento': attempt, 'nota': 'dato ficticio'},
                ),
              )
              .then<Object?>((_) => 'guardada')
              .catchError((Object error) => error),
      ]);
      expect(outcomes.where((o) => o == 'guardada'), hasLength(1));
      expect(outcomes.whereType<DuplicateOperation>(), hasLength(19));
      expect(await rawOperationCount(phone), 1);
    });
  });

  group('Reapertura sin close() (cierre abrupto)', () {
    test(
      'una conexión nueva al mismo archivo ve la cola y el borrador completos',
      () async {
        final writer = await phone.factory().open(account);
        addTearDown(writer.close); // solo al final; nunca antes de leer
        for (var n = 1; n <= 10; n++) {
          await writer.drafts.save(draftAt(n));
          await writer.queue.enqueue(
            fakeOperation('op-$n', payload: payloadFor(n)),
          );
        }

        // Sin cerrar `writer`: otra fábrica abre una conexión nueva.
        final reader = await phone.factory().open(account);
        addTearDown(reader.close);
        final pending = await reader.queue.pending(ranch);
        expect(pending.map((o) => o.operationId), [
          for (var n = 1; n <= 10; n++) 'op-$n',
        ]);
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
        final store = await phone.factory().open(account);
        addTearDown(store.close);
        for (var n = 1; n <= 10; n++) {
          await store.drafts.save(draftAt(n));
          await store.queue.enqueue(
            fakeOperation('op-$n', payload: payloadFor(n)),
          );
        }

        // Lo que hay en disco ahora es lo que sobreviviría a matar el proceso.
        final crashed = await copyDiskOf(phone);
        addTearDown(crashed.dispose);
        final recovered = await crashed.factory().open(account);
        addTearDown(recovered.close);
        final pending = await recovered.queue.pending(ranch);
        expect(pending, hasLength(10));
        for (final (i, op) in pending.indexed) {
          expect(op.operationId, 'op-${i + 1}');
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
        final store = await phone.factory().open(account);
        addTearDown(store.close);
        for (var n = 1; n <= 3; n++) {
          await store.queue.enqueue(
            fakeOperation('op-$n', payload: payloadFor(n)),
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
                'kind': 'PESO_PRUEBA',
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
        final recovered = await crashed.factory().open(account);
        addTearDown(recovered.close);
        expect(
          (await recovered.queue.pending(ranch)).map((o) => o.operationId),
          ['op-1', 'op-2', 'op-3'],
        );
        expect(await recovered.queue.pendingCount(ranch), 3);

        // Y el archivo original, tras la reversión, tampoco.
        expect((await store.queue.pending(ranch)).map((o) => o.operationId), [
          'op-1',
          'op-2',
          'op-3',
        ]);
        expect(await rawOperationCount(phone), 3);
      },
    );
  });
}
