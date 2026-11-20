// Motor de migraciones y esquema v1 (RNF-07: integridad).

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/migrations.dart';
import 'package:ovimobile/storage/schema.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/storage_fakes.dart';

const accountA = 'cuenta-ficticia-a';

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
  await txn.execute('CREATE TABLE tabla_prueba_v2 (x TEXT)');
  await txn.execute("UPDATE operations SET kind = 'ALTERADO_PRUEBA'");
  throw StateError('falla de prueba a la mitad de v2');
});

/// v2 de prueba correcta: agrega una columna conservando los datos.
final goodV2 = Migration(2, (txn) async {
  await txn.execute('ALTER TABLE drafts ADD COLUMN etiqueta_prueba TEXT');
});

void main() {
  late FakePhone phone;

  setUp(() async => phone = await FakePhone.create());
  tearDown(() => phone.dispose());

  test('una base nueva llega a v1 con todas las tablas y su cuenta', () async {
    final store = await phone.factory().open(accountA);
    await store.close();

    final db = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(db.close);
    expect(await readSchemaVersion(db), 1);
    expect(currentSchemaVersion, 1);
    expect(await tableNames(db), {
      'meta',
      'operations',
      'receipts',
      'drafts',
      'download_packages',
      'download_records',
    });
    final meta = await dump(db, 'meta');
    expect(meta.firstWhere((r) => r['key'] == 'account_id')['value'], accountA);
    expect(meta.map((r) => r['key']), containsAll(['created_at']));
  });

  test('reabrir una base en v1 no cambia nada', () async {
    final first = await phone.factory().open(accountA);
    bindDraftAccess(first, 'rancho-ficticio-1');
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
    expect(await readSchemaVersion(after), 1);
    expect(await dump(after, 'operations'), before);
    expect(
      await after.rawQuery('SELECT sql FROM sqlite_master ORDER BY name'),
      schemaBefore,
    );
  });

  test('una v2 que falla a la mitad se revierte: la base sigue en v1 y los '
      'pendientes siguen íntegros', () async {
    final v1 = await phone.factory().open(accountA);
    bindDraftAccess(v1, 'rancho-ficticio-1');
    await enqueueTestOperation(v1.queue, fakeOperation());
    await enqueueTestOperation(v1.queue, fakeOperation());
    await v1.close();

    final db = await phone.rawOpen(phone.pathOf(accountA));
    final before = await dump(db, 'operations');
    await db.close();

    final withV2 = phone.factory(migrations: [...schemaMigrations, failingV2]);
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
    expect(await dump(after, 'operations'), before);

    // La app actual (v1) sigue abriendo la base con sus pendientes.
    final reopened = await phone.factory().open(accountA);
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
            .having((f) => f.supported, 'supported', 1),
      ),
    );

    final after = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(after.close);
    expect(await readSchemaVersion(after), 7);
    expect(await dump(after, 'operations'), before);
  });

  test('una v2 correcta conserva los datos', () async {
    final v1 = await phone.factory().open(accountA);
    bindDraftAccess(v1, 'rancho-ficticio-1');
    final id = await enqueueTestOperation(v1.queue, fakeOperation());
    await v1.close();

    final v2 = await phone
        .factory(migrations: [...schemaMigrations, goodV2])
        .open(accountA);
    bindDraftAccess(v2, 'rancho-ficticio-1');
    addTearDown(v2.close);
    final op = await v2.queue.find('rancho-ficticio-1', id);
    expect(op, isNotNull);
    expect(op!.payload, {'peso_kg': 41.5, 'nota': 'dato ficticio'});

    final db = await phone.rawOpen(phone.pathOf(accountA));
    addTearDown(db.close);
    expect(await readSchemaVersion(db), 2);
  });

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
