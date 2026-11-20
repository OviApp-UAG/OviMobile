import 'package:material_ui/material_ui.dart';

import '../storage/operation_queue.dart';
import '../ui/status_views.dart';
import 'sync_engine.dart';

/// Pendientes del rancho con su estado y el botón «Sincronizar ahora» (MOB-020).
class SyncPage extends StatefulWidget {
  const SyncPage({super.key, required this.loadPending, required this.syncNow});

  /// Pendientes del rancho activo (`OperationQueue.pending`).
  final Future<List<QueuedOperation>> Function() loadPending;

  /// «Sincronizar ahora» (`SyncEngine.syncNow` del rancho activo).
  final Future<SyncSummary> Function() syncNow;

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  List<QueuedOperation>? _pending;
  SyncSummary? _last;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final pending = await widget.loadPending();
    if (mounted) setState(() => _pending = pending);
  }

  Future<void> _sync() async {
    setState(() => _syncing = true);
    final summary = await widget.syncNow();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _last = summary;
    });
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    return Scaffold(
      appBar: AppBar(title: const Text('Sincronización')),
      body: pending == null
          ? const LoadingView(label: 'Cargando pendientes…')
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_last != null) ...[
                  _SummaryPanel(summary: _last!),
                  const SizedBox(height: 16),
                ],
                FilledButton.icon(
                  onPressed: _syncing ? null : _sync,
                  icon: const Icon(Icons.sync),
                  label: Text(
                    _syncing
                        ? 'Sincronizando…'
                        : (_last?.stop == SyncStop.noConnection
                              ? 'Reintentar'
                              : 'Sincronizar ahora'),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Se sincroniza solo mientras la app está abierta. Si el '
                  'teléfono la suspende, se retoma al volver.',
                ),
                const SizedBox(height: 16),
                SectionHeading('Pendientes (${pending.length})'),
                const SizedBox(height: 8),
                if (pending.isEmpty)
                  const StatusPanel(
                    kind: StatusKind.success,
                    title: 'No hay pendientes en este rancho.',
                    message: 'Todo lo capturado ya tiene acuse del servidor.',
                  ),
                for (final op in pending)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_icon(op.state)),
                    title: Text(
                      '${_kindLabel(op.kind)}'
                      '${op.effectiveDate == null ? '' : ' · ${op.effectiveDate}'}',
                    ),
                    subtitle: Text(
                      '${operationStateLabel(op.state)}. '
                      '${operationNextStep(op.state)}',
                    ),
                  ),
              ],
            ),
    );
  }

  static IconData _icon(OperationState state) => switch (state) {
    OperationState.onDevice => Icons.phone_android,
    OperationState.sending => Icons.cloud_upload_outlined,
    OperationState.confirmed => Icons.cloud_done_outlined,
    OperationState.evidencePending => Icons.add_a_photo_outlined,
    OperationState.underReview => Icons.hourglass_empty,
    OperationState.conflict => Icons.compare_arrows,
    OperationState.rejected => Icons.error_outline,
  };

  static String _kindLabel(String kind) => switch (kind) {
    'WEIGHT_CREATE' => 'Peso',
    'BIRTH_CREATE' => 'Parto',
    'ANIMAL_CREATE' => 'Alta de animal',
    'TREATMENT_CREATE' => 'Aplicación sanitaria',
    'TREATMENT_BATCH_CREATE' => 'Aplicación por lote',
    'WEANING_CREATE' => 'Destete',
    'CORRAL_ASSIGNMENT' => 'Cambio de corral',
    'ISOLATION_CREATE' => 'Aislamiento',
    'REINTEGRATION_CREATE' => 'Reintegración',
    'DEATH_CREATE' => 'Muerte',
    'MISSING_REPORT_CREATE' => 'Extravío',
    'FINANCIAL_ENTRY_CREATE' => 'Movimiento de dinero',
    _ => 'Captura',
  };
}

class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({required this.summary});

  final SyncSummary summary;

  @override
  Widget build(BuildContext context) {
    if (summary.complete) {
      return StatusPanel(
        kind: StatusKind.success,
        title: 'Todo sincronizado.',
        message: '${summary.confirmed} capturas confirmadas en esta ronda.',
        liveRegion: true,
      );
    }
    final parts = [
      '${summary.confirmed} confirmadas',
      if (summary.stillPending > 0) '${summary.stillPending} por enviar',
      if (summary.needsAttention > 0) '${summary.needsAttention} por atender',
    ].join(' · ');
    return switch (summary.stop) {
      SyncStop.noConnection => StatusPanel(
        kind: StatusKind.warning,
        title: 'Sin conexión con el servidor.',
        message:
            '$parts. Lo pendiente sigue guardado en el teléfono'
            '${summary.retryIn == null ? '' : '; se intentará de nuevo en ${summary.retryIn!.inSeconds} segundos'}.',
        liveRegion: true,
      ),
      SyncStop.authRequired => StatusPanel(
        kind: StatusKind.warning,
        title: 'Vuelve a iniciar sesión.',
        message: '$parts. Tus pendientes no se borraron.',
        liveRegion: true,
      ),
      SyncStop.finished => StatusPanel(
        kind: StatusKind.info,
        title: 'Sincronización terminada con pendientes.',
        message: parts,
        liveRegion: true,
      ),
    };
  }
}
