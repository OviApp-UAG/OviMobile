// Shared with a separate test library, which has its own private types.
// ignore: use_string_in_part_of_directives
part of ovimobile_storage;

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

enum DownloadAccessAction { inspect, stage, activate, remove }

/// Trusted ADR-007 adapter. Returns complete verified section coverage for
/// this account/device and action, or null. For activation it must verify the
/// server confirmation and explicitly approve replacing [previous], including
/// its selection within each section. For staging it must verify the supplied
/// manifest and records against the authenticated transfer.
/// There is no production adapter yet.
typedef _DownloadCoverageVerifier = Set<String>? Function(
  LocalStoreAccessContext context,
  DownloadAccessAction action,
  DownloadPackage package, {
  DownloadPackage? previous,
  List<DownloadRecord>? records,
});

/// Copias de consulta de una cuenta (ADR-007).
final class DownloadRepository {
  DownloadRepository._(
    this._db, {
    required this._admit,
    required this._context,
    required this._verifier,
    required this.supportsDelivery,
    StorageClock? clock,
  }) : _clock = clock ?? utcNow;

  // Local section names already used by MOB-002 and MOB-006.
  static final _sections = {'animals', ...draftSections.values};
  final Database _db;
  final bool supportsDelivery;
  String get _visibleDownloads =>
      supportsDelivery ? 'visible_downloads' : 'download_packages';
  final StorageAdmission _admit;
  final LocalStoreAccessContext? Function() _context;
  final _DownloadCoverageVerifier? Function() _verifier;
  final StorageClock _clock;

  List<String> _consultable(bool Function(String) allows, [String? section]) {
    final sections = [
      for (final known in _sections)
        if ((section == null || known == section) && allows(known)) known,
    ];
    if (sections.isEmpty) throw const LocalAccessDenied();
    return sections;
  }

  _DownloadCoverageVerifier _requireVerifier() {
    final verifier = _verifier();
    if (verifier == null) throw const LocalAccessDenied();
    return verifier;
  }

  Set<String> _coverage(
    DownloadAccessAction action,
    DownloadPackage package,
    bool Function(String) allows, {
    DownloadPackage? previous,
    List<DownloadRecord>? records,
  }) {
    final context = _context();
    if (context == null || package.ranchId != context.permission.ranchId) {
      throw const LocalAccessDenied();
    }
    final verified = _requireVerifier()(
      context,
      action,
      package,
      previous: previous,
      records: records,
    );
    if (verified == null ||
        verified.isEmpty ||
        !verified.every(
          (section) => _sections.contains(section) && allows(section),
        )) {
      throw const LocalAccessDenied();
    }
    return Set.of(verified);
  }

  Future<void> _checkStoredCoverage(
    DatabaseExecutor db,
    DownloadPackage package,
    Set<String> coverage,
  ) async {
    final rows = await db.query(
      'download_records',
      distinct: true,
      columns: ['section'],
      where: 'ranch_id = ? AND download_id = ?',
      whereArgs: [package.ranchId, package.downloadId],
    );
    if (rows.any((row) => !coverage.contains(row['section']))) {
      throw const LocalAccessDenied();
    }
  }

  Future<DownloadPackage?> _package(
    DatabaseExecutor db,
    String ranchId,
    DownloadStatus status, [
    String? id,
  ]) async {
    final rows = await db.query(
      _visibleDownloads,
      where:
          'ranch_id = ? AND status = ?${id == null ? '' : ' AND download_id = ?'}',
      whereArgs: [ranchId, status.code, ?id],
    );
    if (rows.isEmpty) return null;
    try {
      return DownloadPackage._fromRow(rows.single);
    } on FormatException {
      throw const LocalAccessDenied();
    }
  }

  /// Guarda toda la copia en preparación, con cobertura verificada.
  Future<void> saveStaging(
    DownloadPackage package,
    Iterable<DownloadRecord> records,
  ) async {
    final write = StorageWrite();
    await _admit(package.ranchId, OfflineCapability.consult, (allows) async {
      _consultable(allows);
      _requireVerifier();
      final now = formatInstant(_clock());
      final row = {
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
      };
      final snapshot = DownloadPackage._fromRow(row);
      final recordRows = [
        for (final record in records)
          {
            'download_id': package.downloadId,
            'section': record.section,
            'resource_id': record.resourceId,
            'ranch_id': package.ranchId,
            'resource_version': record.resourceVersion,
            'payload': jsonEncode(record.payload),
          },
      ];
      final snapshotRecords = List<DownloadRecord>.unmodifiable(
        recordRows.map(DownloadRecord._fromRow),
      );
      Set<String> check() {
        final coverage = _coverage(
          DownloadAccessAction.stage,
          snapshot,
          allows,
          records: snapshotRecords,
        );
        if (recordRows.any((row) => !coverage.contains(row['section']))) {
          throw const LocalAccessDenied();
        }
        return coverage;
      }

      check();
      await write.transaction(_db, (txn) async {
        check();
        try {
          await txn.insert('download_packages', row);
          if (supportsDelivery) {
            final access = _context();
            if (access == null) throw const LocalAccessDenied();
            await txn.insert('download_grants', {
              'download_id': package.downloadId,
              'device_id': access.identity.deviceId,
              'authorization_ref': access.authorizationId,
            });
          }
        } on DatabaseException catch (error) {
          if (error.isUniqueConstraintError()) {
            throw const LocalIdentityConflict('paquete de descarga');
          }
          rethrow;
        }
        final batch = txn.batch();
        for (final record in recordRows) {
          batch.insert('download_records', record);
        }
        await batch.commit(noResult: true);
        check();
        return true;
      });
    }, write: write);
  }

  /// Reemplaza la copia activa en una sola transacción autorizada.
  Future<void> activate(String ranchId, String downloadId) async {
    final write = StorageWrite();
    await _admit(ranchId, OfflineCapability.consult, (allows) async {
      _consultable(allows);
      _requireVerifier();
      final now = formatInstant(_clock());
      await write.transaction(_db, (txn) async {
        final staged = await _package(
          txn,
          ranchId,
          DownloadStatus.staging,
          downloadId,
        );
        if (staged == null) {
          throw const LocalRecordNotFound('paquete de descarga');
        }
        final previous = await _package(txn, ranchId, DownloadStatus.active);
        Set<String> check() {
          final coverage = _coverage(
            DownloadAccessAction.activate,
            staged,
            allows,
            previous: previous,
          );
          if (previous != null &&
              !coverage.containsAll(
                _coverage(DownloadAccessAction.inspect, previous, allows),
              )) {
            throw const LocalAccessDenied();
          }
          return coverage;
        }

        final coverage = check();
        await _checkStoredCoverage(txn, staged, coverage);
        if (previous != null) {
          await _checkStoredCoverage(
            txn,
            previous,
            _coverage(DownloadAccessAction.inspect, previous, allows),
          );
        }
        check();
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
        check();
        return true;
      });
    }, write: write);
  }

  /// Devuelve el manifiesto únicamente con permiso sobre toda su cobertura.
  Future<DownloadPackage?> activePackage(String ranchId) =>
      _admit(ranchId, OfflineCapability.consult, (allows) async {
        _consultable(allows);
        return _db.transaction((txn) async {
          final package = await _package(txn, ranchId, DownloadStatus.active);
          if (package == null) return null;
          final coverage = _coverage(
            DownloadAccessAction.inspect,
            package,
            allows,
          );
          await _checkStoredCoverage(txn, package, coverage);
          return package;
        });
      });

  /// Devuelve solo registros activos de secciones autorizadas.
  Future<List<DownloadRecord>> activeRecords(
    String ranchId, {
    String? section,
  }) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    final sections = _consultable(allows, section);
    final marks = List.filled(sections.length, '?').join(', ');
    final rows = await _db.rawQuery(
      '''
SELECT r.* FROM download_records r
JOIN $_visibleDownloads p
  ON p.download_id = r.download_id AND p.ranch_id = r.ranch_id
WHERE r.ranch_id = ? AND p.status = 'ACTIVE' AND r.section IN ($marks)
ORDER BY r.section, r.resource_id''',
      [ranchId, ...sections],
    );
    return [for (final row in rows) DownloadRecord._fromRow(row)];
  });

  /// Retira las copias verificadas del rancho sin tocar capturas ni acuses.
  Future<int> removeDownloads(String ranchId) async {
    final write = StorageWrite();
    return _admit(ranchId, OfflineCapability.consult, (allows) async {
      _consultable(allows);
      _requireVerifier();
      var removed = 0;
      await write.transaction(_db, (txn) async {
        final rows = await txn.query(
          'download_packages',
          where: 'ranch_id = ?',
          whereArgs: [ranchId],
        );
        final packages = rows.map(DownloadPackage._fromRow).toList();
        for (final package in packages) {
          final coverage = _coverage(
            DownloadAccessAction.remove,
            package,
            allows,
          );
          await _checkStoredCoverage(txn, package, coverage);
        }
        for (final package in packages) {
          _coverage(DownloadAccessAction.remove, package, allows);
        }
        removed = await txn.delete(
          'download_packages',
          where: 'ranch_id = ?',
          whereArgs: [ranchId],
        );
        for (final package in packages) {
          _coverage(DownloadAccessAction.remove, package, allows);
        }
        return removed != 0;
      });
      return removed;
    }, write: write);
  }
}
