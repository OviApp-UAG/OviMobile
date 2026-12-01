/// Puerto de la afiliación institucional de un rancho. La interfaz depende
/// de este contrato, no de cómo se cumple.
///
/// Implementación: `ApiAffiliationService` (`api_affiliation_service.dart`),
/// que habla con OviAPI según `CONTRATOS_API.md` 1.6.4. Las pruebas usan
/// dobles propios.
library;

import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import 'affiliation_models.dart';

/// Consulta y solicita la afiliación de un rancho en nombre de la cuenta en
/// sesión. Todo es en línea: la afiliación no entra en la cola offline
/// (`CONTRATOS_API.md` 1.6.13).
abstract interface class AffiliationService {
  /// Consulta una página del historial de afiliaciones de [ranchId]
  /// (`GET R/affiliations/`).
  Future<AffiliationListResult> listAffiliations(
    String ranchId, {
    int page = 1,
    int pageSize = 25,
  });

  /// Consulta una página del directorio institucional mínimo
  /// (`GET associations/`). [name], si se da, ya viene recortado y tiene de
  /// 2 a 120 caracteres.
  Future<AssociationListResult> listAssociations({
    String? name,
    int page = 1,
    int pageSize = 25,
  });

  /// Envía una sola vez la escritura [draft] del rancho [ranchId].
  ///
  /// [operationId] identifica la intención: un reintento usa el mismo
  /// identificador y el mismo contenido. Quien lo garantiza, y quien
  /// consulta el acuse antes de reenviar, es `PendingAffiliationWrites`.
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [AffiliationWriteFailed].
  Future<AffiliationWriteResult> send(
    String ranchId,
    AffiliationWriteDraft draft, {
    required String operationId,
  });

  /// Consulta el acuse de la operación [operationId]
  /// (`GET sync/operations/{operation_id}/`, ADR-005).
  ///
  /// Nunca lanza por fallos de comunicación: los informa como
  /// [ReceiptLookupFailed].
  Future<ReceiptLookupResult> lookupOperation(String operationId);
}

/// Por qué no se pudo leer una lista.
enum AffiliationReadProblem {
  /// El servidor negó la consulta a esta cuenta en este rancho (403).
  permissionDenied,

  /// Cualquier otro fallo: se puede intentar de nuevo.
  unavailable,
}

/// Resultado de consultar el historial de afiliaciones.
sealed class AffiliationListResult {
  const AffiliationListResult();
}

/// Página leída conforme al contrato.
final class AffiliationListLoaded extends AffiliationListResult {
  AffiliationListLoaded({
    required Iterable<AffiliationRecord> affiliations,
    required this.page,
    required this.hasNext,
  }) : affiliations = List.unmodifiable(affiliations);

  final List<AffiliationRecord> affiliations;
  final int page;

  /// Hay más afiliaciones en la página siguiente.
  final bool hasNext;
}

/// No se pudo obtener la página. Una consulta no cambia datos.
final class AffiliationListFailed extends AffiliationListResult {
  const AffiliationListFailed({
    required this.message,
    this.problem = AffiliationReadProblem.unavailable,
    this.supportReference,
  });

  final UserMessage message;
  final AffiliationReadProblem problem;
  final String? supportReference;
}

/// Resultado de consultar el directorio de asociaciones.
sealed class AssociationListResult {
  const AssociationListResult();
}

final class AssociationListLoaded extends AssociationListResult {
  AssociationListLoaded({
    required Iterable<AssociationSummary> associations,
    required this.page,
    required this.hasNext,
  }) : associations = List.unmodifiable(associations);

  final List<AssociationSummary> associations;
  final int page;
  final bool hasNext;
}

final class AssociationListFailed extends AssociationListResult {
  const AssociationListFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

/// Resultado de una escritura de afiliación.
sealed class AffiliationWriteResult {
  const AffiliationWriteResult();
}

/// Qué quedó registrado en el servidor.
enum AffiliationWriteOutcome {
  /// La solicitud de afiliación quedó registrada y espera a la asociación.
  requestRegistered,

  /// La solicitud de baja quedó registrada. La salida todavía no surte
  /// efecto: espera la confirmación de la asociación o el plazo.
  withdrawalRegistered,

  /// La baja ya surtió efecto: la afiliación terminó.
  withdrawalEffective,
}

/// El servidor registró la escritura.
final class AffiliationWriteDone extends AffiliationWriteResult {
  const AffiliationWriteDone({required this.outcome, this.affiliation});

  final AffiliationWriteOutcome outcome;

  /// Afiliación tras la escritura, si la respuesta la trae. La pantalla
  /// vuelve a consultar el historial en cualquier caso.
  final AffiliationRecord? affiliation;
}

/// El servidor rechazó los datos (`400 VALIDATION_ERROR`).
final class AffiliationWriteRejected extends AffiliationWriteResult {
  const AffiliationWriteRejected({
    required this.fieldMessages,
    this.generalMessages = const [],
  });

  /// Explicación del servidor por campo, lista para mostrarse junto a él.
  final Map<AffiliationField, String> fieldMessages;

  /// Explicaciones que no corresponden a un campo del formulario.
  final List<String> generalMessages;

  /// Todas las explicaciones, para mostrarlas juntas fuera del formulario.
  String get summary => [...fieldMessages.values, ...generalMessages].join(' ');
}

/// Arma el rechazo de validación a partir de un error de ADR-002, venga de
/// la respuesta del envío o del acuse de una operación rechazada.
AffiliationWriteRejected affiliationRejectedFrom({
  required String message,
  required Iterable<({String? field, String message})> details,
}) {
  final byField = <AffiliationField, List<String>>{};
  final general = <String>[];
  for (final detail in details) {
    final field = AffiliationField.fromWireName(detail.field);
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
  return AffiliationWriteRejected(
    fieldMessages: Map.unmodifiable({
      for (final MapEntry(:key, :value) in byField.entries)
        key: value.join('\n'),
    }),
    generalMessages: List.unmodifiable(general),
  );
}

/// Qué conflicto informó el servidor (409).
enum AffiliationConflictKind {
  /// `STATE_CONFLICT`: el estado del rancho o de la afiliación ya no admite
  /// la acción (por ejemplo, ya hay una afiliación vigente, ya hay una
  /// solicitud pendiente con esa asociación u otro dueño ya pidió la baja).
  state,

  /// `VERSION_CONFLICT`: la afiliación cambió desde que se consultó.
  version,

  /// `IDEMPOTENCY_CONFLICT`: el identificador ya se había usado con otro
  /// contenido. El primer envío conserva su resultado.
  idempotency,
}

/// El servidor no aplicó la escritura por un conflicto.
final class AffiliationWriteConflict extends AffiliationWriteResult {
  const AffiliationWriteConflict({
    required this.kind,
    required this.message,
    this.durable = false,
    this.supportReference,
  });

  final AffiliationConflictKind kind;
  final UserMessage message;

  /// `true` cuando el conflicto consta en el acuse de esta operación
  /// (`meta.receipt` o la consulta del acuse): es su resultado registrado y
  /// repetirla daría lo mismo. `false` cuando solo se sabe que este envío no
  /// se aplicó.
  final bool durable;

  final String? supportReference;
}

/// Qué dice un [AffiliationWriteFailed] sobre el envío que lo recibió.
enum AffiliationFailureKind {
  /// No se sabe si el servidor alcanzó a registrar la escritura: sin
  /// conexión a media solicitud, tiempo agotado, 5xx o respuesta fuera de
  /// contrato. Queda «en duda» y solo se retoma consultando su acuse.
  outcomeUnknown,

  /// El servidor no procesó la solicitud (401 o 429): se repite la misma
  /// más tarde, con el mismo identificador y contenido.
  retryLater,

  /// Otro 4xx (403, 404…): rechazo conocido de este envío.
  knownRejection,

  /// No se pudo consultar el acuse de una escritura en duda. No se reenvió
  /// nada: se conserva y se espera (ADR-005, «Reintentos»).
  resultUnavailable,

  /// La consulta automática al volver no encontró un resultado que aplicar.
  /// No se envió nada; la escritura sigue en duda.
  notResolved,

  /// No pudo guardarse en el teléfono antes de enviarla, así que no se
  /// envió nada.
  notSent,
}

/// La escritura no se registró y no fue por los datos capturados.
final class AffiliationWriteFailed extends AffiliationWriteResult {
  const AffiliationWriteFailed({
    required this.message,
    required this.kind,
    this.supportReference,
  });

  /// Qué ocurrió y qué hacer, en lenguaje llano.
  final UserMessage message;
  final AffiliationFailureKind kind;
  final String? supportReference;
}

/// Mensaje de un conflicto de estado según lo que se intentaba.
UserMessage stateConflictMessage(AffiliationWriteDraft draft) =>
    switch (draft) {
      AffiliationRequestDraft() => const UserMessage(
        title: 'El servidor no registró la solicitud de afiliación.',
        action:
            'El rancho ya tiene una afiliación vigente o una solicitud '
            'pendiente con esa asociación, o la asociación no está '
            'recibiendo solicitudes. Revisa el estado actual abajo.',
      ),
      WithdrawalDraft() => const UserMessage(
        title: 'El servidor no registró la solicitud de baja.',
        action:
            'La afiliación ya no está activa: puede que otro dueño ya haya '
            'pedido la baja o que la afiliación haya terminado. Revisa el '
            'estado actual abajo.',
      ),
    };

/// Mensaje de un conflicto de versión.
const UserMessage versionConflictMessage = UserMessage(
  title: 'La afiliación cambió desde que la consultaste.',
  action:
      'No se registró nada. Revisa el estado actual abajo y, si todavía '
      'corresponde, vuelve a intentarlo.',
);

/// Mensaje para un conflicto de [kind] al intentar [draft].
UserMessage conflictMessage(
  AffiliationConflictKind kind,
  AffiliationWriteDraft draft,
) => switch (kind) {
  AffiliationConflictKind.state => stateConflictMessage(draft),
  AffiliationConflictKind.version => versionConflictMessage,
  AffiliationConflictKind.idempotency => describeErrorCode(
    'IDEMPOTENCY_CONFLICT',
  ),
};
