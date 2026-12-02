/// Implementación de [TransferService] contra OviAPI (DOC-002 1.6.9,
/// ADR-001, ADR-002, ADR-003 y ADR-005).
///
/// OviAPI todavía no publica estas rutas (API-047); esta clase
/// sigue el contrato tal como está escrito.
library;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'transfer_models.dart';
import 'transfer_service.dart';
import 'transfer_texts.dart';

/// Ruta de las transferencias del rancho [ranchId], relativa a `/api/v1/`.
String ranchTransfersPath(String ranchId) => 'ranches/$ranchId/transfers/';

final RegExp _folioField = RegExp(r'^folios_destino\[(\d+)\]');

/// Consulta y escribe transferencias con [ApiClient]. No reintenta.
final class ApiTransferService implements TransferService {
  ApiTransferService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final OperationReceiptLookup _receipts;

  static const UserMessage _unrecognized = UserMessage(
    title: 'El servidor respondió de una forma que esta versión no reconoce.',
    action:
        'Intenta de nuevo más tarde. Si continúa, avisa a soporte: puede que '
        'la aplicación necesite actualizarse.',
  );

  @override
  Future<ReceiptLookupResult> lookupOperation(String operationId) =>
      _receipts.lookup(operationId);

  @override
  Future<TransferListResult> listTransfers({
    required String ranchId,
    required TransferDirection direction,
    int page = 1,
  }) async {
    if (!isTransferUuid(ranchId) || page < 1) {
      return const TransferListFailed(message: _unrecognized);
    }
    final result = await _client.get(
      '${ranchTransfersPath(ranchId)}?direction=${direction.code}'
      '&page=$page&page_size=$transferPageSize',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = meta['pagination'];
        final hasNext = pagination is Map<String, Object?>
            ? pagination['has_next']
            : null;
        if (data is! List<Object?> ||
            hasNext is! bool ||
            data.length > transferPageSize) {
          return TransferListFailed(
            message: _unrecognized,
            supportReference: result.requestId,
          );
        }
        final transfers = <TransferRecord>[];
        for (final raw in data) {
          final record = TransferRecord.tryParse(raw);
          // Cada elemento debe involucrar a este rancho en el lado pedido;
          // otro rancho o el lado contrario no se muestran.
          if (record == null ||
              (direction == TransferDirection.outgoing
                  ? !record.isOrigin(ranchId)
                  : !record.isDestination(ranchId))) {
            return TransferListFailed(
              message: _unrecognized,
              supportReference: result.requestId,
            );
          }
          transfers.add(record);
        }
        return TransferListLoaded(transfers: transfers, hasNext: hasNext);
      case ApiSuccess():
        return TransferListFailed(
          message: _unrecognized,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return TransferListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<TransferDetailResult> fetchTransfer({
    required String ranchId,
    required String transferId,
  }) async {
    if (!isTransferUuid(ranchId) || !isTransferUuid(transferId)) {
      return const TransferDetailFailed(message: _unrecognized);
    }
    final result = await _client.get(
      '${ranchTransfersPath(ranchId)}$transferId/',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data):
        final record = TransferRecord.tryParse(data);
        if (record == null ||
            record.id != transferId ||
            (!record.isOrigin(ranchId) && !record.isDestination(ranchId))) {
          return TransferDetailFailed(
            message: _unrecognized,
            supportReference: result.requestId,
          );
        }
        return TransferDetailLoaded(record);
      case ApiSuccess():
        return TransferDetailFailed(
          message: _unrecognized,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return TransferDetailFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<TransferWriteResult> send(
    String ranchId,
    TransferWrite write, {
    required String operationId,
    String? supersedesOperationId,
  }) async {
    final path = _writePath(ranchId, write);
    if (path == null) {
      return const TransferWriteFailed(
        message: _unrecognized,
        kind: TransferFailureKind.notSent,
      );
    }
    final result = await _client.post(
      path,
      body: {
        ...write.toJson(operationId: operationId),
        'supersedes_operation_id': ?supersedesOperationId,
      },
    );
    return switch (result) {
      ApiSuccess(:final statusCode)
          when statusCode == 200 || statusCode == 201 =>
        _done(result),
      // Otro 2xx no es lo que el contrato promete: se registró algo, pero
      // no se sabe qué; se consulta el acuse antes de cualquier otra cosa.
      ApiSuccess() => TransferWriteFailed(
        message: _unrecognized,
        kind: TransferFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        TransferWriteRejected(
          message: const UserMessage(
            title: 'El servidor no aceptó los datos.',
            action: 'Revisa lo marcado y vuelve a intentarlo.',
          ),
          details: [
            for (final detail in result.details)
              (field: detail.field, message: detail.message),
          ],
          supportReference: result.requestId,
        ),
      ApiNormalizedError(statusCode: 409, :final code)
          when _conflictKind(code) != null =>
        TransferWriteConflict(
          kind: _conflictKind(code)!,
          message: transferConflictMessage(_conflictKind(code)!),
          folioAnimalIndexes: code == 'ANIMAL_FOLIO_CONFLICT'
              ? {
                  for (final detail in result.details)
                    if (_folioField.firstMatch(detail.field ?? '')
                        case final match?)
                      int.parse(match.group(1)!),
                }
              : const {},
          durable: _isReceiptOf(result.receipt, operationId),
          supportReference: result.requestId,
        ),
      ApiNormalizedError(:final statusCode) => TransferWriteFailed(
        message: describeApiFailure(result),
        kind: statusCode == 401 || statusCode == 429
            ? TransferFailureKind.retryLater
            : statusCode >= 500
            ? TransferFailureKind.outcomeUnknown
            : TransferFailureKind.knownRejection,
        supportReference: result.requestId,
      ),
      ApiFailure() => TransferWriteFailed(
        message: describeApiFailure(result),
        kind: TransferFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  static TransferWriteDone _done(ApiSuccess result) {
    final record = TransferRecord.tryParse(result.data);
    final receipt = result.receipt;
    return TransferWriteDone(
      transfer: record,
      transferId:
          record?.id ?? (receipt is ApiReceipt ? receipt.resourceId : null),
    );
  }

  static bool _isReceiptOf(ApiReceiptMetadata receipt, String operationId) =>
      receipt is ApiReceipt &&
      receipt.operationId.toLowerCase() == operationId.toLowerCase();

  static TransferConflictKind? _conflictKind(String code) => switch (code) {
    'ANIMAL_FOLIO_CONFLICT' => TransferConflictKind.folio,
    'VERSION_CONFLICT' => TransferConflictKind.version,
    'STATE_CONFLICT' => TransferConflictKind.state,
    'IDEMPOTENCY_CONFLICT' => TransferConflictKind.idempotency,
    _ => null,
  };

  static String? _writePath(String ranchId, TransferWrite write) {
    if (!isTransferUuid(ranchId)) return null;
    final base = ranchTransfersPath(ranchId);
    if (write is TransferDraft) return base;
    final id = write.transferId;
    if (!isTransferUuid(id)) return null;
    final action = switch (write) {
      TransferConfirmation() => 'confirm',
      TransferCancellation() => 'cancel',
      TransferAcceptance() => 'accept',
      TransferRejection() => 'reject',
      TransferDraft() => throw StateError('inalcanzable'),
    };
    return '$base$id/$action/';
  }
}
