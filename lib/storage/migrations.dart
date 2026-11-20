import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'local_store_failure.dart';

/// Paso de migración: lleva el esquema de `version - 1` a [version].
///
/// [apply] recibe la transacción común; nunca debe usar la base fuera de
/// ella, borrar el archivo ni recrear tablas con datos para «arreglar» algo.
final class Migration {
  const Migration(this.version, this.apply);

  final int version;
  final Future<void> Function(Transaction txn) apply;
}

/// Lee `PRAGMA user_version`.
Future<int> readSchemaVersion(DatabaseExecutor db) async {
  final rows = await db.rawQuery('PRAGMA user_version');
  return rows.first.values.first! as int;
}

/// Comprueba que [migrations] sea 1, 2, …, n sin huecos ni repeticiones.
void validateMigrations(List<Migration> migrations) {
  for (var i = 0; i < migrations.length; i++) {
    if (migrations[i].version != i + 1) {
      throw ArgumentError.value(
        migrations[i].version,
        'migrations',
        'Las versiones deben ser consecutivas desde 1',
      );
    }
  }
}

/// Aplica las migraciones pendientes de [migrations] a [db].
///
/// - Todas las pendientes y el nuevo `user_version` se aplican en **una sola
///   transacción**: ante cualquier error se revierte todo y se lanza
///   [MigrationFailed]; la base queda exactamente como estaba.
/// - Una base con versión mayor que la última conocida se rechaza con
///   [SchemaNewerThanApp] sin modificarla.
/// - [onCreate] se ejecuta dentro de la misma transacción solo cuando la base
///   estaba vacía (versión 0).
///
/// Devuelve la versión final.
Future<int> runMigrations(
  Database db,
  List<Migration> migrations, {
  Future<void> Function(Transaction txn)? onCreate,
}) async {
  validateMigrations(migrations);
  final latest = migrations.length;
  final current = await readSchemaVersion(db);
  if (current > latest) {
    throw SchemaNewerThanApp(found: current, supported: latest);
  }
  if (current == latest) {
    return current;
  }

  int? running;
  try {
    await db.transaction((txn) async {
      for (final migration in migrations.skip(current)) {
        running = migration.version;
        await migration.apply(txn);
      }
      running = null;
      if (current == 0 && onCreate != null) {
        await onCreate(txn);
      }
      // `user_version` forma parte de la transacción: si algo falla después,
      // también se revierte.
      await txn.execute('PRAGMA user_version = $latest');
    });
  } catch (error) {
    throw MigrationFailed(
      fromVersion: current,
      toVersion: latest,
      failedVersion: running,
      cause: error,
    );
  }

  final reached = await readSchemaVersion(db);
  if (reached != latest) {
    throw MigrationFailed(fromVersion: current, toVersion: latest);
  }
  return reached;
}
