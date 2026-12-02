import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'queue_sync_engine.dart';
import 'sync_models.dart';

/// Expone el [QueueSyncEngine] a los widgets descendientes.
///
/// Un módulo de captura que acaba de guardar una operación en la cola puede
/// pedir que se envíe sin esperar a la siguiente revisión:
/// `QueueSyncScope.maybeOf(context)?.refresh()`.
class QueueSyncScope extends InheritedNotifier<QueueSyncEngine> {
  const QueueSyncScope({
    super.key,
    required QueueSyncEngine engine,
    required super.child,
    this.reconnect,
  }) : super(notifier: engine);

  final Future<void> Function()? reconnect;

  static Future<void> Function()? reconnectOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<QueueSyncScope>()?.reconnect;

  /// Motor de sincronización, o `null` si no hay uno en el árbol.
  static QueueSyncEngine? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<QueueSyncScope>()?.notifier;
}

/// Envuelve un árbol con [QueueSyncScope].
///
/// Existe para que `lib/app.dart` exponga el motor por encima de toda la
/// aplicación cambiando una sola línea, sin volver a sangrar el árbol que
/// otras entregas también modifican.
extension QueueSyncWrap on Widget {
  Widget withQueueSync(
    QueueSyncEngine engine, {
    Future<void> Function()? reconnect,
  }) => QueueSyncScope(engine: engine, reconnect: reconnect, child: this);
}

/// Etiqueta del botón que entrega lo pendiente sin esperar.
const String syncNowLabel = 'Sincronizar ahora';

/// Etiqueta del botón que reintenta un registro.
const String syncRetryLabel = 'Reintentar';

/// Aviso fijo sobre cuándo trabaja la sincronización (4.4: no se promete
/// ejecución permanente en segundo plano).
const String syncForegroundNote =
    'La sincronización trabaja mientras OviApp está abierta y desbloqueada. '
    'No se ejecuta en segundo plano.';

/// Estado visible de un registro, con las palabras del SRS (4.4).
String syncStatusLabel(SyncRecordStatus status) => switch (status) {
  SyncRecordStatus.onDevice => 'En dispositivo',
  SyncRecordStatus.sending => 'Enviando',
  SyncRecordStatus.confirmed => 'Confirmado',
  SyncRecordStatus.evidencePending => 'Pendiente de evidencia',
  SyncRecordStatus.underReview => 'En revisión',
  SyncRecordStatus.conflict => 'Conflicto',
  SyncRecordStatus.rejected => 'Rechazado',
};

/// Nombre en español de un tipo de captura de DOC-002 §1.6.13.
String syncKindLabel(String kind) => switch (kind) {
  'ANIMAL_CREATE' => 'Alta de animal',
  'BIRTH_CREATE' => 'Parto',
  'WEIGHT_CREATE' => 'Peso',
  'TREATMENT_CREATE' => 'Evento sanitario',
  'TREATMENT_BATCH_CREATE' => 'Evento sanitario por lote',
  'WEANING_CREATE' => 'Destete',
  'CORRAL_ASSIGNMENT' => 'Cambio de corral',
  'ISOLATION_CREATE' => 'Aislamiento',
  'REINTEGRATION_CREATE' => 'Reintegración',
  'DEATH_CREATE' => 'Muerte',
  'MISSING_REPORT_CREATE' => 'Reporte de extravío',
  'FINANCIAL_ENTRY_CREATE' => 'Movimiento financiero',
  _ => 'Registro',
};

/// Qué significa el estado de [record] y cuál es el siguiente paso.
String syncRecordExplanation(SyncRecord record) => switch (record.status) {
  SyncRecordStatus.onDevice => switch (record.hold) {
    SyncHold.none =>
      'Guardado en este teléfono. Todavía no llega al servidor; se enviará '
          'en la siguiente sincronización.',
    SyncHold.awaitingResult =>
      'Guardado en este teléfono. Se intentó enviar y no se recibió la '
          'confirmación. Antes de reenviarlo se consultará si el servidor ya '
          'lo tiene, para no duplicarlo.',
    SyncHold.refused =>
      record.errorCode == syncIdempotencyConflictCode
          ? 'Guardado en este teléfono. El servidor ya tenía este registro '
                'con otros datos y conserva los primeros. No se reenvía ni '
                'se da por confirmado: avisa a soporte para revisarlo.'
          : 'Guardado en este teléfono. El servidor respondió con un error '
                'y no lo registró. No se reintenta solo: cuando la causa '
                'esté resuelta, pulsa «Reintentar».',
    SyncHold.waitingAntecedent =>
      'Guardado en este teléfono. Espera el resultado de otro registro del '
          'que depende.',
    SyncHold.antecedentNotApplied =>
      'Guardado en este teléfono. No se envía porque depende de un registro '
          'que el servidor no aplicó. Atiende primero ese registro.',
    SyncHold.incomplete =>
      'Guardado en este teléfono. No se puede enviar porque a la captura le '
          'falta un dato obligatorio. No se borra; avisa a soporte.',
  },
  SyncRecordStatus.sending => 'Enviando al servidor.',
  SyncRecordStatus.confirmed => 'El servidor lo recibió y lo aplicó.',
  SyncRecordStatus.evidencePending =>
    'El servidor ya guardó la ficha, pero falta la foto o evidencia. No lo '
        'captures de nuevo: solo falta entregar la evidencia.',
  SyncRecordStatus.underReview =>
    'El servidor lo recibió y lo conserva para revisión. Todavía no se '
        'aplica al inventario. No lo captures de nuevo.',
  SyncRecordStatus.conflict =>
    'El servidor lo recibió, pero no lo aplicó porque choca con la '
        'información vigente. Tu captura se conserva. Lo resuelve quien '
        'tiene permiso en el rancho, con la versión actual a la vista.',
  SyncRecordStatus.rejected =>
    'El servidor no lo admitió por una regla. Se conserva aquí con su '
        'motivo. Reenviarlo igual no cambia el resultado: para corregirlo '
        'hay que capturar un registro nuevo.',
};

/// Explicación llana del código de error conservado, o `null` si el código
/// no está en el catálogo. Nunca se muestra el código.
String? syncErrorExplanation(String? code) => switch (code) {
  'VALIDATION_ERROR' ||
  'INVALID_REQUEST' => 'Algún dato no cumple una regla del servidor.',
  'PERMISSION_DENIED' => 'El permiso con el que se capturó no lo admite.',
  'VERSION_CONFLICT' =>
    'La información cambió en el servidor después de tu copia.',
  'STATE_CONFLICT' =>
    'El estado actual en el servidor no permite este registro.',
  'IDEMPOTENCY_CONFLICT' =>
    'El servidor ya tenía este registro con otros datos.',
  _ => null,
};

/// Destino «Sincronización»: qué tiene guardado este teléfono del rancho
/// activo, en qué quedó cada registro y las acciones «Sincronizar ahora» y
/// «Reintentar».
///
/// Vive dentro del área operativa, detrás de la puerta de protección de
/// sesión (bloqueo local de ADR-004). No decide por perfil: muestra lo que
/// la cola entrega al acceso vigente y nada más.
class SyncStatusPage extends StatelessWidget {
  const SyncStatusPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = QueueSyncScope.maybeOf(context);
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        const SectionHeading('Sincronización', large: true),
        const SizedBox(height: 4),
        Text(
          'Lo que capturaste en este teléfono para el rancho activo y en qué '
          'quedó en el servidor.',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        if (engine == null)
          const StatusPanel(
            kind: StatusKind.info,
            title: 'La sincronización no está disponible en esta versión.',
            message: 'Lo capturado sigue guardado en este teléfono.',
          )
        else
          ..._content(context, engine),
      ],
    );
  }

  List<Widget> _content(BuildContext context, QueueSyncEngine engine) {
    final snapshot = engine.snapshot;
    switch (snapshot.phase) {
      case SyncPhase.closed:
        return const [
          StatusPanel(
            kind: StatusKind.info,
            title: 'No hay registros que mostrar.',
            message:
                'Elige un rancho activo para ver lo que este teléfono tiene '
                'guardado de él.',
          ),
        ];
      case SyncPhase.loading:
        return const [
          Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LoadingView(
              label: 'Leyendo los registros guardados en este teléfono',
            ),
          ),
        ];
      case SyncPhase.idle:
      case SyncPhase.running:
      case SyncPhase.waiting:
        break;
    }
    final running = snapshot.phase == SyncPhase.running;
    final reconnect = QueueSyncScope.reconnectOf(context);
    final theme = Theme.of(context);
    return [
      if (running)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: LoadingView(label: 'Sincronizando con el servidor'),
        )
      else
        _SummaryPanel(snapshot),
      if (snapshot.pause != SyncPause.queueNotVisible) ...[
        const SizedBox(height: 16),
        _Totals(snapshot),
        const SizedBox(height: 16),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: running
                ? null
                : (engine.canSync ? engine.syncNow : reconnect),
            icon: const Icon(Icons.sync),
            label: const Text(syncNowLabel),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          syncForegroundNote,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      if (snapshot.records.isNotEmpty) ...[
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 16),
        const SectionHeading('Registros'),
        for (final record in snapshot.records) ...[
          const SizedBox(height: 12),
          _RecordTile(
            key: ValueKey(record.operationId),
            record: record,
            onRetry: running || !engine.canSync || !record.canRetry
                ? null
                : () => engine.retryRecord(record.operationId),
          ),
        ],
      ],
    ];
  }
}

/// Texto del total de registros sin acuse.
String syncMissingTitle(int count) => count == 1
    ? 'Falta 1 registro por llegar al servidor.'
    : 'Faltan $count registros por llegar al servidor.';

/// Texto del total de registros con acuse que todavía piden algo. Como los
/// demás, habla solo de lo que el acceso vigente muestra.
String syncAttentionTitle(int count) => count == 1
    ? 'De los registros que tu acceso muestra, ninguno falta por enviar, '
          'pero 1 todavía necesita atención.'
    : 'De los registros que tu acceso muestra, ninguno falta por enviar, '
          'pero $count todavía necesitan atención.';

/// Título cuando no falta nada de lo que se ve. Habla solo de lo que el
/// acceso vigente muestra de este teléfono y este rancho: la cola no enseña
/// las capturas de secciones para las que ya no hay permiso, así que no se
/// afirma que todo esté sincronizado.
const String syncNothingMissingTitle =
    'De los registros de este rancho que tu acceso muestra en este teléfono, '
    'ninguno falta por llegar al servidor.';

/// Título cuando el acceso no muestra registros del rancho activo.
const String syncEmptyTitle =
    'Tu acceso no muestra registros por enviar del rancho activo en este '
    'teléfono.';

/// Etiqueta del total de confirmados. La cola no lista lo confirmado, así
/// que el total solo cuenta lo confirmado mientras la app ha estado abierta.
const String syncConfirmedTotalLabel = 'Confirmado desde que abriste OviApp';

/// Título cuando esta apertura del almacenamiento no puede guardar acuses.
const String syncReceiptsNotStorableTitle =
    'Esta versión todavía no puede enviar los registros de este teléfono.';

const String _kept = 'Los registros siguen guardados en este teléfono.';

class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel(this.snapshot);

  final SyncSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final failure = snapshot.failure;
    final (
      StatusKind kind,
      String title,
      String message,
    ) = switch (snapshot.pause) {
      SyncPause.queueNotVisible => (
        StatusKind.info,
        'Tu acceso en este rancho no incluye capturas guardadas en este '
            'teléfono.',
        'Si capturaste registros aquí con otro permiso, pide al dueño del '
            'rancho que lo revise. Nada se borró.',
      ),
      SyncPause.notConfigured => (
        StatusKind.warning,
        'Esta versión no tiene configurado el servidor de OviApp.',
        '$_kept Pide a quien te entregó la aplicación que la configure.',
      ),
      SyncPause.receiptsNotStorable => (
        StatusKind.warning,
        syncReceiptsNotStorableTitle,
        '$_kept No se envió ninguno: la aplicación aún no puede guardar la '
            'respuesta del servidor y no los envía para no dejarlos sin '
            'resultado.',
      ),
      SyncPause.accessRequired => (
        StatusKind.error,
        failure?.title ?? 'Tu acceso ya no es válido.',
        '$_kept Vuelve a iniciar sesión para enviarlos; no se intentará de '
            'nuevo en automático.',
      ),
      SyncPause.unavailable => (
        StatusKind.warning,
        failure?.title ??
            'No fue posible comunicarse con el servidor de OviApp.',
        '$_kept ${_retryText(context, snapshot.nextRetryAt)}',
      ),
      SyncPause.refusedByServer => (
        StatusKind.error,
        failure?.title ?? 'El servidor de OviApp no aceptó la entrega.',
        '$_kept No se intentará de nuevo en automático. Cuando la causa '
            'esté resuelta, pulsa «$syncNowLabel».',
      ),
      SyncPause.unexpected => (
        StatusKind.error,
        failure?.title ??
            'El servidor respondió de una forma que esta versión no '
                'reconoce.',
        '$_kept No se reenvió nada. Intenta más tarde con «$syncNowLabel»; '
            'si continúa, avisa a soporte.',
      ),
      SyncPause.localStorage => (
        StatusKind.error,
        'No se pudo leer o guardar en este teléfono lo necesario para '
            'enviar.',
        'No se envió nada nuevo y no se borró nada. Intenta de nuevo con '
            '«$syncNowLabel»; si continúa, avisa a soporte.',
      ),
      SyncPause.none => _settled(snapshot),
    };
    return StatusPanel(
      kind: kind,
      title: title,
      message: message,
      supportReference: snapshot.supportReference,
      liveRegion: true,
    );
  }

  static (StatusKind, String, String) _settled(SyncSnapshot snapshot) {
    if (snapshot.records.isEmpty) {
      return (
        StatusKind.empty,
        syncEmptyTitle,
        'Cuando captures aquí, en esta pantalla verás si cada registro ya '
            'llegó al servidor.',
      );
    }
    if (snapshot.withoutReceipt > 0) {
      return (
        StatusKind.warning,
        syncMissingTitle(snapshot.withoutReceipt),
        '$_kept Se envían cuando hay conexión o al pulsar «$syncNowLabel».',
      );
    }
    if (snapshot.needingAttention > 0) {
      return (
        StatusKind.warning,
        syncAttentionTitle(snapshot.needingAttention),
        'Revisa abajo cada registro: ahí dice qué falta y cuál es el '
            'siguiente paso.',
      );
    }
    return (
      StatusKind.success,
      syncNothingMissingTitle,
      'Tampoco hay ninguno por revisar ni con evidencia pendiente.',
    );
  }

  static String _retryText(BuildContext context, DateTime? at) {
    if (at == null) {
      return 'Se intentará de nuevo al pulsar «$syncNowLabel».';
    }
    final time = TimeOfDay.fromDateTime(at.toLocal());
    final clock = MaterialLocalizations.of(context)
        .formatTimeOfDay(time, alwaysUse24HourFormat: true);
    return 'Se intentará de nuevo cerca de las $clock, mientras OviApp esté '
        'abierta y desbloqueada.';
  }
}

/// Totales por estado del rancho activo (4.4: «la lista de pendientes
/// permite conocer el total por cuenta y rancho»).
class _Totals extends StatelessWidget {
  const _Totals(this.snapshot);

  final SyncSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final status in SyncRecordStatus.values)
        if (snapshot.count(status) > 0) (status, snapshot.count(status)),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading('Totales del rancho activo'),
        const SizedBox(height: 8),
        for (final (status, count) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: _StatusIcon(status)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      status == SyncRecordStatus.confirmed
                          ? '$syncConfirmedTotalLabel: $count'
                          : '${syncStatusLabel(status)}: $count',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon(this.status);

  final SyncRecordStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (IconData icon, Color color) = switch (status) {
      SyncRecordStatus.onDevice => (
        Icons.phone_android_outlined,
        colors.onSurfaceVariant,
      ),
      SyncRecordStatus.sending => (Icons.cloud_upload_outlined, colors.primary),
      SyncRecordStatus.confirmed => (
        Icons.check_circle_outline,
        colors.primary,
      ),
      SyncRecordStatus.evidencePending => (
        Icons.photo_camera_outlined,
        colors.tertiary,
      ),
      SyncRecordStatus.underReview => (
        Icons.rate_review_outlined,
        colors.tertiary,
      ),
      SyncRecordStatus.conflict => (Icons.call_split, colors.error),
      SyncRecordStatus.rejected => (Icons.block, colors.error),
    };
    return Icon(icon, size: 22, color: color);
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({super.key, required this.record, required this.onRetry});

  final SyncRecord record;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = _readableDate(record.effectiveDate);
    final reason = syncErrorExplanation(record.errorCode);
    final serverMessage = record.serverMessage;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  date == null
                      ? syncKindLabel(record.kind)
                      : '${syncKindLabel(record.kind)} del $date',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 8),
              MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(child: _StatusIcon(record.status)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Estado: ${syncStatusLabel(record.status)}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                syncRecordExplanation(record),
                style: theme.textTheme.bodyMedium,
              ),
              if (reason != null) ...[
                const SizedBox(height: 8),
                Text('Motivo: $reason', style: theme.textTheme.bodyMedium),
              ],
              if (serverMessage != null && serverMessage.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'El servidor indicó: $serverMessage',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (record.canRetry) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text(syncRetryLabel),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// `AAAA-MM-DD` como `DD/MM/AAAA`; cualquier otro texto no se muestra.
  static String? _readableDate(String? date) {
    final match = date == null ? null : _isoDate.firstMatch(date);
    if (match == null) return null;
    return '${match.group(3)}/${match.group(2)}/${match.group(1)}';
  }

  static final RegExp _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
}
