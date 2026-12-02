/// Consulta y escrituras de transferencias entre ranchos (MOB-037,
/// DOC-002 1.6.9).
///
/// Las rutas existen en el contrato, pero no en OviAPI todavía (API-047 y
/// la preparación de borradores no están en ninguna rama). Las pruebas usan un doble; la
/// implementación contra el servidor es `ApiTransferService`.
library;

import 'package:material_ui/material_ui.dart';

import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import 'pending_transfer_writes.dart';
import 'transfer_models.dart';

/// Tamaño de página de la lista (ADR-003).
const int transferPageSize = 25;

/// Consulta y escribe transferencias del rancho [ranchId] en nombre de la
/// cuenta en sesión. Nunca lanza por fallos de comunicación ni reintenta
/// por su cuenta: la consulta del acuse y el reenvío con el mismo
/// `operation_id` los decide `PendingTransferWrites`.
abstract interface class TransferService {
  /// Transferencias en las que participa [ranchId] (`GET R/transfers/`),
  /// por lado.
  Future<TransferListResult> listTransfers({
    required String ranchId,
    required TransferDirection direction,
    int page = 1,
  });

  /// Detalle de una transferencia (`GET R/transfers/{id}/`): Movimiento,
  /// propuesta y advertencias, solo lo que la parte puede ver.
  Future<TransferDetailResult> fetchTransfer({
    required String ranchId,
    required String transferId,
  });

  /// Envía [write] una sola vez con [operationId]. [supersedesOperationId]
  /// enlaza la operación que terminó en conflicto o rechazo y que esta
  /// corrige (ADR-005, «Cola local»; `supersedes_operation_id?`, 1.6.2.B).
  Future<TransferWriteResult> send(
    String ranchId,
    TransferWrite write, {
    required String operationId,
    String? supersedesOperationId,
  });

  /// Acuse de [operationId] (`GET sync/operations/{id}/`, ADR-005).
  Future<ReceiptLookupResult> lookupOperation(String operationId);
}

// ------------------------------------------------------------- lecturas

sealed class TransferListResult {
  const TransferListResult();
}

final class TransferListLoaded extends TransferListResult {
  const TransferListLoaded({required this.transfers, required this.hasNext});

  final List<TransferRecord> transfers;
  final bool hasNext;
}

final class TransferListFailed extends TransferListResult {
  const TransferListFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

sealed class TransferDetailResult {
  const TransferDetailResult();
}

final class TransferDetailLoaded extends TransferDetailResult {
  const TransferDetailLoaded(this.transfer);

  final TransferRecord transfer;
}

final class TransferDetailFailed extends TransferDetailResult {
  const TransferDetailFailed({required this.message, this.supportReference});

  final UserMessage message;
  final String? supportReference;
}

// ------------------------------------------------------------ escrituras

sealed class TransferWriteResult {
  const TransferWriteResult();
}

/// El servidor registró la escritura. [transfer] es la transferencia
/// devuelta, si la respuesta la trae (una consulta de acuse no la trae).
final class TransferWriteDone extends TransferWriteResult {
  const TransferWriteDone({this.transfer, this.transferId});

  final TransferRecord? transfer;

  /// Identificador de la transferencia según la respuesta o el acuse.
  final String? transferId;
}

/// Datos que el servidor no admitió (400 `VALIDATION_ERROR`). La escritura
/// terminó; corregir es una operación nueva.
final class TransferWriteRejected extends TransferWriteResult {
  const TransferWriteRejected({
    required this.message,
    required this.details,
    this.supportReference,
  });

  final UserMessage message;
  final List<({String? field, String message})> details;
  final String? supportReference;
}

enum TransferConflictKind {
  /// 409 `ANIMAL_FOLIO_CONFLICT`: un folio de destino ya está ocupado.
  folio,

  /// 409 `VERSION_CONFLICT`: la transferencia o un animal cambió.
  version,

  /// 409 `STATE_CONFLICT`: el estado ya no admite la acción.
  state,

  /// 409 `IDEMPOTENCY_CONFLICT`: el identificador ya se usó con otro
  /// contenido.
  idempotency,
}

/// Conflicto: no se aplicó. Se muestra y no se repite automáticamente.
final class TransferWriteConflict extends TransferWriteResult {
  const TransferWriteConflict({
    required this.kind,
    required this.message,
    this.folioAnimalIndexes = const {},
    this.durable = false,
    this.supportReference,
  });

  final TransferConflictKind kind;
  final UserMessage message;

  /// Posiciones de `folios_destino` que el servidor marcó como ocupadas.
  final Set<int> folioAnimalIndexes;

  /// El conflicto trae el acuse de esta misma operación: es su resultado
  /// registrado.
  final bool durable;
  final String? supportReference;
}

enum TransferFailureKind {
  /// Respuesta perdida, tiempo agotado, 5xx o fuera de contrato: no se sabe
  /// si el servidor la aplicó.
  outcomeUnknown,

  /// 401 o 429: el servidor dijo que no la procesó; se reintenta igual.
  retryLater,

  /// Otro 4xx: el servidor no la aplicó.
  knownRejection,

  /// No salió del teléfono.
  notSent,

  /// La consulta del acuse falló: se conserva y se espera.
  resultUnavailable,
}

final class TransferWriteFailed extends TransferWriteResult {
  const TransferWriteFailed({
    required this.message,
    required this.kind,
    this.supportReference,
  });

  final UserMessage message;
  final TransferFailureKind kind;
  final String? supportReference;
}

// ---------------------------------------------------------------- ámbito

/// Servicio de transferencias y escrituras sin resultado, para las
/// pantallas. Sin servicio (sin API configurada), la entrada no aparece.
class TransferScope extends InheritedWidget {
  const TransferScope({
    super.key,
    required this.service,
    required this.writes,
    required super.child,
  });

  final TransferService? service;
  final PendingTransferWrites writes;

  static TransferScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TransferScope>();

  @override
  bool updateShouldNotify(TransferScope oldWidget) =>
      service != oldWidget.service || writes != oldWidget.writes;
}
