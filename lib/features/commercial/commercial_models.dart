import '../../api/api_result.dart';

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
  approximateAge('edad_aproximada', 'Edad aproximada'),
  publicIdentifier('identificacion_publica', 'Identificación pública');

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
  }) : photoIds = List.unmodifiable(photoIds),
       publicFields = List.unmodifiable(publicFields);

  final String animalId;
  final String description;
  final List<String> photoIds;
  final List<PublicOfferField> publicFields;
  final OfferVisibility visibility;
  final bool askingPrice;
  final int? priceMxn;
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
    if (photoIds.isEmpty) return 'Confirma al menos una foto autorizada.';
    if (publicFields.isEmpty) return 'Elige los campos que se mostrarán.';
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
  });

  final String id;
  final String animalId;
  final OfferStatus status;
  final OfferVisibility visibility;
  final List<String> photoIds;
  final int? priceMxn;
  final bool priceOnRequest;
  final String description;
  final String? municipality;
  final String? movementId;

  static CommercialOffer? tryParse(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final id = value['id'];
    final animalId = value['animal_id'];
    final status = OfferStatus.parse(value['status']);
    final visibilityCode = value['visibilidad'];
    OfferVisibility? visibility;
    for (final item in OfferVisibility.values) {
      if (item.code == visibilityCode) visibility = item;
    }
    final photos = value['photo_ids'];
    final price = value['precio_mxn'];
    if (id is! String ||
        animalId is! String ||
        status == null ||
        visibility == null ||
        photos is! List ||
        photos.any((photo) => photo is! String) ||
        (price != null && price is! int)) {
      return null;
    }
    return CommercialOffer(
      id: id,
      animalId: animalId,
      status: status,
      visibility: visibility,
      photoIds: List<String>.unmodifiable(photos.cast<String>()),
      priceMxn: price as int?,
      priceOnRequest: price == null,
      description: value['descripcion'] is String
          ? value['descripcion'] as String
          : '',
      municipality: value['municipio'] is String
          ? value['municipio'] as String
          : null,
      movementId: value['movement_id'] is String
          ? value['movement_id'] as String
          : null,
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
  const CommercialFailed({required this.message, this.supportReference});
  final String message;
  @override
  final String? supportReference;
}

String commercialFailureMessage(ApiResult result) => switch (result) {
  ApiTransportError(:final problem) =>
    problem == ApiTransportProblem.timeout
        ? 'La solicitud tardó demasiado. Comprueba la conexión y vuelve a intentar.'
        : 'No hay conexión con OviAPI. La oferta no se publicó.',
  ApiNormalizedError(statusCode: 401) =>
    'La sesión venció. Vuelve a iniciar sesión.',
  ApiNormalizedError(statusCode: 403) => 'Tu permiso no permite esta acción.',
  ApiNormalizedError(statusCode: 404) =>
    'La oferta o el animal ya no está disponible.',
  ApiNormalizedError(:final message) => message,
  _ => 'OviAPI respondió fuera del contrato esperado.',
};
