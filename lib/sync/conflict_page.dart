import 'package:material_ui/material_ui.dart';

import '../storage/operation_queue.dart';
import '../ui/status_views.dart';
import 'conflict.dart';

/// Conflicto o rechazo de una captura (MOB-023).
///
/// - Conflicto: muestra valor actual y propuesto por campo. Si la persona
///   puede resolver, elige y se crea una operación nueva enlazada.
/// - Campos de ruta institucional o veterinaria: solo se explican.
/// - Rechazo por validación: la captura sigue en el teléfono; no se reintenta.
class ConflictPage extends StatefulWidget {
  const ConflictPage({
    super.key,
    required this.operation,
    this.details,
    this.rejectionMessage,
    this.ownerPermission = false,
    this.fieldLabels = const {},
    this.onResolve,
    this.newOperationId,
  });

  final QueuedOperation operation;

  /// Detalle del conflicto; `null` si la captura fue rechazada.
  final ConflictDetails? details;
  final String? rejectionMessage;
  final bool ownerPermission;
  final Map<String, String> fieldLabels;

  /// Guarda en la cola la operación que resuelve.
  final Future<void> Function(QueuedOperation resolution)? onResolve;
  final String Function()? newOperationId;

  @override
  State<ConflictPage> createState() => _ConflictPageState();
}

class _ConflictPageState extends State<ConflictPage> {
  final Map<String, ConflictChoice> _choices = {};
  final _reason = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String _label(String field) =>
      widget.fieldLabels[field] ?? field.replaceAll('_', ' ');

  static String _value(Object? v) => switch (v) {
    null => 'Sin dato',
    '' => 'Vacío',
    _ => '$v',
  };

  Future<void> _resolve(ConflictDetails details) async {
    setState(() => _saving = true);
    final resolution = buildResolutionOperation(
      original: widget.operation,
      details: details,
      choices: _choices,
      newOperationId: (widget.newOperationId ?? newOperationUuid)(),
      reason: _reason.text,
    );
    try {
      await widget.onResolve!(resolution);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo guardar la resolución. Intenta de nuevo.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).maybePop(true);
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.details;
    return Scaffold(
      appBar: AppBar(
        title: Text(details == null ? 'Captura rechazada' : 'Conflicto'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: details == null ? _rejected() : _conflict(details),
      ),
    );
  }

  List<Widget> _rejected() => [
    StatusPanel(
      kind: StatusKind.error,
      title: 'El servidor no aceptó esta captura.',
      message:
          widget.rejectionMessage ??
          'Revisa los datos. No se volverá a enviar sola.',
    ),
    const SizedBox(height: 12),
    const Text(
      'Tu captura sigue guardada en el teléfono. Para corregirla, captura '
      'de nuevo con los datos correctos.',
    ),
  ];

  List<Widget> _conflict(ConflictDetails details) {
    final canResolve =
        widget.onResolve != null &&
        details.canResolveOnPhone(ownerPermission: widget.ownerPermission);
    final ready =
        details.fields.every((f) => _choices.containsKey(f.field)) &&
        _reason.text.trim().isNotEmpty;
    return [
      Text(
        'Alguien guardó otro cambio mientras capturabas. Tu captura se '
        'conserva; nada se sobrescribió.',
      ),
      const SizedBox(height: 8),
      Text(
        'Versión actual: ${details.currentVersion}'
        '${details.currentUpdatedAt == null ? '' : ' · ${_date(details.currentUpdatedAt!)}'}'
        ' · Tu captura partió de la versión ${details.baseVersion}'
        '${widget.operation.createdAt == null ? '' : ' (${_date(widget.operation.createdAt!)})'}',
      ),
      for (final reason in details.reasons) ...[
        const SizedBox(height: 8),
        Text('Motivo: $reason'),
      ],
      const SizedBox(height: 16),
      for (final f in details.fields) _fieldCard(f, canResolve),
      if (!canResolve) ...[
        const SizedBox(height: 8),
        StatusPanel(
          kind: StatusKind.info,
          title: 'Lo resuelve otra persona.',
          message: _routeMessage(details),
        ),
      ] else ...[
        const SizedBox(height: 8),
        TextField(
          controller: _reason,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Motivo de la decisión',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: ready && !_saving ? () => _resolve(details) : null,
          child: Text(_saving ? 'Guardando…' : 'Guardar decisión'),
        ),
        const SizedBox(height: 8),
        const Text(
          'Se guarda como una captura nueva enlazada a la anterior y se '
          'enviará al haber conexión.',
        ),
      ],
    ];
  }

  String _routeMessage(ConflictDetails details) {
    final routes = details.fields.map((f) => f.route).toSet();
    if (routes.contains(ConflictRoute.institutional)) {
      return 'Este dato lo revisa la asociación. Tu captura queda en espera.';
    }
    if (routes.contains(ConflictRoute.veterinary)) {
      return 'Este dato lo valora el veterinario. Tu captura queda en espera.';
    }
    return 'Lo decide el dueño del rancho con permiso. Tu captura queda en espera.';
  }

  Widget _fieldCard(ConflictField f, bool canResolve) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_label(f.field), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('Actual: ${_value(f.current)}'),
          Text('Tu captura: ${_value(f.proposed)}'),
          if (canResolve)
            RadioGroup<ConflictChoice>(
              groupValue: _choices[f.field],
              onChanged: (v) => setState(() => _choices[f.field] = v!),
              child: Column(
                children: [
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: ConflictChoice.keepCurrent,
                    title: Text('Conservar actual (${_value(f.current)})'),
                  ),
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: ConflictChoice.useMine,
                    title: Text('Usar mi captura (${_value(f.proposed)})'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }
}
