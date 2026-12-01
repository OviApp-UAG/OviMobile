/// Lo que la sincronización muestra de la cola (reglas 4.4 y ADR-005).
///
/// Dos familias de estados que no deben confundirse:
///
/// - **Estados del acuse** (los decide el servidor y se guardan con él):
///   `CONFIRMED`, `EVIDENCE_PENDING`, `UNDER_REVIEW`, `CONFLICT` y
///   `REJECTED`.
/// - **Estados locales** (los decide el teléfono): «En dispositivo» y
///   «Enviando». «Enviando» solo existe mientras hay una solicitud en curso;
///   no se guarda.
///
/// [SyncRecordStatus] reúne los siete estados visibles por registro de 4.4.
/// [SyncHold] no es un estado más: explica por qué un registro «En
/// dispositivo» todavía no sale.
library;

import '../api/user_messages.dart';
import 'sync_queue_port.dart';

/// Código con el que el servidor responde cuando ya tenía la misma identidad
/// de operación con otro contenido (ADR-005). El contenido local nunca
/// cambia, así que no debería ocurrir; si ocurre, no se reenvía ni se adopta
/// el acuse del otro contenido: se conserva y se revisa (ADR-002).
const String syncIdempotencyConflictCode = 'IDEMPOTENCY_CONFLICT';

/// Estado visible de un registro (4.4).
enum SyncRecordStatus {
  /// Guardado en el teléfono, sin acuse del servidor.
  onDevice,

  /// Hay una solicitud de entrega en curso para este registro.
  sending,

  /// Acuse `CONFIRMED`.
  confirmed,

  /// Acuse `EVIDENCE_PENDING`.
  evidencePending,

  /// Acuse `UNDER_REVIEW`.
  underReview,

  /// Acuse `CONFLICT`.
  conflict,

  /// Acuse `REJECTED`.
  rejected,
}

/// Por qué un registro «En dispositivo» no se está enviando.
enum SyncHold {
  /// Nada lo detiene: sale en la siguiente sincronización.
  none,

  /// Ya se envió y no hay acuse guardado. Antes de reenviarlo se consulta
  /// su acuse.
  awaitingResult,

  /// El servidor respondió un error sin acuse. No se reintenta en
  /// automático.
  refused,

  /// Depende de otro registro que todavía no tiene resultado.
  waitingAntecedent,

  /// Depende de otro registro que el servidor no aplicó.
  antecedentNotApplied,

  /// A la captura guardada le falta un dato obligatorio del envío.
  incomplete,
}

/// Un registro de la cola tal como se muestra.
///
/// No incluye el contenido de la captura: solo qué es, de cuándo y en qué
/// quedó.
final class SyncRecord {
  const SyncRecord({
    required this.operationId,
    required this.kind,
    required this.status,
    this.effectiveDate,
    this.capturedAt,
    this.hold = SyncHold.none,
    this.attempts = 0,
    this.errorCode,
    this.serverMessage,
  });

  /// Identidad estable de la operación. No se muestra en pantalla.
  final String operationId;

  /// Tipo de captura del contrato, por ejemplo `WEIGHT_CREATE`.
  final String kind;
  final SyncRecordStatus status;

  /// Fecha efectiva declarada (AAAA-MM-DD).
  final String? effectiveDate;
  final DateTime? capturedAt;
  final SyncHold hold;

  /// Envíos realizados sin acuse guardado.
  final int attempts;

  /// Código del error que el servidor conservó en el acuse (rechazo o
  /// conflicto) o con el que respondió sin acuse ([SyncHold.refused]).
  final String? errorCode;

  /// Explicación segura del servidor para ese error. Solo informativa.
  final String? serverMessage;

  /// Indica si «Reintentar» aplica a este registro. Un rechazo o un
  /// conflicto no se reintentan: se corrigen con una operación nueva. Un
  /// conflicto de idempotencia tampoco: lo revisa soporte.
  bool get canRetry =>
      status == SyncRecordStatus.onDevice &&
      (hold == SyncHold.awaitingResult ||
          (hold == SyncHold.refused &&
              errorCode != syncIdempotencyConflictCode));

  SyncRecord copyWith({
    SyncRecordStatus? status,
    SyncHold? hold,
    int? attempts,
    String? errorCode,
    String? serverMessage,
    bool clearError = false,
  }) => SyncRecord(
    operationId: operationId,
    kind: kind,
    status: status ?? this.status,
    effectiveDate: effectiveDate,
    capturedAt: capturedAt,
    hold: hold ?? this.hold,
    attempts: attempts ?? this.attempts,
    errorCode: clearError ? null : errorCode ?? this.errorCode,
    serverMessage: clearError ? null : serverMessage ?? this.serverMessage,
  );
}

/// En qué está el motor.
enum SyncPhase {
  /// Sin acceso a la cola: sin sesión, sin rancho activo o app bloqueada.
  closed,

  /// Leyendo la cola del rancho activo.
  loading,

  /// Sin actividad.
  idle,

  /// Entregando o consultando acuses.
  running,

  /// Con un reintento automático programado.
  waiting,
}

/// Por qué la última sincronización no terminó.
enum SyncPause {
  none,

  /// Este acceso no incluye las capturas guardadas en el teléfono.
  queueNotVisible,

  /// La aplicación no tiene servidor configurado.
  notConfigured,

  /// Esta apertura del almacenamiento no puede guardar acuses.
  receiptsNotStorable,

  /// El acceso venció (401). Hay que iniciar sesión otra vez.
  accessRequired,

  /// Sin conexión, tiempo agotado, 429 o 5xx. Hay un reintento programado.
  unavailable,

  /// El servidor respondió que no admite la entrega (por ejemplo, 403).
  refusedByServer,

  /// La consulta de un acuse respondió algo que no se pudo interpretar.
  unexpected,

  /// No se pudo leer o guardar en el teléfono lo necesario para enviar.
  localStorage,
}

/// Estado publicado de la sincronización del rancho activo.
final class SyncSnapshot {
  SyncSnapshot({
    required this.phase,
    this.scope,
    this.pause = SyncPause.none,
    List<SyncRecord> records = const [],
    this.nextRetryAt,
    this.lastRunAt,
    this.failure,
    this.supportReference,
  }) : records = List.unmodifiable(records);

  /// Sin acceso: no se expone ningún registro.
  SyncSnapshot.closed() : this(phase: SyncPhase.closed);

  final SyncPhase phase;

  /// Cuenta y rancho de estos registros, o `null` sin acceso.
  final SyncScope? scope;
  final SyncPause pause;

  /// Registros sin confirmar del rancho, en orden de captura, seguidos de
  /// los que se confirmaron mientras la app ha estado abierta.
  final List<SyncRecord> records;

  /// Momento del reintento automático programado, si lo hay.
  final DateTime? nextRetryAt;

  /// Última vez que una sincronización terminó sin detenerse.
  final DateTime? lastRunAt;

  /// Qué ocurrió con el servidor en la última sincronización detenida.
  final UserMessage? failure;
  final String? supportReference;

  /// Cuántos registros hay en [status].
  int count(SyncRecordStatus status) =>
      records.where((record) => record.status == status).length;

  /// Registros que todavía no tienen acuse (en dispositivo o enviándose).
  int get withoutReceipt =>
      count(SyncRecordStatus.onDevice) + count(SyncRecordStatus.sending);

  /// Registros con acuse que todavía piden algo: evidencia, revisión,
  /// conflicto o rechazo.
  int get needingAttention =>
      count(SyncRecordStatus.evidencePending) +
      count(SyncRecordStatus.underReview) +
      count(SyncRecordStatus.conflict) +
      count(SyncRecordStatus.rejected);

  /// Indica si se leyó la cola y no falta nada: ni registros por enviar, ni
  /// evidencias, ni revisiones (4.4: «no se puede anunciar sincronización
  /// completa si faltan registros, archivos o revisiones»).
  bool get nothingMissing =>
      phase == SyncPhase.idle &&
      pause == SyncPause.none &&
      withoutReceipt == 0 &&
      needingAttention == 0;
}
