import '../evidence/evidence_models.dart';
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
    required int baseVersion,
    required String associationId,
    String? operationId,
    required Iterable<PublicOfferField> confirmedFields,
    required OfferVisibility confirmedAudience,
    required bool ownerConfirmed,
    required bool online,
  });

  Future<CommercialResult> pause({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    required String reason,
    required bool online,
  });

  Future<CommercialResult> reserve({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    String? note,
    required bool online,
  });

  Future<CommercialResult> close({
    required String ranchId,
    required String offerId,
    required int baseVersion,
    String? operationId,
    required String reason,
    String? movementId,
    required bool online,
  });
}

abstract interface class CommercialPhotoUploader {
  Future<bool> uploadCommercialPhoto({
    required String animalId,
    required String fileId,
    required String operationId,
    required ProcessedEvidenceImage image,
    required bool Function() canSend,
  });
}
