import 'dart:convert';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'local_store_failure.dart';
import 'storage_clock.dart';

/// Captura que la persona aún no confirma. No forma parte de la cola.
final class Draft {
  const Draft({
    required this.draftId,
    required this.ranchId,
    required this.kind,
    required this.payload,
    this.createdAt,
    this.updatedAt,
  });

  final String draftId;
  final String ranchId;
  final String kind;
  final Map<String, Object?> payload;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  static Draft _fromRow(Map<String, Object?> row) => Draft(
    draftId: row['draft_id']! as String,
    ranchId: row['ranch_id']! as String,
    kind: row['kind']! as String,
    payload: decodeJsonObject(row['payload']! as String),
    createdAt: parseInstant(row['created_at']! as String),
    updatedAt: parseInstant(row['updated_at']! as String),
  );
}

/// Borradores de una cuenta, siempre dentro de un rancho.
///
/// Eliminar un borrador es una acción explícita de la persona; es distinto
/// de la cola, cuyas operaciones pendientes no se pueden borrar.
final class DraftRepository {
  DraftRepository(this._db, {StorageClock? clock}) : _clock = clock ?? utcNow;

  final Database _db;
  final StorageClock _clock;

  /// Crea o actualiza [draft] en su rancho.
  ///
  /// Lanza [LocalIdentityConflict] si el identificador ya pertenece a otro
  /// rancho; esa fila no se modifica.
  Future<void> save(Draft draft) async {
    final now = formatInstant(_clock());
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'drafts',
        columns: ['ranch_id'],
        where: 'draft_id = ?',
        whereArgs: [draft.draftId],
      );
      if (rows.isEmpty) {
        await txn.insert('drafts', {
          'draft_id': draft.draftId,
          'ranch_id': draft.ranchId,
          'kind': draft.kind,
          'payload': jsonEncode(draft.payload),
          'created_at': now,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.abort);
        return;
      }
      if (rows.single['ranch_id'] != draft.ranchId) {
        throw const LocalIdentityConflict('borrador');
      }
      await txn.update(
        'drafts',
        {
          'kind': draft.kind,
          'payload': jsonEncode(draft.payload),
          'updated_at': now,
        },
        where: 'ranch_id = ? AND draft_id = ?',
        whereArgs: [draft.ranchId, draft.draftId],
      );
    });
  }

  /// Borrador [draftId] del rancho, o `null`.
  Future<Draft?> find(String ranchId, String draftId) async {
    final rows = await _db.query(
      'drafts',
      where: 'ranch_id = ? AND draft_id = ?',
      whereArgs: [ranchId, draftId],
    );
    return rows.isEmpty ? null : Draft._fromRow(rows.single);
  }

  /// Borradores del rancho, del más reciente al más antiguo.
  Future<List<Draft>> list(String ranchId) async {
    final rows = await _db.query(
      'drafts',
      where: 'ranch_id = ?',
      whereArgs: [ranchId],
      orderBy: 'updated_at DESC, rowid DESC',
    );
    return [for (final row in rows) Draft._fromRow(row)];
  }

  /// Elimina el borrador si existe en el rancho. Devuelve si se eliminó.
  Future<bool> delete(String ranchId, String draftId) async {
    final removed = await _db.delete(
      'drafts',
      where: 'ranch_id = ? AND draft_id = ?',
      whereArgs: [ranchId, draftId],
    );
    return removed == 1;
  }
}
