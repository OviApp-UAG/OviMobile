/// Puerto de la captura de sanidad (MOB-025). La interfaz depende de este
/// contrato, no de cómo se cumple.
///
/// Implementación: `ApiHealthService` (`api_health_service.dart`), que habla
/// con OviAPI según `CONTRATOS_API.md` 1.6.7 (`GET health-products/`,
/// `POST A/treatments/`, `POST R/treatment-batches/`), 1.6.4
/// (`GET R/members/`) y 1.6.13 (`GET sync/operations/{operation_id}/`).
///
/// Las pruebas usan dobles propios (`test/support/health_fakes.dart`).
library;

import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'health_models.dart';

/// Tamaño de página de las listas que pide este módulo (máximo de ADR-003).
const int healthPageSize = 100;

/// Captura de sanidad en nombre de la cuenta en sesión. Nunca lanza por
/// fallos de comunicación ni reintenta por su cuenta.
abstract interface class HealthService {
  /// Cartilla sanitaria visible con `health.read` (`GET A/treatments/`).
  Future<HealthTreatmentsResult> listTreatments({
    required String ranchId,
    required String animalId,
  });

  /// Productos activos del catálogo (`GET health-products/`). Con [name]
  /// filtra por nombre en el servidor.
  Future<HealthProductsResult> listProducts({String? name});

  /// Otras personas con vínculo activo en [ranchId] que pueden figurar como
  /// responsables de la aplicación (`GET R/members/`). No incluye a
  /// [accountId], que siempre puede indicarse a sí misma.
  Future<ApplicatorsResult> loadApplicators({
    required String ranchId,
    required String accountId,
  });

  /// Envía [capture] con [operationId] (`POST A/treatments/` o
  /// `POST R/treatment-batches/`). Un reintento usa el mismo identificador
  /// y la misma captura; lo garantiza `PendingHealthCaptures`.
  Future<HealthSubmitResult> submit({
    required String operationId,
    required HealthCapture capture,
  });

  /// Consulta el acuse de la captura [operationId]
  /// (`GET sync/operations/{operation_id}/`, ADR-005). Una captura en duda
  /// nunca se reenvía sin consultarlo antes.
  Future<ReceiptLookupResult> lookupCapture(String operationId);
}

/// Resultado de consultar aplicaciones registradas del animal.
sealed class HealthTreatmentsResult {
  const HealthTreatmentsResult();
}

final class HealthTreatmentsLoaded extends HealthTreatmentsResult {
  const HealthTreatmentsLoaded(this.records);

  final List<HealthTreatmentRecord> records;
}

final class HealthTreatmentsWithheld extends HealthTreatmentsResult {
  const HealthTreatmentsWithheld({this.supportReference});

  final String? supportReference;
}

final class HealthTreatmentsFailed extends HealthTreatmentsResult {
  const HealthTreatmentsFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Resultado de pedir el catálogo de productos.
sealed class HealthProductsResult {
  const HealthProductsResult();
}

final class HealthProductsLoaded extends HealthProductsResult {
  const HealthProductsLoaded({required this.products, required this.hasMore});

  /// Una entrada por producto, con su versión más reciente de la página.
  final List<HealthProductOption> products;

  /// `true` si el servidor tiene más productos que los de esta página: hay
  /// que buscar por nombre para verlos.
  final bool hasMore;
}

/// El servidor no entrega el catálogo a esta cuenta (403). Reintentar no lo
/// cambia.
final class HealthProductsWithheld extends HealthProductsResult {
  const HealthProductsWithheld({this.supportReference});

  final String? supportReference;
}

final class HealthProductsFailed extends HealthProductsResult {
  const HealthProductsFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Resultado de pedir las personas del rancho.
sealed class ApplicatorsResult {
  const ApplicatorsResult();
}

final class ApplicatorsLoaded extends ApplicatorsResult {
  const ApplicatorsLoaded({required this.people, this.unnamed = 0});

  /// Otras personas con vínculo activo que el servidor entregó con nombre.
  final List<Applicator> people;

  /// Personas que el servidor entregó sin nombre: no se ofrecen, porque no
  /// se podrían distinguir.
  final int unnamed;
}

/// El servidor no entrega las personas del rancho a esta cuenta (403 o
/// 404). Reintentar no lo cambia.
final class ApplicatorsWithheld extends ApplicatorsResult {
  const ApplicatorsWithheld({this.supportReference});

  final String? supportReference;
}

final class ApplicatorsFailed extends ApplicatorsResult {
  const ApplicatorsFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Resultado de enviar una captura o de aplicar su acuse.
sealed class HealthSubmitResult {
  const HealthSubmitResult();
}

/// `201`, o acuse `CONFIRMED`/`EVIDENCE_PENDING`: el servidor registró la
/// captura. No dice que esté validada por un profesional.
final class HealthCaptureAccepted extends HealthSubmitResult {
  const HealthCaptureAccepted({
    this.membersDiffer = false,
    this.supportReference,
  });

  /// `true` si el servidor respondió con animales distintos de los
  /// confirmados. La captura existe; hay que revisarla.
  final bool membersDiffer;
  final String? supportReference;
}

/// `202`, o acuse `UNDER_REVIEW`: quedó en revisión; todavía no se aplicó.
final class HealthCaptureUnderReview extends HealthSubmitResult {
  const HealthCaptureUnderReview({this.supportReference});

  final String? supportReference;
}

/// `400 VALIDATION_ERROR`, en la respuesta del envío o en el acuse. El
/// servidor no aplicó nada: en un lote, a ningún animal.
final class HealthCaptureRejected extends HealthSubmitResult {
  const HealthCaptureRejected({
    required this.fieldMessages,
    this.generalMessages = const [],
    this.supportReference,
  });

  final Map<HealthField, String> fieldMessages;
  final List<String> generalMessages;
  final String? supportReference;
}

/// `409 IDEMPOTENCY_CONFLICT`, o un acuse en conflicto: el servidor conserva
/// su primer resultado para esta operación. No afirma si se aplicó.
final class HealthCaptureConflict extends HealthSubmitResult {
  const HealthCaptureConflict({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Qué dice un fallo sobre la solicitud que lo produjo. Si la captura ya
/// tuvo antes un resultado desconocido, ninguna de estas respuestas dice
/// qué pasó con aquel envío: lo decide `PendingHealthCaptures`.
enum HealthFailureKind {
  /// Sin conexión, tiempo agotado, 5xx o respuesta fuera de contrato: no se
  /// sabe si el servidor alcanzó a registrar la captura.
  outcomeUnknown,

  /// `401` o `429`: el servidor no procesó la solicitud.
  notProcessed,

  /// Otro 4xx (403, 404, 409 de estado…): el servidor rechazó esta
  /// solicitud sin aplicarla. También el rechazo que consta en un acuse.
  knownRejection,

  /// No se pudo consultar el acuse: no se reenvió nada.
  resultUnavailable,
}

/// No se pudo registrar y no fue por un dato capturado.
final class HealthCaptureFailed extends HealthSubmitResult {
  const HealthCaptureFailed({
    required this.message,
    required this.kind,
    this.supportReference,
  });

  final UserMessage message;
  final HealthFailureKind kind;
  final String? supportReference;

  bool get outcomeUnknown => kind == HealthFailureKind.outcomeUnknown;
}

/// Mensaje de `409 STATE_CONFLICT`: el servidor no dice qué animal lo causa.
const UserMessage healthStateConflictMessage = UserMessage(
  title:
      'El servidor no admite esta aplicación para alguno de los animales en '
      'esa fecha.',
  action:
      'No se registró nada. Revisa la fecha y que los animales sigan en el '
      'inventario; en un lote puedes excluir al que no corresponde.',
);

/// Mensaje de `403` al capturar: falta la concesión o, si se registró un
/// periodo de retiro, la validación profesional.
const UserMessage healthDeniedMessage = UserMessage(
  title: 'El servidor no permitió registrar esta aplicación con tu cuenta.',
  action:
      'No se registró nada. Si capturaste un periodo de retiro, recuerda '
      'que lo registra el veterinario; si no, pide al dueño del rancho que '
      'revise tus permisos.',
);

/// Arma el rechazo de validación de un error de ADR-002, venga de la
/// respuesta del envío o del acuse de una captura rechazada. Cada
/// incidencia va a su dato; el resto queda como mensaje general, sin perder
/// el texto.
HealthCaptureRejected healthRejectedFrom({
  required String message,
  required List<ApiErrorDetail> details,
  String? supportReference,
}) {
  final byField = <HealthField, List<String>>{};
  final general = <String>[];
  for (final detail in details) {
    final field = healthFieldForPath(detail.field);
    final target = field == null
        ? general
        : byField.putIfAbsent(field, () => <String>[]);
    if (!target.contains(detail.message)) target.add(detail.message);
  }
  if (byField.isEmpty && general.isEmpty) general.add(message);
  return HealthCaptureRejected(
    fieldMessages: Map.unmodifiable({
      for (final MapEntry(:key, :value) in byField.entries)
        key: value.join('\n'),
    }),
    generalMessages: List.unmodifiable(general),
    supportReference: supportReference,
  );
}

/// Expone el [HealthService] disponible. [service] es `null` cuando la
/// aplicación no tiene servidor configurado.
class HealthServiceScope extends InheritedWidget {
  const HealthServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final HealthService? service;

  static HealthService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HealthServiceScope>()?.service;

  @override
  bool updateShouldNotify(HealthServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}
