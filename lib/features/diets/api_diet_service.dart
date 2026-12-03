/// Implementación de [DietService] contra OviAPI (DOC-002 §1.6.8, ADR-001,
/// ADR-002, ADR-003 y ADR-005).
library;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../animals/animal_service.dart' show AnimalPagination;
import 'diet_evidence.dart';
import 'diet_models.dart';
import 'diet_service.dart';

String _ranch(String ranchId) => 'ranches/${Uri.encodeComponent(ranchId)}/';

String nutritionProfilesPath(String ranchId) =>
    '${_ranch(ranchId)}nutrition-profiles/';

String ingredientsPath(String ranchId) => '${_ranch(ranchId)}ingredients/';

String formulasPath(String ranchId) => '${_ranch(ranchId)}formulas/';

String formulaEvaluationsPath(String ranchId) =>
    '${_ranch(ranchId)}formula-evaluations/';

String profileValidatePath(String ranchId, String profileId) =>
    '${nutritionProfilesPath(ranchId)}${Uri.encodeComponent(profileId)}/'
    'validate/';

String formulaValidatePath(String ranchId, String formulaId) =>
    '${formulasPath(ranchId)}${Uri.encodeComponent(formulaId)}/validate/';

String dietAssignmentsPath(String ranchId, String animalId) =>
    '${_ranch(ranchId)}animals/${Uri.encodeComponent(animalId)}/'
    'diet-assignments/';

final class ApiDietService implements DietService, DietReviewEvidenceService {
  ApiDietService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;
  final OperationReceiptLookup _receipts;

  static const String _page = 'page=1&page_size=$dietPageSize';

  @override
  Future<bool> uploadReviewPdf(
    DietReviewDocument document,
    DietReviewPdf pdf, {
    required bool Function() canSend,
  }) async {
    final response = await _client.uploadPhoto(
      'files/',
      fields: {
        'operation_id': pdf.operationId,
        'file_id': pdf.fileId,
        'resource_id': document.resourceId,
        'purpose': document.purpose.apiCode,
        'sha256': pdf.sha256Hash,
      },
      bytes: pdf.bytes,
      filename: 'informe.pdf',
      canSend: canSend,
    );
    if (!canSend() ||
        response is! ApiSuccess ||
        response.statusCode != 201 ||
        response.data is! Map<String, Object?> ||
        response.receipt is! ApiReceipt) {
      return false;
    }
    final data = response.data! as Map<String, Object?>;
    final receipt = response.receipt as ApiReceipt;
    return data['id'] == pdf.fileId &&
        data['status'] == 'AVAILABLE' &&
        data['content_type'] == 'application/pdf' &&
        data['version'] is int &&
        receipt.status == ApiReceiptStatus.confirmed &&
        receipt.operationId == pdf.operationId &&
        receipt.resourceId == pdf.fileId &&
        receipt.resourceVersion == data['version'];
  }

  @override
  Future<DietListResult<NutritionProfileView>> listProfiles({
    required String ranchId,
  }) => _list(
    '${nutritionProfilesPath(ranchId)}?$_page',
    NutritionProfileView.tryParse,
  );

  @override
  Future<DietListResult<FormulaVersionView>> listFormulas({
    required String ranchId,
  }) => _list('${formulasPath(ranchId)}?$_page', FormulaVersionView.tryParse);

  @override
  Future<DietListResult<IngredientNameView>> listIngredients({
    required String ranchId,
  }) =>
      _list('${ingredientsPath(ranchId)}?$_page', IngredientNameView.tryParse);

  @override
  Future<FormulaVersionView?> fetchFormula({
    required String ranchId,
    required String formulaId,
    required int version,
  }) async {
    final result = await _client.get(
      '${formulasPath(ranchId)}${Uri.encodeComponent(formulaId)}/'
      '?version=$version',
    );
    if (result is! ApiSuccess || result.statusCode != 200) return null;
    final formula = FormulaVersionView.tryParse(result.data);
    // Debe ser exactamente la versión pedida.
    return formula != null &&
            formula.id.toLowerCase() == formulaId.toLowerCase() &&
            formula.version == version
        ? formula
        : null;
  }

  @override
  Future<DietListResult<DietAssignmentView>> listAssignments({
    required String ranchId,
    required String animalId,
  }) => _list(
    '${dietAssignmentsPath(ranchId, animalId)}?$_page',
    (raw) => DietAssignmentView.tryParse(raw, animalId: animalId),
  );

  Future<DietListResult<T>> _list<T>(
    String path,
    T? Function(Object?) parse,
  ) async {
    final result = await _client.get(path);
    switch (result) {
      case ApiSuccess(
        statusCode: 200,
        data: final List<Object?> data,
        :final meta,
      ):
        final pagination = AnimalPagination.tryParse(meta['pagination']);
        if (pagination == null || data.length > dietPageSize) break;
        final items = <T>[];
        for (final raw in data) {
          final item = parse(raw);
          // Un elemento fuera de contrato invalida la página: no se ocultan
          // registros en silencio.
          if (item == null) {
            return DietListFailed(
              message: _unrecognized,
              supportReference: result.requestId,
            );
          }
          items.add(item);
        }
        return DietListLoaded(
          List.unmodifiable(items),
          hasMore: pagination.hasNext,
        );
      case ApiSuccess():
        break;
      case ApiNormalizedError(statusCode: 403 || 404):
        return DietListWithheld(supportReference: result.requestId);
      case ApiFailure():
        return DietListFailed(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        );
    }
    return DietListFailed(
      message: _unrecognized,
      supportReference: result.requestId,
    );
  }

  @override
  Future<DietSendResult> send({
    required String path,
    required Map<String, Object?> body,
    required String operationId,
  }) async {
    final result = await _client.post(path, body: body);
    return switch (result) {
      ApiSuccess(statusCode: 200 || 201) => _accepted(result, operationId),
      ApiSuccess(statusCode: 202) => _underReview(result, operationId),
      ApiSuccess() => _unknown(result.requestId),
      ApiNormalizedError(statusCode: 409, code: 'IDEMPOTENCY_CONFLICT') =>
        DietSendIdempotencyConflict(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        ),
      // Un 5xx no acredita que la escritura se haya revertido.
      ApiNormalizedError(:final statusCode)
          when statusCode >= 500 && statusCode < 600 =>
        DietSendUnknown(
          message: describeApiFailure(result),
          supportReference: result.requestId,
        ),
      ApiNormalizedError(statusCode: 401 || 429) => DietSendNotProcessed(
        message: describeApiFailure(result),
        supportReference: result.requestId,
      ),
      ApiNormalizedError(:final statusCode, :final code)
          when statusCode >= 400 && statusCode < 500 =>
        DietSendRejected(
          message: switch ((statusCode, code)) {
            (403, _) => dietDeniedMessage,
            (409, 'VERSION_CONFLICT' || 'STATE_CONFLICT') =>
              dietVersionConflictMessage,
            _ => describeApiFailure(result),
          },
          details: result.details,
          serverMessage: result.message,
          supportReference: result.requestId,
        ),
      ApiFailure() => DietSendUnknown(
        message: describeApiFailure(result),
        supportReference: result.requestId,
      ),
    };
  }

  @override
  Future<ReceiptLookupResult> lookup(String operationId) =>
      _receipts.lookup(operationId);

  /// Si trae acuse, debe ser de esta operación; si no, no se sabe qué pasó.
  static DietSendResult _accepted(ApiSuccess result, String operationId) {
    final receiptOk = switch (result.receipt) {
      ApiReceiptAbsent() => true,
      ApiReceiptMalformed() => false,
      ApiReceipt(operationId: final received, :final status) =>
        received.toLowerCase() == operationId.toLowerCase() &&
            (status == ApiReceiptStatus.confirmed ||
                status == ApiReceiptStatus.evidencePending),
    };
    if (!receiptOk || result.data is! Map<String, Object?>) {
      return _unknown(result.requestId);
    }
    return DietSendAccepted(
      data: result.data,
      supportReference: result.requestId,
    );
  }

  static DietSendResult _underReview(ApiSuccess result, String operationId) {
    final receipt = result.receipt;
    if (receipt is! ApiReceipt ||
        receipt.status != ApiReceiptStatus.underReview ||
        receipt.operationId.toLowerCase() != operationId.toLowerCase()) {
      return _unknown(result.requestId);
    }
    return DietSendUnderReview(supportReference: result.requestId);
  }

  static DietSendUnknown _unknown(String? requestId) =>
      DietSendUnknown(message: _unrecognized, supportReference: requestId);

  static final UserMessage _unrecognized = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}

/// 403 al escribir: falta la concesión o la acreditación profesional.
const UserMessage dietDeniedMessage = UserMessage(
  title: 'El servidor no permitió esta acción con tu cuenta en este rancho.',
  action:
      'Validar exige la concesión de validación nutricional y una '
      'acreditación profesional verificada; asignar exige la autorización '
      'del rancho. Si crees que es un error, pide al dueño que lo revise.',
);

/// 409 de versión o estado: lo mostrado ya no es la versión vigente.
const UserMessage dietVersionConflictMessage = UserMessage(
  title: 'La información cambió en el servidor desde que la abriste.',
  action:
      'Vuelve a cargar la lista y revisa la versión actual antes de '
      'intentar de nuevo.',
);
