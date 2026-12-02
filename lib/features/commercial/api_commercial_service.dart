import '../../api/api_client.dart';
import '../../api/api_result.dart';
import 'commercial_models.dart';
import 'commercial_service.dart';

/// Implementación del contrato API-054 de ofertas comerciales.
final class ApiCommercialService implements CommercialService {
  ApiCommercialService(this._client);
  final ApiClient _client;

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
    return _offerResult(result, expectedStatus: 201);
  }

  @override
  Future<CommercialResult> publish({
    required String ranchId,
    required String offerId,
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
    if (confirmedFields.isEmpty) {
      return const CommercialFailed(
        message: 'Confirma al menos un campo público.',
      );
    }
    if (confirmedAudience == OfferVisibility.external && !ownerConfirmed) {
      return const CommercialFailed(
        message: 'La publicación externa requiere confirmación del dueño.',
      );
    }
    final result = await _client.post(
      _offerAction(ranchId, offerId, 'publish'),
      body: {
        'campos_publicos_confirmados': confirmedFields
            .map((field) => field.code)
            .toList(),
        'audiencia_confirmada': confirmedAudience.code,
      },
    );
    return _offerResult(result, expectedStatus: 200);
  }

  @override
  Future<CommercialResult> pause({
    required String ranchId,
    required String offerId,
    required String reason,
    required bool online,
  }) => _action(ranchId, offerId, 'pause', {'motivo': reason}, online);

  @override
  Future<CommercialResult> reserve({
    required String ranchId,
    required String offerId,
    String? note,
    required bool online,
  }) => _action(ranchId, offerId, 'reserve', {
    if (note != null && note.trim().isNotEmpty) 'nota_reserva': note.trim(),
  }, online);

  @override
  Future<CommercialResult> close({
    required String ranchId,
    required String offerId,
    required String reason,
    String? movementId,
    required bool online,
  }) => _action(ranchId, offerId, 'close', {
    'motivo_cierre': reason,
    'movement_id': ?movementId,
  }, online);

  Future<CommercialResult> _action(
    String ranchId,
    String offerId,
    String action,
    Map<String, Object?> body,
    bool online,
  ) async {
    if (!online) return _offlineFailure();
    final result = await _client.post(
      _offerAction(ranchId, offerId, action),
      body: body,
    );
    return _offerResult(result, expectedStatus: 200);
  }

  CommercialResult _offerResult(
    ApiResult result, {
    required int expectedStatus,
  }) {
    if (result case ApiSuccess(statusCode: final status, data: final data)
        when status == expectedStatus) {
      final offer = CommercialOffer.tryParse(data);
      if (offer != null) {
        return CommercialSucceeded(offer, supportReference: result.requestId);
      }
      return CommercialFailed(
        message: 'OviAPI confirmó la solicitud, pero devolvió una oferta fuera del contrato.',
        supportReference: result.requestId,
      );
    }
    return _failure(result);
  }

  CommercialResult _failure(ApiResult result) => CommercialFailed(
    message: commercialFailureMessage(result),
    supportReference: result.requestId,
  );

  CommercialResult _offlineFailure() => const CommercialFailed(
    message: 'Publicar y gestionar ofertas requiere conexión activa. No se guardó ningún cambio.',
  );
}
