import 'commercial_models.dart';

/// API-054 / CONTRATOS_API.md §1.6.11. Mutaciones comerciales solo en línea.
abstract interface class CommercialService {
  Future<CommercialResult> listOffers({required String ranchId});

  Future<CommercialResult> createDraft({
    required String ranchId,
    required CommercialOfferDraft draft,
    required bool online,
  });

  Future<CommercialResult> publish({
    required String ranchId,
    required String offerId,
    required Iterable<PublicOfferField> confirmedFields,
    required OfferVisibility confirmedAudience,
    required bool ownerConfirmed,
    required bool online,
  });

  Future<CommercialResult> pause({
    required String ranchId,
    required String offerId,
    required String reason,
    required bool online,
  });

  Future<CommercialResult> reserve({
    required String ranchId,
    required String offerId,
    String? note,
    required bool online,
  });

  Future<CommercialResult> close({
    required String ranchId,
    required String offerId,
    required String reason,
    String? movementId,
    required bool online,
  });
}
