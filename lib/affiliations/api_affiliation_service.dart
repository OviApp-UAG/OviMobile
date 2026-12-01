/// Implementación de [AffiliationService] contra OviAPI
/// (`CONTRATOS_API.md` 1.6.4, ADR-001, ADR-002, ADR-003 y ADR-005).
library;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../ranches/api_ranch_service.dart' show RanchPagination, maxPageSize;
import 'affiliation_models.dart';
import 'affiliation_service.dart';

/// Ruta del directorio institucional, relativa a `/api/v1/`.
const String associationsPath = 'associations/';

/// Ruta de las afiliaciones del rancho [ranchId], relativa a `/api/v1/`.
/// [ranchId] debe tener forma de UUID.
String ranchAffiliationsPath(String ranchId) =>
    'ranches/$ranchId/affiliations/';

/// Consulta y solicita afiliaciones con [ApiClient]. No reintenta por su
/// cuenta: la consulta del acuse y el reenvío con el mismo `operation_id` los
/// decide quien llama (`PendingAffiliationWrites`).
final class ApiAffiliationService implements AffiliationService {
  ApiAffiliationService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;

  /// Consulta de acuses compartida con las demás escrituras en línea.
  final OperationReceiptLookup _receipts;

  @override
  Future<ReceiptLookupResult> lookupOperation(String operationId) =>
      _receipts.lookup(operationId);

  @override
  Future<AffiliationListResult> listAffiliations(
    String ranchId, {
    int page = 1,
    int pageSize = 25,
  }) async {
    _checkPage(page, pageSize);
    if (!isUuid(ranchId)) {
      // Nunca se arma una ruta con un texto que no sea un identificador.
      return AffiliationListFailed(message: _unrecognizedResponse);
    }
    final result = await _client.get(
      '${ranchAffiliationsPath(ranchId)}?page=$page&page_size=$pageSize',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = RanchPagination.tryParse(meta['pagination']);
        final affiliations = _readList(data, AffiliationRecord.tryParse);
        if (pagination == null ||
            affiliations == null ||
            pagination.page != page ||
            pagination.pageSize != pageSize ||
            affiliations.length > pageSize) {
          return AffiliationListFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        return AffiliationListLoaded(
          affiliations: affiliations,
          page: page,
          hasNext: pagination.hasNext,
        );
      case ApiSuccess():
        return AffiliationListFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiNormalizedError(statusCode: 403):
        return AffiliationListFailed(
          message: const UserMessage(
            title: 'Tu cuenta no puede consultar la afiliación de este rancho.',
            action:
                'El servidor solo la muestra a los dueños del rancho que '
                'tienen permiso para consultarla.',
          ),
          problem: AffiliationReadProblem.permissionDenied,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return AffiliationListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<AssociationListResult> listAssociations({
    String? name,
    int page = 1,
    int pageSize = 25,
  }) async {
    _checkPage(page, pageSize);
    final filter = name == null
        ? ''
        : '&nombre=${Uri.encodeQueryComponent(name)}';
    final result = await _client.get(
      '$associationsPath?page=$page&page_size=$pageSize$filter',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = RanchPagination.tryParse(meta['pagination']);
        final associations = _readList(data, AssociationSummary.tryParse);
        if (pagination == null ||
            associations == null ||
            pagination.page != page ||
            pagination.pageSize != pageSize ||
            associations.length > pageSize) {
          return AssociationListFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        return AssociationListLoaded(
          associations: associations,
          page: page,
          hasNext: pagination.hasNext,
        );
      case ApiSuccess():
        return AssociationListFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return AssociationListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<AffiliationWriteResult> send(
    String ranchId,
    AffiliationWriteDraft draft, {
    required String operationId,
  }) async {
    final path = _writePath(ranchId, draft);
    if (path == null) {
      // No salió ninguna solicitud: no hay resultado que consultar.
      return AffiliationWriteFailed(
        message: _unrecognizedResponse,
        kind: AffiliationFailureKind.notSent,
      );
    }
    final result = await _client.post(
      path,
      body: draft.toJson(operationId: operationId),
    );
    return switch (result) {
      ApiSuccess() => _readDone(result, draft, operationId),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        affiliationRejectedFrom(
          message: result.message,
          details: [
            for (final detail in result.details)
              (field: detail.field, message: detail.message),
          ],
        ),
      ApiNormalizedError(statusCode: 409, :final code)
          when _conflictKind(code) != null =>
        AffiliationWriteConflict(
          kind: _conflictKind(code)!,
          message: conflictMessage(_conflictKind(code)!, draft),
          durable: _isReceiptOf(result.receipt, operationId),
          supportReference: result.requestId,
        ),
      ApiNormalizedError() => AffiliationWriteFailed(
        message: describeApiFailure(result),
        kind: _failureKind(result.statusCode),
        supportReference: result.requestId,
      ),
      // Transporte o fuera de contrato: sin respuesta utilizable no se sabe
      // si el servidor alcanzó a registrar la escritura.
      ApiFailure() => AffiliationWriteFailed(
        message: describeApiFailure(result),
        kind: AffiliationFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  static String? _writePath(String ranchId, AffiliationWriteDraft draft) {
    if (!isUuid(ranchId)) {
      return null;
    }
    final base = ranchAffiliationsPath(ranchId);
    return switch (draft) {
      AffiliationRequestDraft() => base,
      WithdrawalDraft(:final affiliationId) =>
        isUuid(affiliationId) ? '$base$affiliationId/withdraw/' : null,
    };
  }

  /// Lee el éxito de una escritura.
  ///
  /// - Alta: «201 Solicitud Pendiente». `data` debe ser una Solicitud (al
  ///   menos `id` y `status` de texto).
  /// - Baja: «202 solicitud de salida» con `withdrawal_request_id`. API-013
  ///   responde 200 a la repetición cuando la salida ya surtió efecto
  ///   (ADR-005: el acuse actualizado se devuelve «con el estado HTTP
  ///   correspondiente»).
  ///
  /// Cualquier otro éxito, un `data` que no tiene esa forma o un acuse que
  /// no es el de la operación enviada no permiten saber qué pasó: resultado
  /// desconocido.
  static AffiliationWriteResult _readDone(
    ApiSuccess result,
    AffiliationWriteDraft draft,
    String operationId,
  ) {
    final data = result.data;
    final receipt = result.receipt;
    // ADR-005: la entrega con resultado durable trae `meta.receipt`. Si
    // viene, debe ser un acuse bien formado de ESTA operación; uno mal
    // formado o de otra operación no acredita qué pasó con la enviada. Si
    // no viene, se decide por el estado HTTP y `data`, como en el alta de
    // ranchos.
    final receiptAgrees =
        receipt is ApiReceiptAbsent || _isReceiptOf(receipt, operationId);
    if (receiptAgrees && data is Map<String, Object?>) {
      switch (draft) {
        case AffiliationRequestDraft():
          if (result.statusCode == 201 &&
              _text(data['id']) &&
              _text(data['status'])) {
            return const AffiliationWriteDone(
              outcome: AffiliationWriteOutcome.requestRegistered,
            );
          }
        case WithdrawalDraft():
          if ((result.statusCode == 202 || result.statusCode == 200) &&
              _text(data['withdrawal_request_id'])) {
            return AffiliationWriteDone(
              outcome: result.statusCode == 202
                  ? AffiliationWriteOutcome.withdrawalRegistered
                  : AffiliationWriteOutcome.withdrawalEffective,
              // `resource` no está en el contrato: si viene y es una
              // afiliación, se aprovecha; si no, se ignora.
              affiliation: AffiliationRecord.tryParse(data['resource']),
            );
          }
      }
    }
    return AffiliationWriteFailed(
      message: _unrecognizedResponse,
      kind: AffiliationFailureKind.outcomeUnknown,
      supportReference: result.requestId,
    );
  }

  static bool _text(Object? value) => value is String && value.isNotEmpty;

  static AffiliationConflictKind? _conflictKind(String code) => switch (code) {
    'STATE_CONFLICT' => AffiliationConflictKind.state,
    'VERSION_CONFLICT' => AffiliationConflictKind.version,
    'IDEMPOTENCY_CONFLICT' => AffiliationConflictKind.idempotency,
    _ => null,
  };

  /// El error trae el acuse de esta misma operación: es su resultado
  /// registrado, no solo el de este envío.
  static bool _isReceiptOf(ApiReceiptMetadata receipt, String operationId) =>
      receipt is ApiReceipt &&
      receipt.operationId.toLowerCase() == operationId.toLowerCase();

  /// Clasifica un error normalizado que no es de validación ni un conflicto
  /// conocido, igual que el alta de ranchos: 401 y 429 dicen que el servidor
  /// no procesó la solicitud; los demás 4xx, que este envío no se aplicó; un
  /// 5xx no acredita que la escritura se haya revertido (ADR-005).
  static AffiliationFailureKind _failureKind(int statusCode) =>
      switch (statusCode) {
        401 || 429 => AffiliationFailureKind.retryLater,
        >= 400 && < 500 => AffiliationFailureKind.knownRejection,
        _ => AffiliationFailureKind.outcomeUnknown,
      };

  static void _checkPage(int page, int pageSize) {
    if (page < 1 || pageSize < 1 || pageSize > maxPageSize) {
      throw ArgumentError(
        'page debe ser ≥ 1 y pageSize de 1 a $maxPageSize (ADR-003).',
      );
    }
  }

  static List<T>? _readList<T>(Object? data, T? Function(Object?) parse) {
    if (data is! List<Object?>) {
      return null;
    }
    final items = <T>[];
    for (final raw in data) {
      final item = parse(raw);
      if (item == null) {
        // Un elemento que no cumple la forma invalida la página: no se
        // ocultan registros en silencio.
        return null;
      }
      items.add(item);
    }
    return items;
  }

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}
