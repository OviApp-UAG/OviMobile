/// Implementación de [RanchService] contra OviAPI (`CONTRATOS_API.md`
/// 1.6.4, ADR-001, ADR-002, ADR-003 y ADR-005).
library;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/user_messages.dart';
import 'ranch_models.dart';
import 'ranch_service.dart';

/// Ruta de ranchos, relativa a `/api/v1/`.
const String ranchesPath = 'ranches/';

/// Crea y consulta ranchos con [ApiClient]. No reintenta por su cuenta: el
/// reintento con el mismo `operation_id` lo decide quien llama.
final class ApiRanchService implements RanchService {
  ApiRanchService(this._client);

  final ApiClient _client;

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) async {
    final result = await _client.post(
      ranchesPath,
      body: draft.toJson(operationId: operationId),
    );
    return switch (result) {
      ApiSuccess() => _readCreated(result),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        _readRejected(result),
      // ADR-005: el primer envío con este identificador conserva su
      // resultado, que pudo ser un rancho creado. No es un rechazo conocido.
      ApiNormalizedError(statusCode: 409, code: 'IDEMPOTENCY_CONFLICT') =>
        RanchCreationConflict(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        ),
      ApiNormalizedError() => RanchCreationFailed(
        message: describeApiFailure(result),
        kind: _failureKind(result.statusCode),
        supportReference: result.requestId,
      ),
      // Transporte o fuera de contrato: sin respuesta utilizable no se sabe
      // si el servidor alcanzó a crear el rancho; reintentar con el mismo
      // `operation_id` es seguro.
      ApiFailure() => RanchCreationFailed(
        message: describeApiFailure(result),
        kind: RanchCreationFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  /// Consulta una página de ranchos accesibles (`GET ranches/`, ADR-003).
  ///
  /// Envía siempre [page] y [pageSize] explícitos y no envía filtros. No se
  /// usa todavía en ninguna pantalla.
  Future<RanchListResult> listRanches({int page = 1, int pageSize = 25}) async {
    if (page < 1 || pageSize < 1 || pageSize > maxPageSize) {
      throw ArgumentError(
        'page debe ser ≥ 1 y pageSize de 1 a $maxPageSize (ADR-003).',
      );
    }
    final result = await _client.get(
      '$ranchesPath?page=$page&page_size=$pageSize',
    );
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = RanchPagination.tryParse(meta['pagination']);
        final ranches = _readRanchList(data);
        if (pagination == null ||
            ranches == null ||
            pagination.page != page ||
            pagination.pageSize != pageSize ||
            ranches.length > pageSize) {
          return RanchListFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        return RanchListLoaded(ranches: ranches, pagination: pagination);
      case ApiSuccess():
        return RanchListFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        // Incluye 404 `NOT_FOUND` por página posterior a la última.
        return RanchListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  /// `POST ranches/` responde «201 Rancho». Cualquier otro éxito, o un
  /// `data` que no es un Rancho válido, no permite saber qué pasó.
  RanchCreationResult _readCreated(ApiSuccess result) {
    final ranch = result.statusCode == 201
        ? RanchRecord.tryParse(result.data)
        : null;
    if (ranch == null) {
      return RanchCreationFailed(
        message: _unrecognizedResponse,
        kind: RanchCreationFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      );
    }
    // El contrato todavía no define cómo viaja la advertencia de posible
    // coincidencia (REGLAS_DE_NEGOCIO 2.4); no se lee ningún campo hasta
    // que lo haga.
    return RanchCreated(ranch: ranch);
  }

  RanchRejected _readRejected(ApiNormalizedError error) {
    final byField = <RanchField, List<String>>{};
    final general = <String>[];
    for (final detail in error.details) {
      final field = RanchField.fromWireName(detail.field);
      final target = field == null
          ? general
          : byField.putIfAbsent(field, () => <String>[]);
      if (!target.contains(detail.message)) {
        target.add(detail.message);
      }
    }
    if (byField.isEmpty && general.isEmpty) {
      general.add(error.message);
    }
    return RanchRejected(
      fieldMessages: Map.unmodifiable({
        for (final MapEntry(:key, :value) in byField.entries)
          key: value.join('\n'),
      }),
      generalMessages: List.unmodifiable(general),
    );
  }

  /// Clasifica un error normalizado que no es `400 VALIDATION_ERROR` ni
  /// `409 IDEMPOTENCY_CONFLICT`.
  ///
  /// - 5xx (y cualquier estado fuera de 4xx): no acredita que la escritura se
  ///   haya revertido. ADR-005 agrupa los 5xx con la respuesta perdida y el
  ///   tiempo agotado («se consulta primero el acuse») y ADR-002 prohíbe
  ///   suponer el resultado: resultado desconocido.
  /// - 401 y 429: el servidor no procesó la solicitud; se repite la misma
  ///   más tarde o tras recuperar el acceso, sin borrar el alta (ADR-002,
  ///   ADR-004, ADR-005 «Reintentos»).
  /// - Demás 4xx: este envío no aplicó el cambio. Solo dice eso: si el alta
  ///   ya estuvo en duda, no dice qué pasó con el primer envío (lo decide
  ///   `PendingRanchCreations`).
  static RanchCreationFailureKind _failureKind(int statusCode) =>
      switch (statusCode) {
        401 || 429 => RanchCreationFailureKind.retryLater,
        >= 400 && < 500 => RanchCreationFailureKind.knownRejection,
        _ => RanchCreationFailureKind.outcomeUnknown,
      };

  static List<RanchRecord>? _readRanchList(Object? data) {
    if (data is! List<Object?>) {
      return null;
    }
    final ranches = <RanchRecord>[];
    for (final item in data) {
      final ranch = RanchRecord.tryParse(item);
      if (ranch == null) {
        // Un elemento que no es Rancho invalida la página: no se ocultan
        // registros en silencio.
        return null;
      }
      ranches.add(ranch);
    }
    return List.unmodifiable(ranches);
  }

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}

/// Tamaño máximo de página de ADR-003.
const int maxPageSize = 100;

/// Metadatos `meta.pagination` de ADR-003.
final class RanchPagination {
  const RanchPagination({
    required this.page,
    required this.pageSize,
    required this.totalItems,
    required this.totalPages,
    required this.hasNext,
    required this.hasPrevious,
  });

  final int page;
  final int pageSize;

  /// Total de ranchos accesibles, no la longitud de la página.
  final int totalItems;
  final int totalPages;
  final bool hasNext;
  final bool hasPrevious;

  /// Lee y comprueba la coherencia que fija ADR-003. Devuelve `null` si
  /// falta un campo, su tipo no es el del contrato o los valores se
  /// contradicen.
  static RanchPagination? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final page = json['page'];
    final pageSize = json['page_size'];
    final totalItems = json['total_items'];
    final totalPages = json['total_pages'];
    final hasNext = json['has_next'];
    final hasPrevious = json['has_previous'];
    if (page is! int ||
        pageSize is! int ||
        totalItems is! int ||
        totalPages is! int ||
        hasNext is! bool ||
        hasPrevious is! bool) {
      return null;
    }
    if (page < 1 || pageSize < 1 || totalItems < 0) {
      return null;
    }
    final expectedPages = totalItems == 0
        ? 1
        : (totalItems + pageSize - 1) ~/ pageSize;
    if (totalPages != expectedPages ||
        page > totalPages ||
        hasNext != (page < totalPages) ||
        hasPrevious != (page > 1)) {
      return null;
    }
    return RanchPagination(
      page: page,
      pageSize: pageSize,
      totalItems: totalItems,
      totalPages: totalPages,
      hasNext: hasNext,
      hasPrevious: hasPrevious,
    );
  }
}

/// Resultado de consultar una página de ranchos.
sealed class RanchListResult {
  const RanchListResult();
}

/// Página leída conforme al contrato.
final class RanchListLoaded extends RanchListResult {
  const RanchListLoaded({required this.ranches, required this.pagination});

  final List<RanchRecord> ranches;
  final RanchPagination pagination;
}

/// No se pudo obtener la página. Una consulta no cambia datos, así que no
/// hay resultado desconocido que cuidar.
final class RanchListFailed extends RanchListResult {
  const RanchListFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}
