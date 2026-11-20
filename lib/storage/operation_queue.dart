import 'dart:convert';

import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'local_store_failure.dart';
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
  OperationQueue(this._db, {StorageClock? clock}) : _clock = clock ?? utcNow;

  final Database _db;
  final StorageClock _clock;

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

  /// Guarda [operation] completa en una transacción con estado `ON_DEVICE`.
  ///
  /// Lanza [DuplicateOperation] si el identificador ya existe (en cualquier
  /// rancho) y deja intacta la operación existente.
  Future<void> enqueue(QueuedOperation operation) async {
    final now = formatInstant(_clock());
    await _db.transaction((txn) async {
      final existing = await txn.query(
        'operations',
        columns: ['operation_id'],
        where: 'operation_id = ?',
        whereArgs: [operation.operationId],
      );
      if (existing.isNotEmpty) {
        throw DuplicateOperation(operation.operationId);
      }
      await txn.insert('operations', {
        'operation_id': operation.operationId,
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
        'state': OperationState.onDevice.code,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    });
  }

  /// Operación [operationId] del rancho [ranchId], o `null`.
  Future<QueuedOperation?> find(String ranchId, String operationId) async {
    final rows = await _db.query(
      'operations',
      where: 'ranch_id = ? AND operation_id = ?',
      whereArgs: [ranchId, operationId],
    );
    return rows.isEmpty ? null : QueuedOperation._fromRow(rows.single);
  }

  /// Operaciones pendientes del rancho, en orden de captura.
  Future<List<QueuedOperation>> pending(String ranchId) async {
    final rows = await _db.query(
      'operations',
      where: 'ranch_id = ? AND $_pendingSql',
      whereArgs: [ranchId],
      orderBy: 'created_at, rowid',
    );
    return [for (final row in rows) QueuedOperation._fromRow(row)];
  }

  /// Número de pendientes del rancho.
  Future<int> pendingCount(String ranchId) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM operations WHERE ranch_id = ? AND '
      '$_pendingSql',
      [ranchId],
    );
    return rows.single['n']! as int;
  }

  /// Pendientes de toda la cuenta desglosados por rancho (4.4).
  ///
  /// Solo devuelve conteos; ningún contenido de las operaciones.
  Future<Map<String, int>> pendingCountsByRanch() async {
    final rows = await _db.rawQuery(
      'SELECT ranch_id, COUNT(*) AS n FROM operations WHERE $_pendingSql '
      'GROUP BY ranch_id ORDER BY ranch_id',
    );
    return {
      for (final row in rows) row['ranch_id']! as String: row['n']! as int,
    };
  }

  /// Guarda [receipt] y aplica su estado a la operación en una transacción.
  ///
  /// Lanza [LocalRecordNotFound] si la operación no existe en [ranchId]; en
  /// ese caso no se escribe nada. Si el guardado del acuse falla, el estado
  /// de la operación tampoco cambia.
  Future<void> recordReceipt(String ranchId, OperationReceipt receipt) async {
    final now = formatInstant(_clock());
    await _db.transaction((txn) async {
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
    });
  }

  /// Marca el inicio o la interrupción de un envío sin acuse.
  ///
  /// Solo admite `ON_DEVICE` ↔ `SENDING`; el contenido y el identificador no
  /// cambian. Los demás estados llegan únicamente con un acuse
  /// ([recordReceipt]). Devuelve `false` si la operación no estaba en un
  /// estado de entrega.
  Future<bool> setDeliveryState(
    String ranchId,
    String operationId,
    OperationState state,
  ) async {
    if (state != OperationState.onDevice && state != OperationState.sending) {
      throw ArgumentError.value(state, 'state', 'solo ON_DEVICE o SENDING');
    }
    final updated = await _db.update(
      'operations',
      {'state': state.code, 'updated_at': formatInstant(_clock())},
      where: "ranch_id = ? AND operation_id = ? AND state IN ('ON_DEVICE', 'SENDING')",
      whereArgs: [ranchId, operationId],
    );
    return updated == 1;
  }

  /// Acuse guardado de la operación en [ranchId], o `null`.
  Future<OperationReceipt?> receipt(String ranchId, String operationId) async {
    final rows = await _db.query(
      'receipts',
      where: 'ranch_id = ? AND operation_id = ?',
      whereArgs: [ranchId, operationId],
    );
    return rows.isEmpty ? null : OperationReceipt._fromRow(rows.single);
  }

  /// Retira de la cola del rancho las operaciones `CONFIRMED` que tienen un
  /// acuse `CONFIRMED` guardado, junto con ese acuse. Nada más.
  ///
  /// Devuelve cuántas operaciones se retiraron.
  Future<int> purgeConfirmed(String ranchId) {
    return _db.transaction((txn) async {
      final rows = await txn.rawQuery(
        '''
SELECT o.operation_id FROM operations o
JOIN receipts r ON r.operation_id = o.operation_id AND r.ranch_id = o.ranch_id
WHERE o.ranch_id = ? AND o.state = 'CONFIRMED' AND r.status = 'CONFIRMED' ''',
        [ranchId],
      );
      var removed = 0;
      for (final row in rows) {
        final id = row['operation_id']! as String;
        await txn.delete(
          'receipts',
          where: 'ranch_id = ? AND operation_id = ?',
          whereArgs: [ranchId, id],
        );
        removed += await txn.delete(
          'operations',
          where: "ranch_id = ? AND operation_id = ? AND state = 'CONFIRMED'",
          whereArgs: [ranchId, id],
        );
      }
      return removed;
    });
  }
}
