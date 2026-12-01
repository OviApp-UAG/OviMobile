/// Implementación de [PendingReviewService] contra OviAPI (`CONTRATOS_API.md`
/// 1.6.5, 1.6.6, 1.6.12 y 1.6.13; ADR-001, ADR-002, ADR-003, ADR-005 y
/// ADR-006).
library;

import 'dart:async';

import 'package:http/http.dart' as http;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/contract_reader.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart' show AnimalPagination;
import '../animals/api_animal_service.dart' show animalsPath, ranchPath;
import '../evidence/evidence_models.dart';
import 'pending_review_models.dart';
import 'pending_review_service.dart';

/// Ruta de los posibles duplicados del rancho [ranchId], relativa a
/// `/api/v1/`.
String duplicateReviewsPath(String ranchId) =>
    'ranches/${Uri.encodeComponent(ranchId)}/duplicate-reviews/';

/// Ruta de la carga de archivos (ADR-006), relativa a `/api/v1/`.
const String filesPath = 'files/';

/// Tiempo límite de una carga: una fotografía de hasta 5 MB tarda más que
/// una consulta. Al vencer, el resultado es desconocido.
const Duration evidenceUploadTimeout = Duration(seconds: 60);

/// Consulta y escribe con [ApiClient]. No reintenta por su cuenta.
///
/// La carga de archivos es `multipart/form-data` y [ApiClient] solo envía
/// JSON; por eso la carga se arma aquí con el mismo cliente HTTP, la misma
/// configuración y el mismo lector del contrato, sin tocar el cliente común.
final class ApiPendingReviewService implements PendingReviewService {
  ApiPendingReviewService(
    this._client, {
    required http.Client httpClient,
    OperationReceiptLookup? receipts,
    this.uploadTimeout = evidenceUploadTimeout,
  }) : _http = httpClient,
       _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final http.Client _http;
  final OperationReceiptLookup _receipts;
  final Duration uploadTimeout;

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) =>
      _receipts.lookup(operationId);

  @override
  Future<PendingRecordsResult> listRecords({
    required String ranchId,
    required RecordQuality quality,
    int page = 1,
  }) async {
    _checkPage(page);
    final query = [
      'page=$page',
      'page_size=$pendingPageSize',
      'ordering=folio',
      'estado_registro=${quality.code}',
    ].join('&');
    final result = await _client.get('${animalsPath(ranchId)}?$query');
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = _pagination(meta, page);
        final records = _readList(data, AnimalRecord.tryParse);
        if (pagination == null ||
            records == null ||
            !_fits(records.length, pagination) ||
            // El servidor debe respetar el filtro que se le pidió.
            records.any((record) => record.qualityCode != quality.code)) {
          break;
        }
        return PendingRecordsLoaded(records: records, pagination: pagination);
      case ApiSuccess():
        break;
      case ApiFailure():
        return PendingRecordsFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return PendingRecordsFailed(
      message: _unrecognizedResponse,
      supportReference: result.requestId,
    );
  }

  @override
  Future<AnimalRecord?> refreshRecord({
    required String ranchId,
    required String animalId,
  }) async {
    final result = await _client.get(
      '${animalsPath(ranchId)}${Uri.encodeComponent(animalId)}/',
    );
    if (result case ApiSuccess(statusCode: 200, :final data)) {
      final animal = AnimalRecord.tryParse(data);
      if (animal != null && animal.id.toLowerCase() == animalId.toLowerCase()) {
        return animal;
      }
    }
    return null;
  }

  @override
  Future<DuplicateReviewsResult> listDuplicateReviews({
    required String ranchId,
    required DuplicateReviewStatus status,
    int page = 1,
  }) async {
    _checkPage(page);
    final query = [
      'page=$page',
      'page_size=$pendingPageSize',
      'status=${status.code}',
    ].join('&');
    final result = await _client.get('${duplicateReviewsPath(ranchId)}?$query');
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = _pagination(meta, page);
        final reviews = _readList(data, DuplicateReview.tryParse);
        if (pagination == null ||
            reviews == null ||
            !_fits(reviews.length, pagination) ||
            reviews.any((review) => review.status != status)) {
          break;
        }
        return DuplicateReviewsLoaded(reviews: reviews, pagination: pagination);
      case ApiSuccess():
        break;
      // La cuenta no es la autoridad de REGLAS 3.5 en este rancho.
      case ApiNormalizedError(statusCode: 403):
        return DuplicateReviewsWithheld(supportReference: result.requestId);
      case ApiFailure():
        return DuplicateReviewsFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return DuplicateReviewsFailed(
      message: _unrecognizedResponse,
      supportReference: result.requestId,
    );
  }

  @override
  Future<RanchAffiliationResult> loadAffiliation({
    required String ranchId,
  }) async {
    final result = await _client.get(ranchPath(ranchId));
    if (result case ApiSuccess(
      statusCode: 200,
      data: final Map<String, Object?> data,
    )) {
      final id = data['id'];
      if (id is! String ||
          id.toLowerCase() != ranchId.toLowerCase() ||
          !data.containsKey('affiliation')) {
        return const RanchAffiliationUnknown();
      }
      final affiliation = data['affiliation'];
      if (affiliation == null) {
        return const RanchAffiliationLoaded(statusCode: null);
      }
      if (affiliation is Map<String, Object?>) {
        final status = affiliation['status'];
        if (isCode(status)) {
          return RanchAffiliationLoaded(statusCode: status as String);
        }
      }
    }
    return const RanchAffiliationUnknown();
  }

  @override
  Future<ReviewWriteResult> send(
    ReviewWrite write, {
    ProcessedEvidenceImage? image,
  }) async {
    switch (write) {
      case DuplicateResolution():
        final result = await _client.post(
          '${duplicateReviewsPath(write.ranchId)}'
          '${Uri.encodeComponent(write.reviewId)}/resolve/',
          body: write.toBody(),
        );
        return _readWrite(result, write, (data) {
          final review = DuplicateReview.tryParse(data);
          // La respuesta es la misma revisión, ya resuelta con esa decisión.
          if (review == null ||
              review.id.toLowerCase() != write.reviewId.toLowerCase() ||
              review.resolution?.decision != write.decision) {
            return null;
          }
          return ResolutionApplied(review: review);
        }, successStatus: 200);
      case EvidenceUpload():
        if (image == null || image.hash != write.sha256) {
          throw ArgumentError(
            'La carga necesita exactamente los bytes cuya huella declara.',
          );
        }
        final result = await _postMultipart(write, image);
        return _readWrite(result, write, (data) {
          final file = ServerFile.tryParse(data);
          // Solo «Disponible» confirma la carga (ADR-006).
          if (file == null ||
              file.id.toLowerCase() != write.fileId.toLowerCase() ||
              !file.isAvailable) {
            return null;
          }
          return EvidenceStored(file: file);
        }, successStatus: 201);
    }
  }

  /// Clasifica la respuesta de una escritura.
  ///
  /// Un éxito que no cumple lo esperado, un 5xx, un fallo de transporte o
  /// una respuesta fuera de contrato dejan el resultado **desconocido**: no
  /// se supone que no se guardó.
  static ReviewWriteResult _readWrite(
    ApiResult result,
    ReviewWrite write,
    ReviewWriteResult? Function(Object? data) readSuccess, {
    required int successStatus,
  }) {
    final receipt = result.receipt;
    // Un acuse de otra operación, o ilegible, no acredita esta escritura.
    final foreignReceipt =
        receipt is ApiReceiptMalformed ||
        (receipt is ApiReceipt &&
            receipt.operationId.toLowerCase() !=
                write.operationId.toLowerCase());
    final acknowledged = receipt is ApiReceipt && !foreignReceipt;
    switch (result) {
      case ApiSuccess(:final statusCode, :final data)
          when statusCode == successStatus && !foreignReceipt:
        final applied = readSuccess(data);
        if (applied != null) return applied;
        return _unknown(result);
      case ApiSuccess():
        return _unknown(result);
      case ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR'):
        return reviewRejectedFrom(
          details: result.details,
          supportReference: result.requestId,
        );
      case ApiNormalizedError(statusCode: final statusCode && (401 || 429)):
        return ReviewWriteFailed(
          kind: ReviewFailureKind.notProcessed,
          message: describeApiFailure(result),
          statusCode: statusCode,
          code: result.code,
          supportReference: result.requestId,
        );
      case ApiNormalizedError(:final statusCode) when statusCode >= 500:
        return _unknown(result);
      case ApiNormalizedError(:final statusCode, :final code):
        return ReviewWriteFailed(
          kind: ReviewFailureKind.rejected,
          message: describeWriteError(write, statusCode, code),
          statusCode: statusCode,
          code: code,
          acknowledged: acknowledged,
          supportReference: result.requestId,
        );
      // Un intermediario rechazó el cuerpo por su tamaño antes de que
      // llegara a OviAPI: no se procesó.
      case ApiOutOfContract(statusCode: 413) when write is EvidenceUpload:
        return ReviewWriteFailed(
          kind: ReviewFailureKind.rejected,
          message: describeWriteError(write, 413, 'PAYLOAD_TOO_LARGE'),
          statusCode: 413,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return _unknown(result);
    }
  }

  static ReviewWriteFailed _unknown(ApiResult result) => ReviewWriteFailed(
    kind: ReviewFailureKind.outcomeUnknown,
    message: result is ApiFailure
        ? describeApiFailure(result)
        : _unrecognizedResponse,
    statusCode: switch (result) {
      ApiSuccess(:final statusCode) => statusCode,
      ApiNormalizedError(:final statusCode) => statusCode,
      ApiOutOfContract(:final statusCode) => statusCode,
      _ => null,
    },
    supportReference: result.requestId,
  );

  /// Envía una sola vez el multipart de ADR-006. Un fallo de red o el tiempo
  /// agotado no dicen si el servidor recibió el archivo.
  Future<ApiResult> _postMultipart(
    EvidenceUpload write,
    ProcessedEvidenceImage image,
  ) async {
    final uri = _client.config.resolve(filesPath);
    try {
      return await _upload(uri, write, image).timeout(uploadTimeout);
    } on TimeoutException {
      return const ApiTransportError(ApiTransportProblem.timeout);
    } on Exception {
      return const ApiTransportError(ApiTransportProblem.noConnection);
    }
  }

  Future<ApiResult> _upload(
    Uri uri,
    EvidenceUpload write,
    ProcessedEvidenceImage image,
  ) async {
    final request = http.MultipartRequest('POST', uri)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json'
      ..fields.addAll(write.toFields())
      ..files.add(
        // El servidor decide el tipo por el contenido, no por el nombre ni
        // por el tipo declarado de la parte (ADR-006).
        http.MultipartFile.fromBytes(
          'file',
          image.bytes,
          filename: switch (image.format) {
            EvidenceImageFormat.png => 'evidencia.png',
            EvidenceImageFormat.jpeg => 'evidencia.jpg',
          },
        ),
      );
    final token = await _client.accessTokenProvider?.call();
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    final response = await http.Response.fromStream(await _http.send(request));
    return readContractResponse(
      statusCode: response.statusCode,
      bodyBytes: response.bodyBytes,
      headers: response.headers,
    );
  }

  static void _checkPage(int page) {
    if (page < 1) {
      throw ArgumentError.value(page, 'page', 'Debe ser ≥ 1 (ADR-003).');
    }
  }

  static AnimalPagination? _pagination(Map<String, Object?> meta, int page) {
    final pagination = AnimalPagination.tryParse(meta['pagination']);
    if (pagination == null ||
        pagination.page != page ||
        pagination.pageSize != pendingPageSize) {
      return null;
    }
    return pagination;
  }

  static bool _fits(int length, AnimalPagination pagination) =>
      length <= pagination.pageSize &&
      length <= pagination.totalItems &&
      (!pagination.hasNext || length == pagination.pageSize);

  static List<T>? _readList<T>(Object? data, T? Function(Object?) parse) {
    if (data is! List<Object?>) return null;
    final items = <T>[];
    for (final item in data) {
      final parsed = parse(item);
      if (parsed == null) return null;
      items.add(parsed);
    }
    return List.unmodifiable(items);
  }

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}

/// Mensaje para un rechazo conocido de una escritura de este módulo. Se
/// decide por estado y código, nunca por el texto del servidor.
UserMessage describeWriteError(ReviewWrite write, int statusCode, String code) {
  switch (write) {
    case DuplicateResolution():
      switch (code) {
        case 'VERSION_CONFLICT':
          return const UserMessage(
            title: 'La revisión o el primer parto cambiaron mientras decidías.',
            action:
                'Tu decisión no se aplicó. Vuelve a abrir el posible '
                'duplicado para revisar la versión actual antes de decidir.',
          );
        case 'STATE_CONFLICT':
          return const UserMessage(
            title: 'Esta captura ya no se puede resolver como la enviaste.',
            action:
                'Puede que alguien más ya la haya resuelto, o que ya no '
                'pueda guardarse como se recibió. Actualiza la lista para '
                'ver cómo quedó.',
          );
        case 'ANIMAL_FOLIO_CONFLICT':
          return const UserMessage(
            title: 'Un folio de la captura ya está ocupado en este rancho.',
            action:
                'La captura no se admitió y no se creó ninguna cría. Revisa '
                'si ese folio corresponde al mismo animal antes de decidir.',
          );
        case 'PERMISSION_DENIED':
          return const UserMessage(
            title: 'Tu cuenta no puede resolver este posible duplicado.',
            action:
                'En un rancho afiliado lo resuelve la asociación; en uno '
                'independiente, un dueño con esa facultad.',
          );
      }
    case EvidenceUpload():
      if (statusCode == 413) {
        return const UserMessage(
          title: 'La fotografía pesa más de lo que el servidor admite (5 MB).',
          action: 'Toma o elige otra fotografía. El registro no cambió.',
        );
      }
      if (statusCode == 415) {
        return const UserMessage(
          title: 'El servidor no admite ese tipo de archivo.',
          action:
              'Elige una fotografía JPEG, PNG o WebP. El registro no cambió.',
        );
      }
      if (code == 'PERMISSION_DENIED') {
        return const UserMessage(
          title: 'Tu cuenta no puede adjuntar fotografías a este registro.',
          action:
              'Si lo necesitas, pide al dueño del rancho que te lo conceda. '
              'El registro no cambió.',
        );
      }
  }
  return describeErrorCode(code);
}
