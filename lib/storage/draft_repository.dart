import 'dart:convert';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../session/session_protection_ports.dart';
import 'draft_sections.dart';
import 'local_store_failure.dart';
import 'storage_admission.dart';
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
  DraftRepository(
    this._db, {
    required this._admit,
    StorageClock? clock,
    required this._context,
    required this.supportsDelivery,
  }) : _clock = clock ?? utcNow;

  final Database _db;
  final StorageClock _clock;
  final LocalStoreAccessContext? Function() _context;
  final bool supportsDelivery;
  String get _visibleDrafts => supportsDelivery ? 'visible_drafts' : 'drafts';
  final StorageAdmission _admit;

  /// Crea o actualiza [draft] en su rancho.
  Future<void> save(Draft draft) {
    final write = StorageWrite();
    return _admit(draft.ranchId, OfflineCapability.capture, (allows) async {
      _requireKind(draft.kind, allows);
      final now = formatInstant(_clock());
      await write.transaction(_db, (txn) async {
        final rows = await txn.query(
          'drafts',
          columns: ['ranch_id', 'kind'],
          where: 'draft_id = ?',
          whereArgs: [draft.draftId],
        );
        if (rows.isEmpty) {
          _requireKind(draft.kind, allows);
          await txn.insert('drafts', {
            'draft_id': draft.draftId,
            'ranch_id': draft.ranchId,
            'kind': draft.kind,
            'payload': jsonEncode(draft.payload),
            'created_at': now,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.abort);
        } else {
          final row = rows.single;
          if (row['ranch_id'] != draft.ranchId) throw const LocalAccessDenied();
          if ((await txn.query(
            _visibleDrafts,
            columns: ['draft_id'],
            where: 'draft_id = ?',
            whereArgs: [draft.draftId],
          )).isEmpty) {
            throw const LocalAccessDenied();
          }
          _requireKind(row['kind'], allows);
          _requireKind(draft.kind, allows);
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
          _requireKind(row['kind'], allows);
        }
        if (supportsDelivery) {
          final access = _context();
          if (access == null) throw const LocalAccessDenied();
          await txn.insert('draft_grants', {
            'draft_id': draft.draftId,
            'device_id': access.identity.deviceId,
            'authorization_ref': access.authorizationId,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        _requireKind(draft.kind, allows);
        return true;
      });
    }, write: write);
  }

  /// Borrador [draftId] del rancho, o `null`.
  Future<Draft?> find(
    String ranchId,
    String draftId,
  ) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    final kinds = _allowedKinds(allows);
    final rows = await _db.query(
      _visibleDrafts,
      where:
          'ranch_id = ? AND draft_id = ? AND kind IN (${_placeholders(kinds)})',
      whereArgs: [ranchId, draftId, ...kinds],
    );
    return rows.isEmpty ? null : Draft._fromRow(rows.single);
  });

  /// Borradores del rancho, del más reciente al más antiguo.
  Future<List<Draft>> list(String ranchId) =>
      _admit(ranchId, OfflineCapability.consult, (allows) async {
        final kinds = _allowedKinds(allows);
        final rows = await _db.query(
          _visibleDrafts,
          where: 'ranch_id = ? AND kind IN (${_placeholders(kinds)})',
          whereArgs: [ranchId, ...kinds],
          orderBy: 'updated_at DESC, rowid DESC',
        );
        return [for (final row in rows) Draft._fromRow(row)];
      });

  /// Elimina el borrador si existe en el rancho. Devuelve si se eliminó.
  Future<bool> delete(String ranchId, String draftId) {
    final write = StorageWrite();
    return _admit(ranchId, OfflineCapability.capture, (allows) {
      final kinds = _allowedKinds(allows);
      return write.transaction(_db, (txn) async {
        final rows = await txn.query(
          _visibleDrafts,
          columns: ['kind'],
          where:
              'ranch_id = ? AND draft_id = ? AND kind IN (${_placeholders(kinds)})',
          whereArgs: [ranchId, draftId, ...kinds],
        );
        if (rows.isEmpty) return false;
        final kind = rows.single['kind'];
        _requireKind(kind, allows);
        final removed = await txn.delete(
          'drafts',
          where: 'ranch_id = ? AND draft_id = ?',
          whereArgs: [ranchId, draftId],
        );
        _requireKind(kind, allows);
        return removed == 1;
      });
    }, write: write);
  }

  static void _requireKind(Object? kind, bool Function(String) allows) {
    final section =
        draftSections[kind == 'birth-draft' ? 'BIRTH_CREATE' : kind];
    if (section == null || !allows(section)) throw const LocalAccessDenied();
  }

  static List<String> _allowedKinds(bool Function(String) allows) {
    final kinds = [
      for (final entry in draftSections.entries)
        if (allows(entry.value)) entry.key,
    ];
    if (kinds.isEmpty) throw const LocalAccessDenied();
    // Legacy MOB-016 rows are readable under the same reproduction grant.
    // This alias is private to drafts and never enters the operation queue.
    if (kinds.contains('BIRTH_CREATE')) kinds.add('birth-draft');
    return kinds;
  }

  static String _placeholders(List<String> kinds) =>
      List.filled(kinds.length, '?').join(', ');
}
