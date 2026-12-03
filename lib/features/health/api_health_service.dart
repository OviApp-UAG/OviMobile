/// Implementación de [HealthService] contra OviAPI (`CONTRATOS_API.md`
/// 1.6.4, 1.6.7, 1.6.13, ADR-001, ADR-002, ADR-003 y ADR-005).
library;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../animals/animal_service.dart' show AnimalPagination;
import 'health_models.dart';
import 'health_service.dart';

/// Ruta del catálogo de productos, relativa a `/api/v1/`.
const String healthProductsPath = 'health-products/';

/// Ruta de las personas del rancho [ranchId], relativa a `/api/v1/`.
String ranchMembersPath(String ranchId) =>
    'ranches/${Uri.encodeComponent(ranchId)}/members/';

/// Campo del Vinculo con el nombre de la persona.
///
/// DOC-002 dice que el Vinculo lleva un «usuario mínimo» (identificador y
/// nombre) sin fijar dónde viaja el nombre, y OviAPI hoy no lo entrega.
/// Leerlo aquí es una propuesta de esta entrega: una persona sin nombre no
/// se ofrece como responsable, porque no se podría distinguir de otra.
const String memberNameField = 'nombre';

/// Captura sanidad con [ApiClient]. No reintenta por su cuenta.
final class ApiHealthService implements HealthService {
  /// [receipts] consulta los acuses de ADR-005; por omisión, con el mismo
  /// cliente.
  ApiHealthService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final OperationReceiptLookup _receipts;

  @override
  Future<ReceiptLookupResult> lookupCapture(String operationId) =>
      _receipts.lookup(operationId);

  @override
  Future<HealthTreatmentsResult> listTreatments({
    required String ranchId,
    required String animalId,
  }) async {
    final records = <HealthTreatmentRecord>[];
    var page = 1;
    while (true) {
      final path = Uri(
        path:
            'ranches/${Uri.encodeComponent(ranchId)}/animals/'
            '${Uri.encodeComponent(animalId)}/treatments/',
        queryParameters: {'page': '$page', 'page_size': '$healthPageSize'},
      ).toString();
      final result = await _client.get(path);
      switch (result) {
        case ApiSuccess(
          statusCode: 200,
          data: final List<Object?> data,
          :final meta,
        ):
          final pagination = AnimalPagination.tryParse(meta['pagination']);
          if (pagination == null || data.length > healthPageSize) {
            return HealthTreatmentsFailed(
              message: _unrecognizedResponse,
              supportReference: result.requestId,
            );
          }
          for (final row in data) {
            final treatment = HealthTreatmentRecord.tryParse(row);
            if (treatment == null) {
              return HealthTreatmentsFailed(
                message: _unrecognizedResponse,
                supportReference: result.requestId,
              );
            }
            records.add(treatment);
          }
          if (page >= pagination.totalPages) {
            records.sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));
            return HealthTreatmentsLoaded(List.unmodifiable(records));
          }
          page++;
        case ApiSuccess():
          return HealthTreatmentsFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        case ApiNormalizedError(statusCode: 403 || 404):
          return HealthTreatmentsWithheld(supportReference: result.requestId);
        case ApiFailure():
          return HealthTreatmentsFailed(
            message: describeApiFailure(result),
            supportReference: result.requestId,
          );
      }
    }
  }

  @override
  Future<HealthProductsResult> listProducts({String? name}) async {
    final filter = name?.trim();
    final query = [
      'status=ACTIVE',
      'page=1',
      'page_size=$healthPageSize',
      // ADR-003: un filtro vacío no se envía.
      if (filter != null && filter.isNotEmpty)
        'nombre=${Uri.encodeQueryComponent(filter)}',
    ].join('&');
    final result = await _client.get('$healthProductsPath?$query');
    switch (result) {
      case ApiSuccess(
        statusCode: 200,
        data: final List<Object?> data,
        :final meta,
      ):
        final pagination = AnimalPagination.tryParse(meta['pagination']);
        if (pagination == null || data.length > healthPageSize) break;
        // El catálogo publica cada versión; se ofrece la más reciente de
        // cada producto.
        final latest = <String, HealthProductOption>{};
        for (final item in data) {
          final product = HealthProductOption.tryParse(item);
          // Un elemento fuera de contrato invalida la página: no se ocultan
          // productos en silencio.
          if (product == null) {
            return HealthProductsFailed(
              message: _unrecognizedResponse,
              supportReference: result.requestId,
            );
          }
          final key = product.id.toLowerCase();
          final known = latest[key];
          if (known == null || product.version > known.version) {
            latest[key] = product;
          }
        }
        return HealthProductsLoaded(
          products: List.unmodifiable(latest.values),
          hasMore: pagination.hasNext,
        );
      case ApiSuccess():
        break;
      case ApiNormalizedError(statusCode: 403):
        return HealthProductsWithheld(supportReference: result.requestId);
      case ApiFailure():
        return HealthProductsFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return HealthProductsFailed(
      message: _unrecognizedResponse,
      supportReference: result.requestId,
    );
  }

  @override
  Future<ApplicatorsResult> loadApplicators({
    required String ranchId,
    required String accountId,
  }) async {
    final result = await _client.get(
      '${ranchMembersPath(ranchId)}?status=ACTIVE&page=1'
      '&page_size=$healthPageSize',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, data: final List<Object?> data):
        final people = <Applicator>[];
        final seen = <String>{accountId.toLowerCase()};
        var unnamed = 0;
        for (final item in data) {
          if (item is! Map<String, Object?>) {
            return ApplicatorsFailed(
              message: _unrecognizedResponse,
              supportReference: result.requestId,
            );
          }
          final userId = item['user_id'];
          if (userId is! String || !isHealthIdentifier(userId)) {
            return ApplicatorsFailed(
              message: _unrecognizedResponse,
              supportReference: result.requestId,
            );
          }
          // Solo vínculos vigentes: un estado que no sea `ACTIVE` nunca se
          // ofrece como responsable.
          if (item['status'] != 'ACTIVE') continue;
          if (!seen.add(userId.toLowerCase())) continue;
          final name = item[memberNameField];
          if (name is! String || name.trim().isEmpty) {
            unnamed++;
            continue;
          }
          people.add(Applicator(userId: userId, label: name.trim()));
        }
        return ApplicatorsLoaded(
          people: List.unmodifiable(people),
          unnamed: unnamed,
        );
      case ApiSuccess():
        break;
      // Solo el dueño lista a las personas (1.6.4): para otra cuenta, o
      // para un rancho fuera de su ámbito, reintentar daría lo mismo.
      case ApiNormalizedError(statusCode: 403 || 404):
        return ApplicatorsWithheld(supportReference: result.requestId);
      case ApiFailure():
        return ApplicatorsFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return ApplicatorsFailed(
      message: _unrecognizedResponse,
      supportReference: result.requestId,
    );
  }

  @override
  Future<HealthSubmitResult> submit({
    required String operationId,
    required HealthCapture capture,
  }) async {
    final result = await _client.post(
      capture.requestPath,
      body: capture.toRequestBody(operationId),
    );
    return switch (result) {
      ApiSuccess(statusCode: 201) => _readCreated(result, capture, operationId),
      ApiSuccess(statusCode: 202) => _readUnderReview(result, operationId),
      ApiSuccess() => _unknown(result.requestId),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        healthRejectedFrom(
          message: result.message,
          details: result.details,
          supportReference: result.requestId,
        ),
      // ADR-005: el primer envío con este identificador conserva su
      // resultado, que pudo ser un registro. No es un rechazo conocido.
      ApiNormalizedError(statusCode: 409, code: 'IDEMPOTENCY_CONFLICT') =>
        HealthCaptureConflict(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        ),
      // Un 5xx no acredita que la captura se haya revertido.
      ApiNormalizedError(:final statusCode)
          when statusCode >= 500 && statusCode < 600 =>
        HealthCaptureFailed(
          message: describeApiFailure(result),
          kind: HealthFailureKind.outcomeUnknown,
          supportReference: result.requestId,
        ),
      // 401 y 429: el servidor no procesó la solicitud; se reintenta la
      // misma sin borrar la captura.
      ApiNormalizedError(statusCode: 401 || 429) => HealthCaptureFailed(
        message: describeApiFailure(result),
        kind: HealthFailureKind.notProcessed,
        supportReference: result.requestId,
      ),
      // Los demás 4xx rechazan esta solicitud sin aplicarla. En un lote el
      // rechazo es completo: no se aplica a ningún animal.
      ApiNormalizedError(:final statusCode, :final code)
          when statusCode >= 400 && statusCode < 500 =>
        HealthCaptureFailed(
          message: switch ((statusCode, code)) {
            (409, 'STATE_CONFLICT') => healthStateConflictMessage,
            (403, _) => healthDeniedMessage,
            _ => describeApiFailure(result),
          },
          kind: HealthFailureKind.knownRejection,
          supportReference: result.requestId,
        ),
      // Transporte, fuera de contrato u otro estado: no se sabe si se
      // registró.
      ApiFailure() => HealthCaptureFailed(
        message: describeApiFailure(result),
        kind: HealthFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  /// `201`: `data` identifica la aplicación o el lote (`id` y `version`;
  /// quien captura sin consulta de sanidad recibe solo eso). Si trae acuse,
  /// debe ser de esta operación y de este recurso. Si trae los animales,
  /// se comparan con los confirmados.
  static HealthSubmitResult _readCreated(
    ApiSuccess result,
    HealthCapture capture,
    String operationId,
  ) {
    final data = result.data;
    if (data is! Map<String, Object?>) return _unknown(result.requestId);
    final id = data['id'];
    final version = data['version'];
    if (!isHealthIdentifier(id) || version is! int || version < 1) {
      return _unknown(result.requestId);
    }
    final receiptOk = switch (result.receipt) {
      ApiReceiptAbsent() => true,
      ApiReceiptMalformed() => false,
      ApiReceipt(operationId: final received, :final resourceId) =>
        received.toLowerCase() == operationId.toLowerCase() &&
            (resourceId == null ||
                resourceId.toLowerCase() == (id! as String).toLowerCase()),
    };
    if (!receiptOk) return _unknown(result.requestId);
    return HealthCaptureAccepted(
      membersDiffer: _membersDiffer(data, capture),
      supportReference: result.requestId,
    );
  }

  /// Compara los animales de la respuesta con los confirmados. Las listas
  /// del servidor salen ordenadas por identidad: se comparan como conjunto.
  /// Un campo ausente (respuesta mínima) no cuenta como diferencia.
  static bool _membersDiffer(Map<String, Object?> data, HealthCapture capture) {
    Set<String>? ids(Object? raw, {bool nested = false}) {
      if (raw is! List<Object?>) return null;
      final found = <String>{};
      for (final item in raw) {
        final value = nested && item is Map<String, Object?>
            ? item['animal_id']
            : item;
        if (value is! String) return null;
        found.add(value.toLowerCase());
      }
      return found;
    }

    bool same(Set<String> expected, Set<String> actual) =>
        expected.length == actual.length && expected.containsAll(actual);

    if (capture.kind == HealthCaptureKind.individual) {
      final animalId = data['animal_id'];
      return data.containsKey('animal_id') &&
          (animalId is! String ||
              animalId.toLowerCase() != capture.animal!.id.toLowerCase());
    }
    var differ = false;
    if (data.containsKey('animal_ids')) {
      final actual = ids(data['animal_ids']);
      differ |=
          actual == null ||
          !same({
            for (final animal in capture.included) animal.id.toLowerCase(),
          }, actual);
    }
    if (data.containsKey('excluded_animal_ids')) {
      final actual = ids(data['excluded_animal_ids'], nested: true);
      differ |=
          actual == null ||
          !same({
            for (final exclusion in capture.excluded)
              exclusion.animal.id.toLowerCase(),
          }, actual);
    }
    return differ;
  }

  /// `202`: el estado lo da el acuse de ADR-005, que debe ser
  /// `UNDER_REVIEW` y de esta operación.
  static HealthSubmitResult _readUnderReview(
    ApiSuccess result,
    String operationId,
  ) {
    final receipt = result.receipt;
    if (receipt is! ApiReceipt ||
        receipt.status != ApiReceiptStatus.underReview ||
        receipt.operationId.toLowerCase() != operationId.toLowerCase()) {
      return _unknown(result.requestId);
    }
    return HealthCaptureUnderReview(supportReference: result.requestId);
  }

  static HealthCaptureFailed _unknown(String? requestId) => HealthCaptureFailed(
    message: _unrecognizedResponse,
    kind: HealthFailureKind.outcomeUnknown,
    supportReference: requestId,
  );

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}
