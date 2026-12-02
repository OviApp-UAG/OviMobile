// Motor de migraciones y esquema local (RNF-07: integridad).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/migrations.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/schema.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/storage_fakes.dart';

const accountA = 'cuenta-ficticia-a';
const ranch = 'rancho-ficticio-1';
const device = 'dispositivo-ficticio-1';

Map<String, Object?> intent(String id) => {
  'intent_id': id,
  'account_id': accountA,
  'device_id': device,
  'ranch_id': ranch,
  'section': 'weights',
};

final fingerprint = List.filled(64, 'a').join();

Matcher sqliteError(String reason) => throwsA(
  isA<DatabaseException>().having(
    (error) => error.toString(),
    'SQLite',
    contains(reason),
  ),
);

Future<Set<String>> tableNames(Database db) async {
  final rows = await db.rawQuery(
    "SELECT name FROM sqlite_master WHERE type = 'table' "
    "AND name NOT LIKE 'sqlite_%'",
  );
  return {for (final row in rows) row['name']! as String};
}

Future<List<Map<String, Object?>>> dump(Database db, String table) =>
    db.rawQuery('SELECT * FROM $table ORDER BY rowid');

/// v2 de prueba que crea una tabla, modifica datos y falla a la mitad.
final failingV2 = Migration(2, (txn) async {
  await schemaMigrations[1].apply(txn);
  await txn.execute('CREATE TABLE tabla_prueba_v2 (x TEXT)');
  await txn.execute("UPDATE operations SET kind = 'ALTERADO_PRUEBA'");
  throw StateError('falla de prueba a la mitad de v2');
});

void main() {
  late FakePhone phone;

  setUp(() async => phone = await FakePhone.create());
  tearDown(() => phone.dispose());

  test('una base nueva llega a v4 con todas las tablas y su cuenta', () async {
    final store = await phone.factory().open(accountA);
    await store.close();

    final db = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(db.close);
    expect(await readSchemaVersion(db), 4);
    expect(currentSchemaVersion, 4);
    expect(await tableNames(db), {
      'meta',
      'operations',
      'receipts',
      'drafts',
      'download_packages',
      'download_records',
      'capture_intents',
      'withdrawn_grants',
      'offline_grants',
      'draft_grants',
      'download_grants',
      'delivery_photos',
      'delivery_metadata',
      'animal_consultations',
    });
    final meta = await dump(db, 'meta');
    expect(meta.firstWhere((r) => r['key'] == 'account_id')['value'], accountA);
    expect(meta.map((r) => r['key']), containsAll(['created_at']));
  });

  test(
    'reabrir o reaplicar las migraciones vigentes no duplica estructuras',
    () async {
      final first = await phone.factory().open(accountA);
      bindDraftAccess(first, ranch);
      await enqueueTestOperation(first.queue, fakeOperation());
      await first.close();

      final db = await phone.rawOpen(phone.pathOf(accountA));
      final before = await dump(db, 'operations');
      final schemaBefore = await db.rawQuery(
        'SELECT sql FROM sqlite_master ORDER BY name',
      );
      await db.close();

      final again = await phone.factory().open(accountA);
      await again.close();

      final after = await phone.rawOpen(phone.pathOf(accountA));
      addTearDown(after.close);
      expect(await runMigrations(after, schemaMigrations), 4);
      expect(await readSchemaVersion(after), 4);
      expect(await dump(after, 'operations'), before);
      expect(
        await after.rawQuery('SELECT sql FROM sqlite_master ORDER BY name'),
        schemaBefore,
      );
    },
  );

  test('una v2 que falla a la mitad se revierte: la base sigue en v1 y los '
      'pendientes siguen íntegros', () async {
    final v1 = await phone
        .factory(migrations: [schemaMigrations.first])
        .open(accountA);
    bindDraftAccess(v1, 'rancho-ficticio-1');
    await enqueueTestOperation(v1.queue, fakeOperation());
    await enqueueTestOperation(v1.queue, fakeOperation());
    await v1.close();

    final db = await phone.rawOpen(phone.pathOf(accountA));
    final before = await dump(db, 'operations');
    await db.close();

    final withV2 = phone.factory(
      migrations: [schemaMigrations.first, failingV2],
    );
    final failure = await withV2.open(accountA).then<Object?>((store) async {
      await store.close();
      return null;
    }, onError: (Object e) => e);
    expect(failure, isA<MigrationFailed>());
    failure as MigrationFailed;
    expect(failure.fromVersion, 1);
    expect(failure.toVersion, 2);
    expect(failure.failedVersion, 2);

    final after = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(after.close);
    expect(await readSchemaVersion(after), 1);
    expect(await tableNames(after), isNot(contains('tabla_prueba_v2')));
    expect(await tableNames(after), isNot(contains('capture_intents')));
    expect(
      await after.rawQuery(
        "SELECT name FROM sqlite_master WHERE name LIKE 'capture_intents_%'",
      ),
      isEmpty,
    );
    expect(await dump(after, 'operations'), before);

    // La app actual (v1) sigue abriendo la base con sus pendientes.
    final reopened = await phone
        .factory(migrations: [schemaMigrations.first])
        .open(accountA);
    bindDraftAccess(reopened, 'rancho-ficticio-1');
    addTearDown(reopened.close);
    expect(await reopened.queue.pendingCount('rancho-ficticio-1'), 2);
  });

  test('una base con versión mayor se rechaza sin modificarse', () async {
    final store = await phone.factory().open(accountA);
    bindDraftAccess(store, 'rancho-ficticio-1');
    await enqueueTestOperation(store.queue, fakeOperation());
    await store.close();

    final db = await phone.rawOpen(phone.pathOf(accountA));
    await db.execute('PRAGMA user_version = 7');
    final before = await dump(db, 'operations');
    await db.close();

    await expectLater(
      phone.factory().open(accountA),
      throwsA(
        isA<SchemaNewerThanApp>()
            .having((f) => f.found, 'found', 7)
            .having((f) => f.supported, 'supported', 4),
      ),
    );

    final after = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(after.close);
    expect(await readSchemaVersion(after), 7);
    expect(await dump(after, 'operations'), before);
  });

  test('v1 a v4 conserva borradores, UUID, relaciones y acuses', () async {
    final v1 = await phone
        .factory(migrations: [schemaMigrations.first])
        .open(accountA);
    bindDraftAccess(v1, ranch, queueMaintenance: (_, _, _) => true);
    final id = await enqueueTestOperation(v1.queue, fakeOperation());
    final correctionId = await enqueueTestOperation(
      v1.queue,
      OperationCapture(
        ranchId: ranch,
        deviceId: device,
        kind: 'WEIGHT_CREATE',
        authorizationRef: 'autorizacion-ficticia-1',
        supersedesOperationId: id,
        payload: const {'peso_kg': 42},
      ),
    );
    await v1.queue.recordReceipt(
      ranch,
      OperationReceipt(
        operationId: id,
        status: ReceiptStatus.confirmed,
        receivedAt: DateTime.utc(2026, 11, 20),
      ),
    );
    await v1.drafts.save(
      const Draft(
        draftId: 'draft-v1',
        ranchId: ranch,
        kind: 'WEIGHT_CREATE',
        payload: {'peso_kg': 12},
      ),
    );
    await v1.close();
    final prior = await phone.rawOpen(phone.pathOf(accountA));
    final tables = await tableNames(prior);
    final snapshot = {
      for (final table in tables) table: await dump(prior, table),
    };
    await prior.close();

    final v2 = await phone.factory().open(accountA);
    bindDraftAccess(v2, ranch);
    addTearDown(v2.close);
    final op = await v2.queue.find(ranch, id);
    expect(op, isNotNull);
    expect(op!.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});
    expect(op.state, OperationState.confirmed);
    expect((await v2.queue.receipt(ranch, id))?.operationId, id);
    expect(
      (await v2.queue.find(ranch, correctionId))?.supersedesOperationId,
      id,
    );
    expect((await v2.drafts.find(ranch, 'draft-v1'))?.payload, {'peso_kg': 12});

    final db = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(db.close);
    expect(await readSchemaVersion(db), 4);
    expect(await dump(db, 'capture_intents'), isEmpty);
    for (final table in tables) {
      expect(await dump(db, table), snapshot[table]);
    }
  });

  test(
    'la intención conserva ámbito e identidad tras cerrar y reabrir',
    () async {
      final store = await phone.factory().open(accountA);
      await store.close();
      final db = await phone.rawOpen(phone.pathOf(accountA));
      final row = intent('intent-original');
      await db.insert('capture_intents', row);
      await expectLater(
        db.insert('capture_intents', row),
        sqliteError('UNIQUE constraint failed: capture_intents.intent_id'),
      );
      await expectLater(
        db.insert('capture_intents', {...row, 'ranch_id': 'other'}),
        sqliteError('UNIQUE constraint failed: capture_intents.intent_id'),
      );
      await db.close();

      final reopened = await phone.factory().open(accountA);
      await reopened.close();
      final check = await phone.rawOpen(phone.pathOf(accountA));
      addTearDown(check.close);
      expect((await dump(check, 'capture_intents')).single, {
        ...row,
        'state': 'PENDING',
        'draft_id': null,
        'operation_id': null,
        'capture_fingerprint': null,
      });
    },
  );

  test(
    'SQLite valida origen, estado, ámbito e integridad del vínculo',
    () async {
      final store = await phone.factory().open(accountA);
      bindDraftAccess(store, ranch, queueMaintenance: (_, _, _) => true);
      await store.drafts.save(
        const Draft(
          draftId: 'draft-linked',
          ranchId: ranch,
          kind: 'WEIGHT_CREATE',
          payload: {},
        ),
      );
      final operation = await enqueueTestOperation(
        store.queue,
        fakeOperation(),
      );
      await store.queue.recordReceipt(
        ranch,
        OperationReceipt(
          operationId: operation,
          status: ReceiptStatus.confirmed,
          receivedAt: DateTime.utc(2026, 11, 20),
        ),
      );
      final db = await phone.rawOpen(phone.pathOf(accountA));
      addTearDown(db.close);
      for (final overrides in [
        {'account_id': 'other'},
        {'draft_id': 'missing'},
        {'draft_id': 'draft-linked', 'ranch_id': 'other'},
        {'state': 'PROMOTED'},
      ]) {
        await expectLater(
          db.insert('capture_intents', {...intent('invalid'), ...overrides}),
          sqliteError('Invalid capture intent origin'),
        );
      }
      await expectLater(
        db.insert('capture_intents', {...intent('invalid'), 'section': ' '}),
        sqliteError('CHECK constraint failed'),
      );
      await expectLater(
        db.insert('capture_intents', {
          ...intent('invalid'),
          'operation_id': operation,
        }),
        sqliteError('CHECK constraint failed'),
      );
      await db.insert('capture_intents', {
        ...intent('linked'),
        'draft_id': 'draft-linked',
      });
      await expectLater(
        db.insert('capture_intents', {
          ...intent('duplicate-draft'),
          'draft_id': 'draft-linked',
        }),
        sqliteError('UNIQUE constraint failed: capture_intents.draft_id'),
      );
      await db.insert('capture_intents', intent('another'));
      await db.insert('capture_intents', {
        ...intent('wrong-device'),
        'device_id': 'other',
      });
      final promoted = {
        'state': 'PROMOTED',
        'operation_id': operation,
        'capture_fingerprint': fingerprint,
      };
      Future<int> change(String id, Map<String, Object?> values) => db.update(
        'capture_intents',
        values,
        where: 'intent_id = ?',
        whereArgs: [id],
      );

      await expectLater(
        change('wrong-device', promoted),
        sqliteError('Invalid capture intent promotion'),
      );
      await expectLater(
        change('linked', {...promoted, 'section': 'reproduction'}),
        sqliteError('Invalid capture intent promotion'),
      );
      await expectLater(
        change('linked', {...promoted, 'operation_id': 'missing'}),
        sqliteError('Invalid capture intent promotion'),
      );
      await expectLater(
        change('linked', {...promoted, 'capture_fingerprint': null}),
        sqliteError('CHECK constraint failed'),
      );
      await expectLater(
        change('linked', {...promoted, 'capture_fingerprint': 'z' * 64}),
        sqliteError('CHECK constraint failed'),
      );
      expect(await change('linked', promoted), 1);
      await expectLater(
        change('another', promoted),
        sqliteError('UNIQUE constraint failed: capture_intents.operation_id'),
      );
      await expectLater(
        change('linked', {'state': 'PENDING'}),
        sqliteError('Invalid capture intent promotion'),
      );

      expect(await store.drafts.delete(ranch, 'draft-linked'), isTrue);
      expect(await store.queue.purgeConfirmed(ranch), 1);
      await store.close();
      final rows = await db.query(
        'capture_intents',
        where: 'intent_id = ?',
        whereArgs: ['linked'],
      );
      expect(rows.single['operation_id'], operation);
      expect(rows.single['capture_fingerprint'], fingerprint);
      expect(await dump(db, 'operations'), isEmpty);
    },
  );

  test('una lista de migraciones con huecos se rechaza', () {
    expect(
      () => validateMigrations([
        schemaMigrations.first,
        Migration(3, (_) async {}),
      ]),
      throwsArgumentError,
    );
  });
}
