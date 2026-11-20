import 'dart:convert';
import 'dart:math';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

import '../session/session_protection_ports.dart';
import 'draft_sections.dart';
import 'local_store_failure.dart';
import 'storage_admission.dart';
import 'storage_clock.dart';

/// Estado local de una operación (4.4 y ADR-005).
enum OperationState {
  onDevice('ON_DEVICE'),
  sending('SENDING'),
  confirmed('CONFIRMED'),
  evidencePending('EVIDENCE_PENDING'),
  underReview('UNDER_REVIEW'),
  conflict('CONFLICT'),
  rejected('REJECTED');

  const OperationState(this.code);

  /// Código guardado en la base.
  final String code;

  static OperationState fromCode(String code) =>
      values.firstWhere((state) => state.code == code);
}

/// Estado de un acuse del servidor (ADR-005).
enum ReceiptStatus {
  confirmed('CONFIRMED', OperationState.confirmed),
  evidencePending('EVIDENCE_PENDING', OperationState.evidencePending),
  underReview('UNDER_REVIEW', OperationState.underReview),
  conflict('CONFLICT', OperationState.conflict),
  rejected('REJECTED', OperationState.rejected);

  const ReceiptStatus(this.code, this.operationState);

  final String code;

  /// Estado local que adopta la operación al guardar este acuse.
  final OperationState operationState;

  static ReceiptStatus fromCode(String code) =>
      values.firstWhere((status) => status.code == code);
}

/// Captura confirmada en el teléfono, lista para entregarse (ADR-005).
///
/// La cuenta no es un campo: cada cuenta tiene su propia base.
final class QueuedOperation {
  QueuedOperation({
    required this.operationId,
    required this.ranchId,
    required this.deviceId,
    required this.kind,
    required this.payload,
    this.resourceId,
    this.baseVersion,
    this.supersedesOperationId,
    this.effectiveDate,
    this.authorizationRef,
    this.captureContext,
    this.state = OperationState.onDevice,
    this.createdAt,
    this.updatedAt,
  });

  final String operationId;
  final String ranchId;
  final String deviceId;

  /// Tipo de captura de la lista admitida por el contrato.
  final String kind;
  final String? resourceId;
  final int? baseVersion;
  final String? supersedesOperationId;

  /// Fecha efectiva declarada (AAAA-MM-DD), tal como se capturó.
  final String? effectiveDate;
  final String? authorizationRef;
  final Map<String, Object?>? captureContext;
  final Map<String, Object?> payload;
  final OperationState state;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  static QueuedOperation _fromRow(Map<String, Object?> row) {
    final context = row['capture_context'] as String?;
    return QueuedOperation(
      operationId: row['operation_id']! as String,
      ranchId: row['ranch_id']! as String,
      deviceId: row['device_id']! as String,
      kind: row['kind']! as String,
      resourceId: row['resource_id'] as String?,
      baseVersion: row['base_version'] as int?,
      supersedesOperationId: row['supersedes_operation_id'] as String?,
      effectiveDate: row['effective_date'] as String?,
      authorizationRef: row['authorization_ref'] as String?,
      captureContext: context == null ? null : decodeJsonObject(context),
      payload: decodeJsonObject(row['payload']! as String),
      state: OperationState.fromCode(row['state']! as String),
      createdAt: parseInstant(row['created_at']! as String),
      updatedAt: parseInstant(row['updated_at']! as String),
    );
  }
}

/// Datos de una captura nueva. La identidad se asigna al prepararla.
final class OperationCapture {
  const OperationCapture({
    required this.ranchId,
    required this.deviceId,
    required this.kind,
    required this.payload,
    this.resourceId,
    this.baseVersion,
    this.supersedesOperationId,
    this.effectiveDate,
    this.authorizationRef,
    this.captureContext,
  });

  final String ranchId;
  final String deviceId;
  final String kind;
  final Map<String, Object?> payload;
  final String? resourceId;
  final int? baseVersion;
  final String? supersedesOperationId;
  final String? effectiveDate;
  final String? authorizationRef;
  final Map<String, Object?>? captureContext;
}

/// Identidad de una captura concreta, asignada por su cola autorizada.
/// Tras un error de escritura, conservarla para reconciliar en su ámbito.
final class PreparedOperation {
  PreparedOperation._(this._owner, this._access, this.operationId, this._row);

  final Object _owner;
  final LocalStoreAccessContext _access;
  final String operationId;
  final Map<String, Object?> _row;
  _PreparationState _state = _PreparationState.ready;
}

enum _PreparationState { ready, writing, rejected, committed, uncertain }

/// Acuse durable recibido del servidor (ADR-005).
final class OperationReceipt {
  const OperationReceipt({
    required this.operationId,
    required this.status,
    required this.receivedAt,
    this.resourceId,
    this.resourceVersion,
    this.errorCode,
    this.errorMessage,
    this.storedAt,
  });

  final String operationId;
  final ReceiptStatus status;
  final DateTime receivedAt;
  final String? resourceId;
  final int? resourceVersion;
  final String? errorCode;
  final String? errorMessage;

  /// Momento en que se guardó localmente; lo asigna el repositorio.
  final DateTime? storedAt;

  static OperationReceipt _fromRow(Map<String, Object?> row) =>
      OperationReceipt(
        operationId: row['operation_id']! as String,
        status: ReceiptStatus.fromCode(row['status']! as String),
        receivedAt: parseInstant(row['received_at']! as String),
        resourceId: row['resource_id'] as String?,
        resourceVersion: row['resource_version'] as int?,
        errorCode: row['error_code'] as String?,
        errorMessage: row['error_message'] as String?,
        storedAt: parseInstant(row['stored_at']! as String),
      );
}

/// Cola local de capturas de una cuenta.
///
/// Invariantes:
/// - Toda lectura y escritura exige `ranchId` y no ve filas de otro rancho,
///   aunque reciba un identificador existente en otro ámbito.
/// - Un `operation_id` repetido se rechaza sin sobrescribir.
/// - No existe forma de borrar una operación sin confirmar; la única purga
///   retira operaciones `CONFIRMED` que tienen acuse `CONFIRMED` guardado.
/// - El acuse y el cambio de estado se guardan en la misma transacción.
///
/// El envío, los reintentos y el estado `SENDING` corresponden a la
/// sincronización (fuera de este módulo).
final class OperationQueue {
  OperationQueue(
    this._db, {
    required this._admit,
    required this._context,
    StorageClock? clock,
  }) : _clock = clock ?? utcNow;

  final Database _db;
  final StorageClock _clock;
  final StorageAdmission _admit;
  final LocalStoreAccessContext? Function() _context;
  final Object _owner = Object();

  static String _newOperationId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static void _requireKind(Object? kind, bool Function(String) allows) {
    final section = draftSections[kind];
    if (section == null || !allows(section)) throw const LocalAccessDenied();
  }

  static List<String> _kinds(bool Function(String) allows) {
    final kinds = [
      for (final entry in draftSections.entries)
        if (allows(entry.value)) entry.key,
    ];
    if (kinds.isEmpty) throw const LocalAccessDenied();
    return kinds;
  }

  static String _marks(List<String> kinds) =>
      List.filled(kinds.length, '?').join(', ');

  /// Estados que cuentan como pendientes: todo lo que aún no está confirmado.
  static const Set<OperationState> pendingStates = {
    OperationState.onDevice,
    OperationState.sending,
    OperationState.evidencePending,
    OperationState.underReview,
    OperationState.conflict,
    OperationState.rejected,
  };

  static final String _pendingSql =
      "state IN (${pendingStates.map((s) => "'${s.code}'").join(', ')})";

  /// Asigna un UUID v4 a la captura autorizada sin consultar identificadores
  /// existentes. Retener el resultado hasta conocer el desenlace de enqueue.
  Future<PreparedOperation> prepare(OperationCapture operation) =>
      _admit(operation.ranchId, OfflineCapability.capture, (allows) async {
        final context = _context();
        if (context == null ||
            context.identity.deviceId.isEmpty ||
            operation.deviceId != context.identity.deviceId ||
            context.authorizationId.isEmpty ||
            operation.authorizationRef != context.authorizationId) {
          throw const LocalAccessDenied();
        }
        _requireKind(operation.kind, allows);
        return PreparedOperation._(_owner, context, _newOperationId(), {
          'ranch_id': operation.ranchId,
          'device_id': operation.deviceId,
          'kind': operation.kind,
          'resource_id': operation.resourceId,
          'base_version': operation.baseVersion,
          'supersedes_operation_id': operation.supersedesOperationId,
          'effective_date': operation.effectiveDate,
          'authorization_ref': operation.authorizationRef,
          'capture_context': operation.captureContext == null
              ? null
              : jsonEncode(operation.captureContext),
          'payload': jsonEncode(operation.payload),
        });
      });

  /// Guarda una captura preparada, como máximo una vez y en su apertura.
  Future<void> enqueue(PreparedOperation operation) async {
    final write = StorageWrite();
    await _admit(
      operation._access.permission.ranchId,
      OfflineCapability.capture,
      (allows) async {
        if (!identical(operation._owner, _owner) ||
            operation._access != _context() ||
            operation._state != _PreparationState.ready) {
          throw const LocalAccessDenied();
        }
        final kind = operation._row['kind'];
        _requireKind(kind, allows);
        operation._state = _PreparationState.writing;
        try {
          final now = formatInstant(_clock());
          await write.transaction(_db, (txn) async {
            _requireKind(kind, allows);
            try {
              await txn.insert('operations', {
                ...operation._row,
                'operation_id': operation.operationId,
                'state': OperationState.onDevice.code,
                'created_at': now,
                'updated_at': now,
              }, conflictAlgorithm: ConflictAlgorithm.abort);
            } on DatabaseException catch (error) {
              if (error.isUniqueConstraintError()) {
                throw const LocalAccessDenied();
              }
              rethrow;
            }
            _requireKind(kind, allows);
            return true;
          });
          operation._state = _PreparationState.committed;
        } on LocalWriteConfirmationUnknown {
          operation._state = _PreparationState.uncertain;
          rethrow;
        } catch (_) {
          operation._state = _PreparationState.rejected;
          rethrow;
        }
      },
      write: write,
    );
  }

  /// Consults the original scope after a confirmed or uncertain commit.
  ///
  /// If the process exits after commit and the caller loses the UUID, pending()
  /// can recover authorized rows. Identifying the original capture then
  /// requires a durable link between that capture and its UUID.
  Future<QueuedOperation?> reconcile(PreparedOperation operation) async {
    final original = operation._access;
    final ranch = original.permission.ranchId;
    if ((operation._state != _PreparationState.committed &&
            operation._state != _PreparationState.uncertain) ||
        _context()?.identity != original.identity) {
      throw const LocalAccessDenied();
    }
    return _find(
      ranch,
      operation.operationId,
      originalKind: operation._row['kind']! as String,
    );
  }

  /// Operación [operationId] del rancho [ranchId], o `null`.
  Future<QueuedOperation?> find(String ranchId, String operationId) =>
      _find(ranchId, operationId);

  Future<QueuedOperation?> _find(
    String ranchId,
    String operationId, {
    String? originalKind,
  }) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    if (originalKind != null) _requireKind(originalKind, allows);
    final kinds = originalKind == null ? _kinds(allows) : [originalKind];
    final rows = await _db.query(
      'operations',
      where: 'ranch_id = ? AND operation_id = ? AND kind IN (${_marks(kinds)})',
      whereArgs: [ranchId, operationId, ...kinds],
    );
    return rows.isEmpty ? null : QueuedOperation._fromRow(rows.single);
  });

  /// Operaciones pendientes del rancho, en orden de captura.
  Future<List<QueuedOperation>> pending(String ranchId) =>
      _admit(ranchId, OfflineCapability.consult, (allows) async {
        final kinds = _kinds(allows);
        final rows = await _db.query(
          'operations',
          where: 'ranch_id = ? AND $_pendingSql AND kind IN (${_marks(kinds)})',
          whereArgs: [ranchId, ...kinds],
          orderBy: 'created_at, rowid',
        );
        return [for (final row in rows) QueuedOperation._fromRow(row)];
      });

  /// Número de pendientes del rancho.
  Future<int> pendingCount(String ranchId) => _admit(
    ranchId,
    OfflineCapability.consult,
    (allows) => _pendingCount(ranchId, _kinds(allows)),
  );

  Future<int> _pendingCount(String ranchId, List<String> kinds) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM operations WHERE ranch_id = ? AND '
      '$_pendingSql AND kind IN (${_marks(kinds)})',
      [ranchId, ...kinds],
    );
    return rows.single['n']! as int;
  }

  /// Conteo del rancho activo, si tiene pendientes autorizados.
  ///
  /// Solo devuelve conteos; ningún contenido de las operaciones.
  Future<Map<String, int>> pendingCountsByRanch() async {
    final ranchId = _context()?.permission.ranchId;
    if (ranchId == null) throw const LocalAccessDenied();
    return _admit(ranchId, OfflineCapability.consult, (allows) async {
      final count = await _pendingCount(ranchId, _kinds(allows));
      return {if (count != 0) ranchId: count};
    });
  }

  /// Guarda [receipt] y aplica su estado a la operación en una transacción.
  ///
  /// Lanza [LocalRecordNotFound] si la operación no existe en [ranchId]; en
  /// ese caso no se escribe nada. Si el guardado del acuse falla, el estado
  /// de la operación tampoco cambia.
  Future<void> recordReceipt(String ranchId, OperationReceipt receipt) async {
    final write = StorageWrite();
    await _admit(
      ranchId,
      null,
      (allows) async {
        final kinds = _kinds(allows);
        final now = formatInstant(_clock());
        await write.transaction(_db, (txn) async {
          final rows = await txn.query(
            'operations',
            columns: ['kind'],
            where:
                'ranch_id = ? AND operation_id = ? AND kind IN (${_marks(kinds)})',
            whereArgs: [ranchId, receipt.operationId, ...kinds],
          );
          if (rows.isEmpty) throw const LocalRecordNotFound('operación');
          final kind = rows.single['kind'];
          _requireKind(kind, allows);
          final updated = await txn.update(
            'operations',
            {'state': receipt.status.operationState.code, 'updated_at': now},
            where: 'ranch_id = ? AND operation_id = ?',
            whereArgs: [ranchId, receipt.operationId],
          );
          if (updated != 1) {
            throw const LocalRecordNotFound('operación');
          }
          await txn.rawInsert(
            '''
INSERT INTO receipts (operation_id, ranch_id, status, received_at,
  resource_id, resource_version, error_code, error_message, stored_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (operation_id) DO UPDATE SET
  status = excluded.status,
  received_at = excluded.received_at,
  resource_id = excluded.resource_id,
  resource_version = excluded.resource_version,
  error_code = excluded.error_code,
  error_message = excluded.error_message,
  stored_at = excluded.stored_at''',
            [
              receipt.operationId,
              ranchId,
              receipt.status.code,
              formatInstant(receipt.receivedAt),
              receipt.resourceId,
              receipt.resourceVersion,
              receipt.errorCode,
              receipt.errorMessage,
              now,
            ],
          );
          _requireKind(kind, allows);
          return true;
        });
      },
      write: write,
      maintenance: QueueMaintenanceAction.recordReceipt,
    );
  }

  /// Acuse guardado de la operación en [ranchId], o `null`.
  Future<OperationReceipt?> receipt(
    String ranchId,
    String operationId,
  ) => _admit(ranchId, OfflineCapability.consult, (allows) async {
    final kinds = _kinds(allows);
    final rows = await _db.rawQuery(
      'SELECT r.* FROM receipts r JOIN operations o '
      'ON r.operation_id = o.operation_id AND r.ranch_id = o.ranch_id '
      'WHERE o.ranch_id = ? AND o.operation_id = ? AND o.kind IN (${_marks(kinds)})',
      [ranchId, operationId, ...kinds],
    );
    return rows.isEmpty ? null : OperationReceipt._fromRow(rows.single);
  });

  /// Retira de la cola del rancho las operaciones `CONFIRMED` que tienen un
  /// acuse `CONFIRMED` guardado, junto con ese acuse. Nada más.
  ///
  /// Devuelve cuántas operaciones se retiraron.
  Future<int> purgeConfirmed(String ranchId) {
    final write = StorageWrite();
    return _admit(
      ranchId,
      null,
      (allows) async {
        final kinds = _kinds(allows);
        var removed = 0;
        await write.transaction(_db, (txn) async {
          final rows = await txn.rawQuery(
            '''
SELECT o.operation_id, o.kind FROM operations o
JOIN receipts r ON r.operation_id = o.operation_id AND r.ranch_id = o.ranch_id
WHERE o.ranch_id = ? AND o.state = 'CONFIRMED' AND r.status = 'CONFIRMED'
AND o.kind IN (${_marks(kinds)})''',
            [ranchId, ...kinds],
          );
          for (final row in rows) {
            _requireKind(row['kind'], allows);
            final id = row['operation_id']! as String;
            await txn.delete(
              'receipts',
              where: 'ranch_id = ? AND operation_id = ?',
              whereArgs: [ranchId, id],
            );
            removed += await txn.delete(
              'operations',
              where:
                  "ranch_id = ? AND operation_id = ? AND state = 'CONFIRMED'",
              whereArgs: [ranchId, id],
            );
          }
          for (final kind in rows.map((row) => row['kind']).toSet()) {
            _requireKind(kind, allows);
          }
          return removed != 0;
        });
        return removed;
      },
      write: write,
      maintenance: QueueMaintenanceAction.purgeConfirmed,
    );
  }
}
