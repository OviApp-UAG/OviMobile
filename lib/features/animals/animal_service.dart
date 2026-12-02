/// Puerto para consultar y registrar animales. La interfaz depende de este
/// contrato, no de cómo se cumple.
///
/// Implementaciones:
/// - `ApiAnimalService` (`api_animal_service.dart`): habla con OviAPI según
///   `CONTRATOS_API.md` 1.6.3 (`GET catalogs/`), 1.6.4 (`GET R/`), 1.6.5
///   (`GET/POST R/animals/`, `GET A/`) y 1.6.13 (`GET
///   sync/operations/{operation_id}/`).
///
/// Las pruebas usan dobles propios (`test/support/animal_fakes.dart`).
library;

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'animal_catalogs.dart';
import 'animal_draft.dart';
import 'animal_models.dart';

/// Tamaño de página de la lista de animales (predeterminado de ADR-003).
const int animalPageSize = 25;

/// Tamaño máximo de página de ADR-003.
const int maxAnimalPageSize = 100;

/// Consulta y alta de animales del rancho [ranchId] en nombre de la cuenta
/// en sesión. Nunca lanza por fallos de comunicación ni reintenta por su
/// cuenta.
abstract interface class AnimalService {
  /// Catálogo de raza o color (`GET catalogs/?kind=`).
  Future<AnimalCatalogResult> loadCatalog(CatalogKind kind);

  /// Página de animales ordenada por folio (`GET R/animals/`). Con [folio]
  /// filtra por folio exacto normalizado.
  Future<AnimalListResult> listAnimals({
    required String ranchId,
    int page = 1,
    int pageSize = animalPageSize,
    String? folio,
  });

  /// Ficha de un animal (`GET A/`).
  Future<AnimalDetailResult> fetchAnimal({
    required String ranchId,
    required String animalId,
  });

  /// Alta de [draft], que ya pasó [AnimalRegistrationDraft.validate].
  ///
  /// [operationId] identifica la intención: un reintento usa el mismo
  /// identificador y el mismo contenido (lo garantiza
  /// `PendingAnimalRegistrations`). [responsibleId] es la cuenta que declara
  /// los faltantes.
  Future<AnimalRegistrationResult> registerAnimal({
    required String ranchId,
    required AnimalRegistrationDraft draft,
    required String operationId,
    required String responsibleId,
  });

  /// Consulta el acuse del alta [operationId]
  /// (`GET sync/operations/{operation_id}/`, ADR-005).
  ///
  /// Un alta en duda nunca se reenvía sin consultar antes su acuse: si
  /// existe se aplica su estado; solo si el servidor confirma que no existe
  /// se reenvía la misma operación; si la consulta falla, el alta se
  /// conserva y se espera. Quien lo garantiza es
  /// `PendingAnimalRegistrations`.
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [ReceiptLookupFailed].
  Future<ReceiptLookupResult> lookupRegistration(String operationId);

  /// Referencia autorizada del propietario para un alta en [ranchId]
  /// (`propietario_id` de `AnimalCompra`), para una cuenta que no es dueña
  /// del rancho (RF-05: trabajador con captura).
  ///
  /// La referencia la entrega el servidor; la aplicación nunca la inventa
  /// ni la deduce. Si el servidor no se la da a esta cuenta, responde
  /// [OwnerReferenceWithheld].
  ///
  /// DOC-002 todavía no define de dónde obtiene esta referencia una cuenta
  /// que no es dueña: es una decisión pendiente con API-016 (ver README,
  /// «Límites de esta entrega»).
  Future<OwnerReferenceResult> loadOwnerReference({required String ranchId});
}

/// Resultado de pedir la referencia del propietario de un rancho.
sealed class OwnerReferenceResult {
  const OwnerReferenceResult();
}

/// El servidor entregó la referencia del dueño oficial del rancho.
final class OwnerReferenceLoaded extends OwnerReferenceResult {
  const OwnerReferenceLoaded(this.ownerId);

  /// Identificador interno del dueño oficial. Nunca se muestra.
  final String ownerId;
}

/// El servidor respondió, pero no entrega la referencia del propietario a
/// esta cuenta: el Rancho llegó sin ella, o la cuenta no puede consultar el
/// rancho (403 o 404). Reintentar no lo cambia.
final class OwnerReferenceWithheld extends OwnerReferenceResult {
  const OwnerReferenceWithheld({this.supportReference});

  final String? supportReference;
}

/// No se pudo consultar. No dice si la cuenta puede o no recibirla.
final class OwnerReferenceFailed extends OwnerReferenceResult {
  const OwnerReferenceFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Metadatos `meta.pagination` de ADR-003.
final class AnimalPagination {
  const AnimalPagination({
    required this.page,
    required this.pageSize,
    required this.totalItems,
    required this.totalPages,
    required this.hasNext,
    required this.hasPrevious,
  });

  final int page;
  final int pageSize;

  /// Total de animales que cumplen permisos y filtros, no la página.
  final int totalItems;
  final int totalPages;
  final bool hasNext;
  final bool hasPrevious;

  /// Lee y comprueba la coherencia de ADR-003; `null` si no cumple.
  static AnimalPagination? tryParse(Object? json) {
    if (json is! Map<String, Object?>) return null;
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
    if (page < 1 || pageSize < 1 || pageSize > maxAnimalPageSize) return null;
    if (totalItems < 0) return null;
    final expectedPages = totalItems == 0
        ? 1
        : (totalItems + pageSize - 1) ~/ pageSize;
    if (totalPages != expectedPages ||
        page > totalPages ||
        hasNext != (page < totalPages) ||
        hasPrevious != (page > 1)) {
      return null;
    }
    return AnimalPagination(
      page: page,
      pageSize: pageSize,
      totalItems: totalItems,
      totalPages: totalPages,
      hasNext: hasNext,
      hasPrevious: hasPrevious,
    );
  }
}

/// Resultado de cargar un catálogo.
sealed class AnimalCatalogResult {
  const AnimalCatalogResult();
}

final class AnimalCatalogLoaded extends AnimalCatalogResult {
  const AnimalCatalogLoaded(this.catalog);

  final AnimalCatalog catalog;
}

final class AnimalCatalogFailed extends AnimalCatalogResult {
  const AnimalCatalogFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Resultado de consultar una página de animales.
sealed class AnimalListResult {
  const AnimalListResult();
}

final class AnimalListLoaded extends AnimalListResult {
  const AnimalListLoaded({
    required this.animals,
    required this.pagination,
    this.fromDevice = false,
  });

  final List<AnimalRecord> animals;
  final AnimalPagination pagination;
  final bool fromDevice;
}

/// No se pudo obtener la página. Una consulta no cambia datos.
final class AnimalListFailed extends AnimalListResult {
  const AnimalListFailed({
    required this.message,
    this.supportReference,
    this.pageNotFound = false,
  });

  final UserMessage message;
  final String? supportReference;

  /// `404 NOT_FOUND` al pedir una página posterior a la última (ADR-003).
  final bool pageNotFound;
}

/// Resultado de consultar una ficha.
sealed class AnimalDetailResult {
  const AnimalDetailResult();
}

final class AnimalDetailLoaded extends AnimalDetailResult {
  const AnimalDetailLoaded(this.animal, {this.fromDevice = false});

  final AnimalRecord animal;
  final bool fromDevice;
}

final class AnimalDetailFailed extends AnimalDetailResult {
  const AnimalDetailFailed({
    required this.message,
    this.supportReference,
    this.accessLost = false,
  });

  final UserMessage message;
  final String? supportReference;
  final bool accessLost;
}

/// Resultado de intentar registrar un animal.
sealed class AnimalRegistrationResult {
  const AnimalRegistrationResult();
}

/// `201`: el animal quedó registrado. Su calidad (completo, provisional,
/// pendiente de evidencia) la calculó el servidor.
final class AnimalRegistered extends AnimalRegistrationResult {
  const AnimalRegistered({required this.animal, this.supportReference});

  final AnimalRecord animal;
  final String? supportReference;
}

/// `202`: el alta quedó en revisión con acuse `UNDER_REVIEW`; todavía no
/// forma parte del inventario (ADR-005).
final class AnimalRegistrationUnderReview extends AnimalRegistrationResult {
  const AnimalRegistrationUnderReview({
    required this.folio,
    this.supportReference,
  });

  /// Folio enviado, para explicar cuál quedó en revisión.
  final String folio;
  final String? supportReference;
}

/// El acuse del alta dice que el animal quedó registrado (`CONFIRMED` o
/// `EVIDENCE_PENDING`), pero su ficha no se puede mostrar ahora.
///
/// El alta terminó: no se reenvía ni se captura de nuevo.
final class AnimalRegistrationConfirmed extends AnimalRegistrationResult {
  const AnimalRegistrationConfirmed({
    required this.folio,
    required this.recordWithheld,
    this.supportReference,
  });

  /// Folio enviado, para decir cuál quedó registrado.
  final String folio;

  /// `true`: el acuse no identifica al animal (`resource_id` es anulable
  /// en ADR-005 y el canal restringido lo omite); no se sabe por qué.
  /// `false`: el acuse lo identifica, pero la consulta de la ficha falló.
  final bool recordWithheld;
  final String? supportReference;
}

/// Rechazo conocido de los datos: `400 VALIDATION_ERROR` o `409
/// ANIMAL_FOLIO_CONFLICT`, en la respuesta del envío o en el acuse de la
/// operación. El servidor no aplicó el alta.
final class AnimalRegistrationRejected extends AnimalRegistrationResult {
  const AnimalRegistrationRejected({
    required this.fieldMessages,
    this.generalMessages = const [],
    this.folioConflict = false,
    this.supportReference,
  });

  final Map<AnimalFormField, String> fieldMessages;
  final List<String> generalMessages;

  /// El folio normalizado ya está ocupado en este rancho (A-04). No trae
  /// ningún dato de la otra ficha.
  final bool folioConflict;
  final String? supportReference;
}

/// Arma el rechazo de validación a partir de un error de ADR-002, venga de
/// la respuesta de `POST R/animals/` o del acuse de un alta rechazada.
///
/// Cada incidencia se asigna a su dato solo si el formulario lo dibuja con
/// las opciones de [draft]; el resto queda como mensaje general, sin perder
/// el texto. Sin incidencias se usa [message].
AnimalRegistrationRejected animalRejectedFrom({
  required String message,
  required List<ApiErrorDetail> details,
  required AnimalRegistrationDraft draft,
  String? supportReference,
}) {
  final byField = <AnimalFormField, List<String>>{};
  final general = <String>[];
  for (final detail in details) {
    final field = formFieldForPath(detail.field, draft);
    final target = field == null
        ? general
        : byField.putIfAbsent(field, () => <String>[]);
    if (!target.contains(detail.message)) target.add(detail.message);
  }
  if (byField.isEmpty && general.isEmpty) general.add(message);
  return AnimalRegistrationRejected(
    fieldMessages: Map.unmodifiable({
      for (final MapEntry(:key, :value) in byField.entries)
        key: value.join('\n'),
    }),
    generalMessages: List.unmodifiable(general),
    supportReference: supportReference,
  );
}

/// `409 IDEMPOTENCY_CONFLICT`, o un acuse en conflicto: el servidor conserva
/// su primer resultado para esta operación. En la respuesta de un envío, el
/// identificador ya se usó con otro contenido. No afirma si el animal
/// existe.
final class AnimalRegistrationConflict extends AnimalRegistrationResult {
  const AnimalRegistrationConflict({
    required this.message,
    this.supportReference,
  });

  final UserMessage message;
  final String? supportReference;
}

/// Qué dice un fallo de alta sobre la solicitud que lo produjo.
///
/// Solo describe esta respuesta. Si el alta ya había tenido antes un
/// resultado desconocido, ninguna de estas respuestas dice qué pasó con aquel
/// envío: eso lo decide `PendingAnimalRegistrations`.
enum AnimalRegistrationFailureKind {
  /// No se sabe si el servidor alcanzó a registrar el animal: transporte,
  /// tiempo agotado, 5xx o respuesta fuera de contrato. Reintentar con el
  /// mismo `operation_id` y contenido es seguro.
  outcomeUnknown,

  /// `401` o `429`: el servidor no procesó la solicitud. Se reintenta la
  /// misma más tarde o tras recuperar el acceso, sin borrar la captura
  /// (`CONTRATOS_API.md`, ADR-002 y ADR-005).
  notProcessed,

  /// Otro 4xx normalizado (403, 404, 409 de estado o versión, 413, 415…):
  /// el servidor rechazó esta solicitud sin aplicarla.
  ///
  /// También es el rechazo o conflicto que consta en el acuse de la
  /// operación; ese sí habla del alta completa y la termina siempre.
  knownRejection,

  /// No se pudo consultar el acuse del alta en duda (sin conexión, tiempo
  /// agotado, 401, 429, 5xx o respuesta fuera de contrato). No se reenvió
  /// nada: el alta se conserva en duda y se espera (ADR-005, «Reintentos»).
  resultUnavailable,
}

/// No se pudo registrar y no fue por los datos capturados.
final class AnimalRegistrationFailed extends AnimalRegistrationResult {
  const AnimalRegistrationFailed({
    required this.message,
    required this.kind,
    this.supportReference,
  });

  final UserMessage message;

  /// Qué dice esta respuesta sobre la solicitud.
  final AnimalRegistrationFailureKind kind;
  final String? supportReference;

  /// `true` cuando no se sabe si el servidor alcanzó a registrar el animal.
  bool get outcomeUnknown =>
      kind == AnimalRegistrationFailureKind.outcomeUnknown;
}

/// Mensaje del campo folio ante `409 ANIMAL_FOLIO_CONFLICT` (A-04).
const String folioTakenMessage =
    'Ese folio ya está ocupado en este rancho. Elige otro.';

/// Expone el [AnimalService] disponible. [service] es `null` cuando la
/// aplicación no tiene servidor configurado.
class AnimalServiceScope extends InheritedWidget {
  const AnimalServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final AnimalService? service;

  static AnimalService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AnimalServiceScope>()?.service;

  @override
  bool updateShouldNotify(AnimalServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}
