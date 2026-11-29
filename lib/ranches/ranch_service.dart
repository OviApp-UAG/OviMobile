/// Puerto para crear ranchos. La interfaz depende de este contrato, no de
/// cómo se cumple.
///
/// Implementación: `ApiRanchService` (`api_ranch_service.dart`), que habla
/// con OviAPI según `POST ranches/` de `CONTRATOS_API.md`. Las pruebas usan
/// dobles propios.
library;

import '../api/api_result.dart';
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import 'ranch_models.dart';

/// Crea ranchos independientes en nombre de la cuenta en sesión.
abstract interface class RanchService {
  /// Crea un rancho con los datos de [draft], que ya pasó
  /// [RanchDraft.validate].
  ///
  /// [operationId] identifica la intención. Un reintento del mismo borrador
  /// (por ejemplo, tras perder la conexión sin saber si se guardó) debe
  /// usar el mismo identificador y el mismo contenido para que el servidor
  /// no cree dos ranchos; quien lo garantiza es `PendingRanchCreations`.
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [RanchCreationFailed].
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  });

  /// Consulta el acuse del alta [operationId]
  /// (`GET sync/operations/{operation_id}/`, ADR-005).
  ///
  /// Un alta en duda nunca se reenvía sin consultar antes su acuse: si
  /// existe se aplica su estado; solo si el servidor confirma que no existe
  /// se reenvía la misma operación; si la consulta falla, el alta se
  /// conserva y se espera. Quien lo garantiza es `PendingRanchCreations`.
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [ReceiptLookupFailed].
  Future<ReceiptLookupResult> lookupCreation(String operationId);
}

/// Resultado de intentar crear un rancho.
sealed class RanchCreationResult {
  const RanchCreationResult();
}

/// El rancho quedó creado. El servidor asigna a quien lo creó como dueño
/// oficial; no se exige afiliación a una asociación.
final class RanchCreated extends RanchCreationResult {
  const RanchCreated({required this.ranch, this.possibleCoincidence = false});

  final RanchRecord ranch;

  /// El servidor advirtió que la UPP o el nombre y la ubicación coinciden
  /// con otro rancho (REGLAS_DE_NEGOCIO 2.4).
  ///
  /// Es deliberadamente un booleano: la advertencia no puede traer datos
  /// del otro rancho ni de terceros, y los ranchos nunca se fusionan.
  ///
  /// `CONTRATOS_API.md` todavía no define cómo viaja esta advertencia en la
  /// respuesta de `POST ranches/`; hasta que lo haga, la implementación
  /// contra OviAPI siempre entrega `false`.
  final bool possibleCoincidence;
}

/// El servidor rechazó los datos (`400 VALIDATION_ERROR`).
final class RanchRejected extends RanchCreationResult {
  const RanchRejected({
    required this.fieldMessages,
    this.generalMessages = const [],
  });

  /// Explicación del servidor por campo, lista para mostrarse junto a él.
  final Map<RanchField, String> fieldMessages;

  /// Explicaciones que no corresponden a un campo del formulario.
  final List<String> generalMessages;
}

/// Arma el rechazo de validación a partir de un error de ADR-002, venga de
/// la respuesta de `POST ranches/` o del acuse de un alta rechazada.
///
/// Cada incidencia se muestra junto a su campo; las que no corresponden a
/// un campo del formulario quedan como generales. Sin incidencias se usa
/// [message].
RanchRejected ranchRejectedFrom({
  required String message,
  required List<ApiErrorDetail> details,
}) {
  final byField = <RanchField, List<String>>{};
  final general = <String>[];
  for (final detail in details) {
    final field = RanchField.fromWireName(detail.field);
    final target = field == null
        ? general
        : byField.putIfAbsent(field, () => <String>[]);
    if (!target.contains(detail.message)) {
      target.add(detail.message);
    }
  }
  if (byField.isEmpty && general.isEmpty) {
    general.add(message);
  }
  return RanchRejected(
    fieldMessages: Map.unmodifiable({
      for (final MapEntry(:key, :value) in byField.entries)
        key: value.join('\n'),
    }),
    generalMessages: List.unmodifiable(general),
  );
}

/// El servidor ya había recibido este `operation_id` con otro contenido
/// (`409 IDEMPOTENCY_CONFLICT`, ADR-005).
///
/// El primer envío conserva su resultado, que pudo ser un rancho creado. No
/// es un rechazo conocido: no afirma si el rancho existe ni que «no se
/// creó».
final class RanchCreationConflict extends RanchCreationResult {
  const RanchCreationConflict({required this.message, this.supportReference});

  /// Mensaje del catálogo para `IDEMPOTENCY_CONFLICT`.
  final UserMessage message;

  /// Identificador de la solicitud para soporte, si lo hay.
  final String? supportReference;
}

/// El acuse del alta trae un resultado final que no es un rancho que esta
/// cuenta pueda usar ni un rechazo de los datos: quedó en conflicto, o se
/// aplicó pero el acuse ya no entrega el rancho (canal restringido de
/// ADR-005).
///
/// El alta termina y no se reenvía. La interfaz muestra [message] tal cual,
/// sin afirmar que el rancho «no se creó».
final class RanchCreationSettledByReceipt extends RanchCreationResult {
  const RanchCreationSettledByReceipt({
    required this.message,
    this.supportReference,
  });

  final UserMessage message;

  /// Identificador de la solicitud para soporte, si lo hay.
  final String? supportReference;
}

/// Qué dice un [RanchCreationFailed] sobre el envío que lo recibió.
///
/// Describe solo esa respuesta. Si el alta ya había tenido antes un
/// resultado desconocido, quien decide si se retira es
/// `PendingRanchCreations`, que también toma en cuenta ese historial.
enum RanchCreationFailureKind {
  /// No se sabe si el servidor alcanzó a crear el rancho: sin conexión a
  /// media solicitud, tiempo agotado, 5xx o respuesta fuera de contrato. El
  /// alta queda «en duda» y solo se reintenta con el mismo `operation_id` y
  /// el mismo contenido. La interfaz nunca afirma que «no se creó».
  outcomeUnknown,

  /// El servidor no procesó la solicitud y hay que repetir la misma más
  /// tarde: `401` (acceso vencido; ADR-002 pide «solicitar acceso sin borrar
  /// capturas pendientes») o `429` (límite de solicitudes). El alta se
  /// conserva con el mismo identificador y contenido.
  retryLater,

  /// Otro 4xx (403, 404, 409 de estado o versión, 413, 415…): rechazo
  /// conocido de este envío, que no aplicó el cambio. Sobre un alta que
  /// nunca estuvo en duda, termina; sobre una que sí, no dice qué pasó con
  /// el primer envío y el alta se conserva en duda.
  ///
  /// También es el rechazo que consta en el acuse de la operación
  /// (`REJECTED`); ese sí habla del alta completa y la termina siempre.
  knownRejection,

  /// No se pudo consultar el acuse del alta en duda (sin conexión, tiempo
  /// agotado, 401, 429, 5xx o respuesta fuera de contrato). No se reenvió
  /// nada: el alta se conserva en duda y se espera (ADR-005, «Reintentos»).
  resultUnavailable,

  /// El acuse existe y dice que el alta sigue en revisión (`UNDER_REVIEW`):
  /// el servidor ya la tiene y no se reenvía. Se conserva hasta que una
  /// consulta posterior traiga el resultado.
  underReview,

  /// La consulta automática al volver no encontró un rancho creado: el
  /// servidor no tiene acuse, o tiene uno que no es una confirmación. No se
  /// envió nada; el alta sigue en duda hasta que la persona la retome.
  notResolved,

  /// El alta no pudo guardarse en el teléfono antes de enviarla, así que no
  /// se envió nada. Sin ese registro, una respuesta perdida seguida de un
  /// cierre de la aplicación permitiría capturar el rancho dos veces.
  notSent,
}

/// No se pudo crear y no fue por los datos capturados.
final class RanchCreationFailed extends RanchCreationResult {
  const RanchCreationFailed({
    required this.message,
    required this.kind,
    this.supportReference,
  });

  /// Qué ocurrió y qué hacer, en lenguaje llano.
  final UserMessage message;

  /// Qué dice esta respuesta sobre el envío (ver [RanchCreationFailureKind]).
  final RanchCreationFailureKind kind;

  /// `true` cuando no se sabe si el servidor alcanzó a crear el rancho con
  /// este envío ([RanchCreationFailureKind.outcomeUnknown]).
  bool get outcomeUnknown => kind == RanchCreationFailureKind.outcomeUnknown;

  /// Identificador de la solicitud para soporte, si lo hay.
  final String? supportReference;
}
