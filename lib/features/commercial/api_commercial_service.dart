import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../evidence/evidence_models.dart';
import 'commercial_models.dart';
import 'commercial_service.dart';

/// Implementación del contrato API-054 de ofertas comerciales.
final class ApiCommercialService
    implements CommercialService, CommercialPhotoUploader {
  ApiCommercialService(this._client);
  final ApiClient _client;

  @override
  Future<bool> uploadCommercialPhoto({
    required String animalId,
    required String fileId,
    required String operationId,
    required ProcessedEvidenceImage image,
    required bool Function() canSend,
  }) async {
    final response = await _client.uploadPhoto(
      'files/',
      fields: {
        'operation_id': operationId,
        'file_id': fileId,
        'resource_id': animalId,
        'purpose': 'COMMERCIAL',
        'sha256': image.hash,
      },
      bytes: image.bytes,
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
    return data['id'] == fileId &&
        data['status'] == 'AVAILABLE' &&
        receipt.status == ApiReceiptStatus.confirmed &&
        receipt.operationId == operationId &&
        receipt.resourceId == fileId &&
        receipt.resourceVersion == data['version'];
  }

  String _ranchOffers(String ranchId) =>
      'ranches/${Uri.encodeComponent(ranchId)}/offers/';

  String _offerAction(String ranchId, String offerId, String action) =>
      '${_ranchOffers(ranchId)}${Uri.encodeComponent(offerId)}/$action/';

  @override
  Future<CommercialResult> listOffers({required String ranchId}) async {
    final result = await _client.get('offers/');
    if (result case ApiSuccess(
      statusCode: 200,
      data: final List<Object?> rows,
    )) {
      final offers = rows.map(CommercialOffer.tryParse).toList();
      if (offers.any((offer) => offer == null)) {
        return CommercialFailed(
          message: 'OviAPI devolvió una oferta fuera del contrato.',
          supportReference: result.requestId,
        );
      }
      // La API aplica audiencia y ámbito. El filtro local impide presentar
      // ofertas de otro rancho si la respuesta incluye esa referencia.
      final scoped = <CommercialOffer>[];
      for (final (index, row) in rows.indexed) {
        final offer = offers[index]!;
        if (row is Map<String, Object?> &&
            (!row.containsKey('ranch_id') || row['ranch_id'] == ranchId)) {
          scoped.add(offer);
        }
      }
      return CommercialListLoaded(scoped, supportReference: result.requestId);
    }
    return _failure(result);
  }

  @override
  Future<CommercialResult> createDraft({
    required String ranchId,
    required CommercialOfferDraft draft,
    required bool online,
  }) async {
    final validation = draft.validationError;
    if (!online) return _offlineFailure();
    if (validation != null) return CommercialFailed(message: validation);
    final result = await _client.post(
      _ranchOffers(ranchId),
      body: draft.toOfferJson(),
    );
    return _offerResult(
      result,
      expectedStatus: 201,
      operationId: draft.operationId,
      ranchId: ranchId,
    );
  }

  @override
  Future<CommercialResult> publish({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    required String associationId,
    String? operationId,
    required Iterable<PublicOfferField> confirmedFields,
    required OfferVisibility confirmedAudience,
    required bool ownerConfirmed,
    required bool online,
  }) async {
    if (!online) return _offlineFailure();
    if (!ownerConfirmed) {
      return const CommercialFailed(
        message: 'Solo el dueño puede confirmar la publicación.',
      );
    }
    final commandId = operationId ?? newOperationId();
    final result = await _client.post(
      _offerAction(ranchId, offerId, 'publish'),
      body: {
        'operation_id': commandId,
        'base_version': baseVersion,
        'campos_publicos_confirmados': confirmedFields
            .where((field) => field != PublicOfferField.description)
            .map((field) => field.code)
            .toList(),
        'audiencia_confirmada': {
          'visibilidad': confirmedAudience.code,
          'association_id': associationId,
        },
      },
    );
    return _offerResult(
      result,
      expectedStatus: 200,
      operationId: commandId,
      ranchId: ranchId,
      offerId: offerId,
    );
  }

  @override
  Future<CommercialResult> pause({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    required String reason,
    required bool online,
  }) => _action(ranchId, offerId, 'pause', baseVersion, operationId, {
    'motivo': reason,
  }, online);

  @override
  Future<CommercialResult> reserve({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    String? note,
    required bool online,
  }) => _action(ranchId, offerId, 'reserve', baseVersion, operationId, {
    if (note != null && note.trim().isNotEmpty) 'nota_reserva': note.trim(),
  }, online);

  @override
  Future<CommercialResult> close({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    required String reason,
    String? movementId,
    required bool online,
  }) => _action(ranchId, offerId, 'close', baseVersion, operationId, {
    'motivo_cierre': reason,
    'movement_id': ?movementId,
  }, online);

  Future<CommercialResult> _action(
    String ranchId,
    String offerId,
    String action,
    int baseVersion,
    String? operationId,
    Map<String, Object?> body,
    bool online,
  ) async {
    if (!online) return _offlineFailure();
    final commandId = operationId ?? newOperationId();
    final result = await _client.post(
      _offerAction(ranchId, offerId, action),
      body: {'operation_id': commandId, 'base_version': baseVersion, ...body},
    );
    return _offerResult(
      result,
      expectedStatus: 200,
      operationId: commandId,
      ranchId: ranchId,
      offerId: offerId,
    );
  }

  CommercialResult _offerResult(
    ApiResult result, {
    required int expectedStatus,
    required String operationId,
    required String ranchId,
    String? offerId,
  }) {
    if (result case ApiSuccess(statusCode: final status, data: final data)
        when status == expectedStatus) {
      final offer = CommercialOffer.tryParse(data);
      final receipt = result.receipt;
      if (offer != null &&
          offer.ranchId == ranchId &&
          (offerId == null || offer.id == offerId) &&
          receipt is ApiReceipt &&
          receipt.operationId == operationId &&
          receipt.status == ApiReceiptStatus.confirmed &&
          receipt.resourceId == offer.id &&
          receipt.resourceVersion == offer.version) {
        return CommercialSucceeded(offer, supportReference: result.requestId);
      }
      return CommercialFailed(
        message: 'No se pudo confirmar el estado de la oferta. Reintenta la misma acción.',
        supportReference: result.requestId,
        unknownOutcome: true,
      );
    }
    return _failure(result);
  }

  CommercialResult _failure(ApiResult result) => CommercialFailed(
    message: commercialFailureMessage(result),
    supportReference: result.requestId,
    unknownOutcome:
        result is ApiTransportError ||
        result is ApiOutOfContract ||
        result is ApiNormalizedError && result.statusCode >= 500,
  );

  CommercialResult _offlineFailure() => const CommercialFailed(
    message: 'Publicar y gestionar ofertas requiere conexión activa. No se guardó ningún cambio.',
  );
}
