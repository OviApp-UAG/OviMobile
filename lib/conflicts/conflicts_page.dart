import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'conflict_center.dart';
import 'conflict_detail_page.dart';
import 'conflict_messages.dart';
import 'conflict_models.dart';
import 'conflict_scope.dart';

/// Etiqueta del botón que vuelve a leer la cola.
const String conflictsReloadAction = 'Revisar de nuevo';

/// Lista de capturas en conflicto o rechazadas del rancho activo.
///
/// Se abre dentro del navegador protegido: con la app bloqueada (ADR-004)
/// no se ve, y el almacenamiento tampoco entrega nada.
class ConflictsPage extends StatefulWidget {
  const ConflictsPage({super.key});

  @override
  State<ConflictsPage> createState() => _ConflictsPageState();
}

class _ConflictsPageState extends State<ConflictsPage> {
  bool _requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_requested) return;
    _requested = true;
    final center = ConflictScope.maybeOf(context);
    // Fuera de la construcción: la lectura notifica.
    if (center != null) Future<void>.microtask(center.refresh);
  }

  @override
  Widget build(BuildContext context) {
    final center = ConflictScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text(conflictsEntryTitle)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: center == null
                  ? const [_Closed()]
                  : _content(context, center, center.snapshot),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    ConflictCenter center,
    ConflictSnapshot snapshot,
  ) {
    switch (snapshot.phase) {
      case ConflictPhase.closed:
        return const [_Closed()];
      case ConflictPhase.loading:
        return const [LoadingView(label: 'Revisando las capturas…')];
      case ConflictPhase.failed:
        return [
          StatusPanel(
            kind: StatusKind.error,
            title: snapshot.failure == ConflictLoadFailure.notVisible
                ? 'Tu acceso actual no incluye las capturas guardadas en '
                      'este teléfono.'
                : 'No se pudieron leer las capturas guardadas en este '
                      'teléfono.',
            message: 'Nada se borró. Puedes intentar de nuevo.',
            actionLabel: conflictsReloadAction,
            onAction: center.refresh,
          ),
        ];
      case ConflictPhase.ready:
        break;
    }

    final records = snapshot.records;
    if (records.isEmpty) {
      return [
        StatusPanel(
          kind: StatusKind.empty,
          title: 'No hay capturas en conflicto ni rechazadas en este rancho.',
          message:
              'Cuando el servidor no pueda aplicar una captura de este '
              'teléfono, aparecerá aquí con su motivo.',
          actionLabel: conflictsReloadAction,
          onAction: center.refresh,
        ),
      ];
    }
    final theme = Theme.of(context);
    return [
      Text(
        'Estas capturas se guardaron en este teléfono y el servidor no las '
        'aplicó. Ninguna se borra ni se vuelve a enviar sola.',
        style: theme.textTheme.bodyLarge,
      ),
      if (!snapshot.linksReadable) ...[
        const SizedBox(height: 16),
        StatusPanel(
          kind: StatusKind.warning,
          title:
              'No se pudieron leer las decisiones guardadas en este teléfono.',
          message:
              'Para no resolver dos veces un mismo conflicto, no se ofrece '
              'resolver ninguno hasta poder leerlas. Nada se borró.',
          actionLabel: conflictsReloadAction,
          onAction: center.refresh,
        ),
      ],
      const SizedBox(height: 16),
      Material(
        color: theme.colorScheme.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (index, record) in records.indexed) ...[
              if (index > 0) const Divider(height: 1),
              _RecordTile(record: record),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: center.refresh,
        icon: const Icon(Icons.refresh),
        label: const Text(conflictsReloadAction),
      ),
    ];
  }
}

class _Closed extends StatelessWidget {
  const _Closed();

  @override
  Widget build(BuildContext context) => const StatusPanel(
    kind: StatusKind.info,
    title: 'No hay capturas que mostrar.',
    message:
        'Para verlas hace falta un rancho activo y acceso vigente a lo '
        'guardado en este teléfono.',
  );
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({required this.record});

  final ConflictRecord record;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final day = formatConflictDay(record.operation.effectiveDate);
    final attention = record.needsAttention;
    final title = record.attempt > 1
        ? '${conflictKindLabel(record)} · intento ${record.attempt}'
        : conflictKindLabel(record);
    return ListTile(
      minTileHeight: 64,
      minVerticalPadding: 10,
      leading: ExcludeSemantics(
        child: Icon(switch (record.stage) {
          ConflictStage.resolved => Icons.check_circle_outline,
          ConflictStage.onTheWay => Icons.schedule,
          ConflictStage.replaced => Icons.history,
          _ => Icons.warning_amber_outlined,
        }, color: attention ? colors.error : colors.onSurfaceVariant),
      ),
      title: Text(title),
      subtitle: Text(
        day == null
            ? conflictStageLabel(record)
            : '${conflictStageLabel(record)}\nFecha del hecho: $day',
      ),
      isThreeLine: day != null,
      trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ConflictDetailPage(
            scope: record.scope,
            operationId: record.operationId,
          ),
        ),
      ),
    );
  }
}
