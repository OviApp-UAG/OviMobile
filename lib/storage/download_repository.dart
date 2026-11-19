import 'dart:convert';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'local_store_failure.dart';
import 'storage_clock.dart';

/// Estado local de un paquete de consulta (ADR-007).
enum DownloadStatus {
  /// Guardado pero todavía no visible para consulta.
  staging('STAGING'),

  /// Copia de consulta vigente del rancho.
  active('ACTIVE');

  const DownloadStatus(this.code);

  final String code;

  static DownloadStatus fromCode(String code) =>
      values.firstWhere((status) => status.code == code);
}

/// Metadatos de un paquete de descarga.
final class DownloadPackage {
  const DownloadPackage({
    required this.downloadId,
    required this.ranchId,
    required this.schemaVersion,
    required this.asOf,
    required this.manifest,
    this.offlineExpiresAt,
    this.status = DownloadStatus.staging,
    this.createdAt,
    this.activatedAt,
  });

  final String downloadId;
  final String ranchId;
  final int schemaVersion;
  final DateTime asOf;
  final DateTime? offlineExpiresAt;
  final DownloadStatus status;
  final Map<String, Object?> manifest;
  final DateTime? createdAt;
  final DateTime? activatedAt;

  static DownloadPackage _fromRow(Map<String, Object?> row) {
    final expires = row['offline_expires_at'] as String?;
    final activated = row['activated_at'] as String?;
    return DownloadPackage(
      downloadId: row['download_id']! as String,
      ranchId: row['ranch_id']! as String,
      schemaVersion: row['schema_version']! as int,
      asOf: parseInstant(row['as_of']! as String),
      offlineExpiresAt: expires == null ? null : parseInstant(expires),
      status: DownloadStatus.fromCode(row['status']! as String),
      manifest: decodeJsonObject(row['manifest']! as String),
      createdAt: parseInstant(row['created_at']! as String),
      activatedAt: activated == null ? null : parseInstant(activated),
    );
  }
}

/// Registro de consulta dentro de un paquete. Su rancho es el del paquete.
final class DownloadRecord {
  const DownloadRecord({
    required this.section,
    required this.resourceId,
    required this.payload,
    this.resourceVersion,
  });

  final String section;
  final String resourceId;
  final int? resourceVersion;
  final Map<String, Object?> payload;

  static DownloadRecord _fromRow(Map<String, Object?> row) => DownloadRecord(
    section: row['section']! as String,
    resourceId: row['resource_id']! as String,
    resourceVersion: row['resource_version'] as int?,
    payload: decodeJsonObject(row['payload']! as String),
  );
}

/// Copias de consulta de una cuenta (ADR-007).
///
/// Están separadas de la cola: guardar, activar o retirar copias nunca toca
/// operaciones, acuses ni borradores.
final class DownloadRepository {
  DownloadRepository(this._db, {StorageClock? clock})
    : _clock = clock ?? utcNow;

  final Database _db;
  final StorageClock _clock;

  /// Guarda [package] en `STAGING` con sus [records], todo o nada.
  ///
  /// Lanza [LocalIdentityConflict] si el `download_id` ya existe.
  Future<void> saveStaging(
    DownloadPackage package,
    Iterable<DownloadRecord> records,
  ) async {
    final now = formatInstant(_clock());
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'download_packages',
        columns: ['download_id'],
        where: 'download_id = ?',
        whereArgs: [package.downloadId],
      );
      if (existing.isNotEmpty) {
        throw const LocalIdentityConflict('paquete de descarga');
      }
      await txn.insert('download_packages', {
        'download_id': package.downloadId,
        'ranch_id': package.ranchId,
        'schema_version': package.schemaVersion,
        'as_of': formatInstant(package.asOf),
        'offline_expires_at': package.offlineExpiresAt == null
            ? null
            : formatInstant(package.offlineExpiresAt!),
        'status': DownloadStatus.staging.code,
        'manifest': jsonEncode(package.manifest),
        'created_at': now,
        'activated_at': null,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
      final batch = txn.batch();
      for (final record in records) {
        batch.insert('download_records', {
          'download_id': package.downloadId,
          'section': record.section,
          'resource_id': record.resourceId,
          'ranch_id': package.ranchId,
          'resource_version': record.resourceVersion,
          'payload': jsonEncode(record.payload),
        }, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await batch.commit(noResult: true);
    });
  }

  /// Activa el paquete [downloadId] del rancho y retira, en la misma
  /// transacción, la copia activa anterior de ese rancho.
  ///
  /// Si algo falla, la copia anterior sigue activa. Lanza
  /// [LocalRecordNotFound] si el paquete no está en `STAGING` en [ranchId].
  Future<void> activate(String ranchId, String downloadId) async {
    final now = formatInstant(_clock());
    await _db.transaction((txn) async {
      final staged = await txn.query(
        'download_packages',
        columns: ['download_id'],
        where: 'ranch_id = ? AND download_id = ? AND status = ?',
        whereArgs: [ranchId, downloadId, DownloadStatus.staging.code],
      );
      if (staged.isEmpty) {
        throw const LocalRecordNotFound('paquete de descarga');
      }
      await txn.delete(
        'download_packages',
        where: 'ranch_id = ? AND status = ?',
        whereArgs: [ranchId, DownloadStatus.active.code],
      );
      await txn.update(
        'download_packages',
        {'status': DownloadStatus.active.code, 'activated_at': now},
        where: 'ranch_id = ? AND download_id = ?',
        whereArgs: [ranchId, downloadId],
      );
    });
  }

  /// Copia activa del rancho, o `null`.
  Future<DownloadPackage?> activePackage(String ranchId) async {
    final rows = await _db.query(
      'download_packages',
      where: 'ranch_id = ? AND status = ?',
      whereArgs: [ranchId, DownloadStatus.active.code],
    );
    return rows.isEmpty ? null : DownloadPackage._fromRow(rows.single);
  }

  /// Registros de la copia activa del rancho; opcionalmente, de una sección.
  ///
  /// Los paquetes en `STAGING` nunca se leen aquí.
  Future<List<DownloadRecord>> activeRecords(
    String ranchId, {
    String? section,
  }) async {
    final rows = await _db.rawQuery(
      '''
SELECT r.* FROM download_records r
JOIN download_packages p
  ON p.download_id = r.download_id AND p.ranch_id = r.ranch_id
WHERE r.ranch_id = ? AND p.status = 'ACTIVE'
  ${section == null ? '' : 'AND r.section = ?'}
ORDER BY r.section, r.resource_id''',
      [ranchId, ?section],
    );
    return [for (final row in rows) DownloadRecord._fromRow(row)];
  }

  /// Retira todas las copias de consulta del rancho (activas y en
  /// preparación). No toca la cola, los acuses ni los borradores.
  ///
  /// Devuelve cuántos paquetes se retiraron.
  Future<int> removeDownloads(String ranchId) => _db.delete(
    'download_packages',
    where: 'ranch_id = ?',
    whereArgs: [ranchId],
  );
}
