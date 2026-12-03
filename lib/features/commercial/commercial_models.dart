import '../../api/api_result.dart';
import '../../api/operation_id.dart';

enum OfferStatus {
  draft('DRAFT', 'Borrador'),
  published('PUBLISHED', 'Publicada'),
  paused('PAUSED', 'Pausada'),
  reserved('RESERVED', 'Reservada'),
  closed('CLOSED', 'Cerrada');

  const OfferStatus(this.code, this.label);
  final String code;
  final String label;

  static OfferStatus? parse(Object? value) {
    for (final status in values) {
      if (status.code == value) return status;
    }
    return null;
  }
}

enum OfferVisibility {
  association('ASSOCIATION', 'Miembros autorizados de la asociación'),
  external('EXTERNAL', 'Fuera de la asociación');

  const OfferVisibility(this.code, this.label);
  final String code;
  final String label;
}

/// Campos que pueden mostrarse en una oferta. Es una lista permitida: los
/// modelos de expediente, sanidad, ubicación precisa y contactos de terceros
/// nunca forman parte de este tipo ni de las solicitudes comerciales.
enum PublicOfferField {
  description('descripcion', 'Descripción'),
  breed('raza_codigo', 'Raza'),
  sex('sexo', 'Sexo'),
  approximateAge('edad', 'Edad'),
  publicIdentifier('folio', 'Folio');

  const PublicOfferField(this.code, this.label);
  final String code;
  final String label;
}

final class CommercialOfferDraft {
  CommercialOfferDraft({
    required this.animalId,
    required this.description,
    required Iterable<String> photoIds,
    required Iterable<PublicOfferField> publicFields,
    required this.visibility,
    required this.askingPrice,
    required this.priceMxn,
    this.municipality,
    this.externalPublicationConfirmed = false,
    this.contactChannel,
    this.contactValue,
    this.contactConsent = false,
  }) : operationId = newOperationId(),
       photoIds = List.unmodifiable(photoIds),
       publicFields = List.unmodifiable(publicFields);

  final String animalId;
  final String operationId;
  final String description;
  final List<String> photoIds;
  final List<PublicOfferField> publicFields;
  final OfferVisibility visibility;
  final bool askingPrice;
  final num? priceMxn;
  final String? municipality;
  final bool externalPublicationConfirmed;
  final String? contactChannel;
  final String? contactValue;
  final bool contactConsent;

  String? get validationError {
    if (animalId.trim().isEmpty) return 'Elige el animal de esta oferta.';
    if (description.trim().isEmpty) return 'Escribe una descripción.';
    if (municipality == null || municipality!.trim().isEmpty) {
      return 'Indica el municipio aproximado.';
    }
    if (photoIds.length > 10) return 'Adjunta hasta diez fotos autorizadas.';
    if (visibility == OfferVisibility.external &&
        !externalPublicationConfirmed) {
      return 'El dueño debe autorizar expresamente la publicación externa.';
    }
    if (!askingPrice && (priceMxn == null || priceMxn! <= 0)) {
      return 'Indica un precio positivo en MXN o elige «A consultar».';
    }
    if (contactValue == null || contactValue!.trim().isEmpty) {
      return 'Indica un contacto propio autorizado.';
    }
    if (!contactConsent) {
      return 'Confirma que autorizas publicar este medio de contacto propio.';
    }
    return null;
  }

  /// Construye el cuerpo a partir de una lista blanca para no serializar datos
  /// de animal, rancho o personas que no pertenecen al anuncio.
  Map<String, Object?> toOfferJson() => {
    'operation_id': operationId,
    'animal_id': animalId.trim(),
    'descripcion': description.trim(),
    'photo_ids': photoIds,
    'precio_mxn': askingPrice ? null : priceMxn,
    'municipio': municipality?.trim(),
    'visibilidad': visibility.code,
    'contacto_autorizado': {
      'canal': contactChannel,
      'valor': contactValue!.trim(),
      'consentimiento': contactConsent,
    },
  };
}

final class CommercialOffer {
  const CommercialOffer({
    required this.id,
    required this.animalId,
    required this.status,
    required this.visibility,
    required this.photoIds,
    required this.priceMxn,
    required this.priceOnRequest,
    this.description = '',
    this.municipality,
    this.movementId,
    this.ranchId,
    this.version = 1,
    this.publicFolio,
    this.available = true,
  });

  final String id;
  final String? animalId;
  final String? ranchId;
  final int version;
  final String? publicFolio;
  final bool available;
  final OfferStatus status;
  final OfferVisibility visibility;
  final List<String> photoIds;
  final num? priceMxn;
  final bool priceOnRequest;
  final String description;
  final String? municipality;
  final String? movementId;

  static CommercialOffer? tryParse(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final id = value['id'];
    final animalId = value['animal_id'];
    final ranchId = value['ranch_id'];
    final version = value['version'];
    final status = OfferStatus.parse(value['status']);
    final visibilityCode = value['visibilidad'];
    OfferVisibility? visibility;
    for (final item in OfferVisibility.values) {
      if (item.code == visibilityCode) visibility = item;
    }
    final photos = value['photo_ids'];
    final rawPrice = value['precio_mxn'];
    final price = switch (rawPrice) {
      final num value when value.isFinite => value,
      final String value => num.tryParse(value),
      _ => null,
    };
    final animal = value['animal'];
    if (id is! String ||
        version is! int ||
        version < 1 ||
        (ranchId != null && ranchId is! String) ||
        (ranchId != null && animalId is! String) ||
        status == null ||
        visibility == null ||
        photos is! List ||
        photos.any((photo) => photo is! String) ||
        (rawPrice != null && (price == null || !price.isFinite))) {
      return null;
    }
    return CommercialOffer(
      id: id,
      animalId: animalId is String ? animalId : null,
      ranchId: ranchId as String?,
      version: version,
      publicFolio: animal is Map<String, Object?> && animal['folio'] is String
          ? animal['folio'] as String
          : null,
      available: value['disponible'] != false,
      status: status,
      visibility: visibility,
      photoIds: List<String>.unmodifiable(photos.cast<String>()),
      priceMxn: price,
      priceOnRequest: price == null,
      description: value['descripcion'] is String
          ? value['descripcion'] as String
          : '',
      municipality: value['municipio'] is String
          ? value['municipio'] as String
          : null,
      movementId: switch (value['cierre']) {
        {'movement_id': final String movement} => movement,
        _ => null,
      },
    );
  }
}

sealed class CommercialResult {
  const CommercialResult();
  String? get supportReference;
}

final class CommercialSucceeded extends CommercialResult {
  const CommercialSucceeded(this.offer, {this.supportReference});
  final CommercialOffer offer;
  @override
  final String? supportReference;
}

final class CommercialListLoaded extends CommercialResult {
  CommercialListLoaded(
    Iterable<CommercialOffer> offers, {
    this.supportReference,
  }) : offers = List.unmodifiable(offers);
  final List<CommercialOffer> offers;
  @override
  final String? supportReference;
}

final class CommercialFailed extends CommercialResult {
  const CommercialFailed({
    required this.message,
    this.supportReference,
    this.unknownOutcome = false,
  });
  final String message;
  final bool unknownOutcome;
  @override
  final String? supportReference;
}

String commercialFailureMessage(ApiResult result) => switch (result) {
  ApiTransportError() => 'No se pudo confirmar la acción. Revisa la conexión y reintenta la misma solicitud.',
  ApiNormalizedError(statusCode: 401) =>
    'La sesión venció. Vuelve a iniciar sesión.',
  ApiNormalizedError(statusCode: 403) => 'Tu permiso no permite esta acción.',
  ApiNormalizedError(statusCode: 404) =>
    'La oferta o el animal ya no está disponible.',
  ApiNormalizedError(statusCode: 409) =>
    'La oferta o el ovino cambió. Actualiza la lista y revisa su estado.',
  ApiNormalizedError(statusCode: 400) =>
    'Revisa los datos, el contacto verificado y la afiliación del rancho.',
  _ => 'No se pudo confirmar la acción. Comprueba la conexión y reintenta.',
};
