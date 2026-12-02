/// Implementación de [AnimalService] contra OviAPI (`CONTRATOS_API.md`
/// 1.6.3, 1.6.4, 1.6.5, 1.6.13, ADR-001, ADR-002, ADR-003 y ADR-005).
library;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../../storage/local_store.dart';
import 'animal_catalogs.dart';
import 'animal_draft.dart';
import 'animal_fields.dart';
import 'animal_models.dart';
import 'animal_service.dart';

/// Ruta de catálogos, relativa a `/api/v1/`.
const String catalogsPath = 'catalogs/';

/// Ruta de animales del rancho [ranchId], relativa a `/api/v1/`.
String animalsPath(String ranchId) =>
    'ranches/${Uri.encodeComponent(ranchId)}/animals/';

/// Ruta del rancho [ranchId] (`GET R/`), relativa a `/api/v1/`.
String ranchPath(String ranchId) => 'ranches/${Uri.encodeComponent(ranchId)}/';

/// Campo del Rancho con la referencia de su dueño oficial.
///
/// Es un atributo de `MODELO_DE_DATOS.md` (`Rancho.official_owner_id`), no
/// un campo que DOC-002 enumere en la respuesta de `GET R/` (1.6.2, tipo
/// Rancho). Leerlo aquí es una propuesta de esta entrega, pendiente de
/// decidir con API-016: el contrato no define de dónde obtiene el
/// propietario una cuenta que no es dueña.
const String officialOwnerField = 'official_owner_id';

/// Consulta y registra animales con [ApiClient]. No reintenta por su cuenta.
final class ApiAnimalService implements AnimalService {
  /// [receipts] consulta los acuses de ADR-005; por omisión, con el mismo
  /// cliente.
  ApiAnimalService(
    this._client, {
    OperationReceiptLookup? receipts,
    this.localStore,
  }) : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final OperationReceiptLookup _receipts;
  final LocalStore? Function()? localStore;

  Future<Map<String, Object?>?> _cached(
    LocalStore? store,
    String ranchId,
    String key,
  ) async {
    try {
      return await store?.readAnimalConsultation(ranchId, key);
    } on Exception {
      return null;
    }
  }

  Future<void> _remember(
    LocalStore? store,
    String ranchId,
    Map<String, Map<String, Object?>> entries,
  ) async {
    try {
      await store?.saveAnimalConsultation(ranchId, entries);
    } on Exception {
      // A failed local write does not change a successful online read.
    }
  }

  Future<void> _forget(LocalStore? store, String ranchId) async {
    try {
      await store?.clearAnimalConsultations(ranchId);
    } on Exception {
      // The storage gate may already have closed for this ranch.
    }
  }

  @override
  Future<ReceiptLookupResult> lookupRegistration(String operationId) =>
      _receipts.lookup(operationId);

  /// Lee la referencia del dueño oficial en `GET R/` (ver
  /// [officialOwnerField]: fuente propuesta, no definida por DOC-002).
  ///
  /// La referencia solo vale si viene del rancho consultado y con forma de
  /// identificador. Si el Rancho llega sin ese campo, o la cuenta no puede
  /// consultar el rancho (403 o 404), el servidor no se la entrega a esta
  /// cuenta: [OwnerReferenceWithheld].
  @override
  Future<OwnerReferenceResult> loadOwnerReference({
    required String ranchId,
  }) async {
    final result = await _client.get(ranchPath(ranchId));
    switch (result) {
      case ApiSuccess(statusCode: 200, data: final Map<String, Object?> data):
        final id = data['id'];
        if (id is! String || id.toLowerCase() != ranchId.toLowerCase()) {
          break;
        }
        if (!data.containsKey(officialOwnerField)) {
          return OwnerReferenceWithheld(supportReference: result.requestId);
        }
        final owner = data[officialOwnerField];
        if (!isUuidV4(owner)) break;
        return OwnerReferenceLoaded(owner as String);
      case ApiSuccess():
        break;
      // Denegación o rancho fuera del ámbito: reintentar daría lo mismo.
      case ApiNormalizedError(statusCode: 403 || 404):
        return OwnerReferenceWithheld(supportReference: result.requestId);
      case ApiFailure():
        return OwnerReferenceFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return OwnerReferenceFailed(
      message: _unrecognizedResponse,
      supportReference: result.requestId,
    );
  }

  @override
  Future<AnimalCatalogResult> loadCatalog(CatalogKind kind) async {
    final result = await _client.get('$catalogsPath?kind=${kind.code}');
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data):
        final catalog = AnimalCatalog.tryParse(data, kind);
        if (catalog == null) {
          return AnimalCatalogFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        return AnimalCatalogLoaded(catalog);
      case ApiSuccess():
        return AnimalCatalogFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return AnimalCatalogFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<AnimalListResult> listAnimals({
    required String ranchId,
    int page = 1,
    int pageSize = animalPageSize,
    String? folio,
  }) async {
    if (page < 1 || pageSize < 1 || pageSize > maxAnimalPageSize) {
      throw ArgumentError(
        'page debe ser ≥ 1 y pageSize de 1 a $maxAnimalPageSize (ADR-003).',
      );
    }
    final filter = folio == null ? null : trimFolio(folio);
    if (filter != null && !folioPattern.hasMatch(filter)) {
      // ADR-003: un filtro vacío no se envía; uno mal formado no se pide.
      throw ArgumentError('El folio del filtro no cumple el formato.');
    }
    final query = [
      'page=$page',
      'page_size=$pageSize',
      'ordering=folio',
      if (filter != null) 'folio=${Uri.encodeQueryComponent(filter)}',
    ].join('&');
    final store = localStore?.call();
    final cacheKey = 'lista:$query';
    final result = await _client.get('${animalsPath(ranchId)}?$query');
    if (result is ApiTransportError) {
      final saved = await _cached(store, ranchId, cacheKey);
      final pagination = AnimalPagination.tryParse(saved?['pagination']);
      final animals = _readList(saved?['animals']);
      if (pagination != null && animals != null) {
        return AnimalListLoaded(
          animals: animals,
          pagination: pagination,
          fromDevice: true,
        );
      }
    } else if (result case ApiNormalizedError(:final statusCode)
        when statusCode == 401 ||
            statusCode == 403 ||
            (statusCode == 404 && page == 1)) {
      await _forget(store, ranchId);
    }
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = AnimalPagination.tryParse(meta['pagination']);
        final animals = _readList(data);
        if (pagination == null ||
            animals == null ||
            pagination.page != page ||
            pagination.pageSize != pageSize ||
            animals.length > pageSize ||
            (pagination.hasNext && animals.length != pageSize) ||
            (filter != null &&
                animals.any(
                  (animal) =>
                      normalizeFolio(animal.folio) != normalizeFolio(filter),
                ))) {
          return AnimalListFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        await _remember(store, ranchId, {
          cacheKey: {'animals': data, 'pagination': meta['pagination']},
          for (final row in (data! as List).whereType<Map<String, Object?>>())
            'ficha:${row['id']}': row,
        });
        return AnimalListLoaded(animals: animals, pagination: pagination);
      case ApiSuccess():
        return AnimalListFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiNormalizedError(statusCode: 404, code: 'NOT_FOUND') when page > 1:
        return AnimalListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
          pageNotFound: true,
        );
      case ApiFailure():
        return AnimalListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
  }

  @override
  Future<AnimalDetailResult> fetchAnimal({
    required String ranchId,
    required String animalId,
  }) async {
    final store = localStore?.call();
    final cacheKey = 'ficha:$animalId';
    final result = await _client.get(
      '${animalsPath(ranchId)}${Uri.encodeComponent(animalId)}/',
    );
    if (result is ApiTransportError) {
      final saved = AnimalRecord.tryParse(
        await _cached(store, ranchId, cacheKey),
      );
      if (saved?.id.toLowerCase() == animalId.toLowerCase()) {
        return AnimalDetailLoaded(saved!, fromDevice: true);
      }
    } else if (result case ApiNormalizedError(statusCode: 401 || 403 || 404)) {
      await _forget(store, ranchId);
    }
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data):
        final animal = AnimalRecord.tryParse(data);
        if (animal == null ||
            animal.id.toLowerCase() != animalId.toLowerCase()) {
          return AnimalDetailFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        await _remember(store, ranchId, {
          cacheKey: data! as Map<String, Object?>,
        });
        return AnimalDetailLoaded(animal);
      case ApiSuccess():
        return AnimalDetailFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return AnimalDetailFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
          accessLost:
              result is ApiNormalizedError &&
              {401, 403, 404}.contains(result.statusCode),
        );
    }
  }

  @override
  Future<AnimalRegistrationResult> registerAnimal({
    required String ranchId,
    required AnimalRegistrationDraft draft,
    required String operationId,
    required String responsibleId,
  }) async {
    final result = await _client.post(
      animalsPath(ranchId),
      body: draft.toJson(
        operationId: operationId,
        responsibleId: responsibleId,
      ),
    );
    return switch (result) {
      ApiSuccess(statusCode: 201) => _readCreated(result, draft, operationId),
      ApiSuccess(statusCode: 202) => _readUnderReview(
        result,
        draft,
        operationId,
      ),
      ApiSuccess() => _unknown(result.requestId),
      ApiNormalizedError(statusCode: 409, code: 'ANIMAL_FOLIO_CONFLICT') =>
        AnimalRegistrationRejected(
          fieldMessages: const {AnimalFormField.folio: folioTakenMessage},
          folioConflict: true,
          supportReference: result.requestId,
        ),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        _readRejected(result, draft),
      // ADR-005: el primer envío con este identificador conserva su
      // resultado, que pudo ser un alta. No es un rechazo conocido.
      ApiNormalizedError(statusCode: 409, code: 'IDEMPOTENCY_CONFLICT') =>
        AnimalRegistrationConflict(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        ),
      // Un 5xx no acredita que el alta se haya revertido (ADR-002/005).
      ApiNormalizedError(:final statusCode)
          when statusCode >= 500 && statusCode < 600 =>
        AnimalRegistrationFailed(
          message: describeApiFailure(result),
          kind: AnimalRegistrationFailureKind.outcomeUnknown,
          supportReference: result.requestId,
        ),
      // 401 y 429: el servidor no procesó la solicitud; se reintenta la
      // misma sin borrar la captura (CONTRATOS_API.md, 401 y 429).
      ApiNormalizedError(statusCode: 401 || 429) => AnimalRegistrationFailed(
        message: describeApiFailure(result),
        kind: AnimalRegistrationFailureKind.notProcessed,
        supportReference: result.requestId,
      ),
      // Los demás 4xx (403, 404, 409 de estado…) rechazan esta solicitud.
      // No dicen nada de un envío anterior con el mismo identificador.
      ApiNormalizedError(:final statusCode)
          when statusCode >= 400 && statusCode < 500 =>
        AnimalRegistrationFailed(
          message: describeApiFailure(result),
          kind: AnimalRegistrationFailureKind.knownRejection,
          supportReference: result.requestId,
        ),
      // Transporte, fuera de contrato u otro estado: no se sabe si se
      // registró.
      ApiFailure() => AnimalRegistrationFailed(
        message: describeApiFailure(result),
        kind: AnimalRegistrationFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  /// `201 Animal`. El Animal debe cumplir el contrato y su folio debe ser el
  /// enviado (comparado normalizado). Si viene un acuse, debe ser de esta
  /// operación y de este animal.
  AnimalRegistrationResult _readCreated(
    ApiSuccess result,
    AnimalRegistrationDraft draft,
    String operationId,
  ) {
    final animal = AnimalRecord.tryParse(result.data);
    if (animal == null ||
        normalizeFolio(animal.folio) != draft.normalizedFolio ||
        !_receiptMatches(result.receipt, operationId, animal.id)) {
      return _unknown(result.requestId);
    }
    return AnimalRegistered(animal: animal, supportReference: result.requestId);
  }

  /// `202`: el contrato de esta ruta no define `data`; el estado lo da el
  /// acuse de ADR-005, que debe ser `UNDER_REVIEW` y de esta operación.
  AnimalRegistrationResult _readUnderReview(
    ApiSuccess result,
    AnimalRegistrationDraft draft,
    String operationId,
  ) {
    final receipt = result.receipt;
    if (receipt is! ApiReceipt ||
        receipt.status != ApiReceiptStatus.underReview ||
        receipt.operationId.toLowerCase() != operationId.toLowerCase()) {
      return _unknown(result.requestId);
    }
    return AnimalRegistrationUnderReview(
      folio: draft.trimmedFolio,
      supportReference: result.requestId,
    );
  }

  static bool _receiptMatches(
    ApiReceiptMetadata receipt,
    String operationId,
    String animalId,
  ) => switch (receipt) {
    ApiReceiptAbsent() => true,
    ApiReceiptMalformed() => false,
    ApiReceipt(operationId: final received, :final resourceId) =>
      received.toLowerCase() == operationId.toLowerCase() &&
          (resourceId == null ||
              resourceId.toLowerCase() == animalId.toLowerCase()),
  };

  AnimalRegistrationRejected _readRejected(
    ApiNormalizedError error,
    AnimalRegistrationDraft draft,
  ) => animalRejectedFrom(
    message: error.message,
    details: error.details,
    draft: draft,
    supportReference: error.requestId,
  );

  static AnimalRegistrationFailed _unknown(String? requestId) =>
      AnimalRegistrationFailed(
        message: _unrecognizedResponse,
        kind: AnimalRegistrationFailureKind.outcomeUnknown,
        supportReference: requestId,
      );

  static List<AnimalRecord>? _readList(Object? data) {
    if (data is! List<Object?>) return null;
    final animals = <AnimalRecord>[];
    for (final item in data) {
      final animal = AnimalRecord.tryParse(item);
      // Un elemento fuera de contrato invalida la página: no se ocultan
      // registros en silencio.
      if (animal == null) return null;
      animals.add(animal);
    }
    return List.unmodifiable(animals);
  }

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}
