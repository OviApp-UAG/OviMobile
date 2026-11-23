import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../storage/operation_queue.dart';
import '../ui/status_views.dart';

/// Aislar y reintegrar (MOB-026; reglas de negocio 6.1, RF-08).
///
/// - Dueño, veterinario o trabajador con `isolation.manage`.
/// - Exige fecha, motivo y responsable. No lleva foto.
/// - El permiso no habilita editar la cartilla clínica.
/// - Reintegrar no borra tratamientos, retiros ni restricciones vigentes; si
///   hay una restricción profesional se avisa que habrá revisión.

const isolationPermission = 'isolation.manage';

enum IsolationAction {
  isolate('ISOLATION_CREATE', 'Aislar', 'Aislamiento'),
  reintegrate('REINTEGRATION_CREATE', 'Reintegrar', 'Reintegración');

  const IsolationAction(this.kind, this.verb, this.noun);

  final String kind;
  final String verb;
  final String noun;
}

/// Lo vigente que se muestra al reintegrar.
final class ActiveRestriction {
  const ActiveRestriction(this.text, {this.professional = false});

  final String text;

  /// Restricción documentada por el veterinario: reintegrar genera revisión.
  final bool professional;
}

final class IsolationDraft {
  const IsolationDraft({
    required this.animalId,
    required this.action,
    required this.date,
    required this.reason,
    required this.responsibleId,
  });

  final String animalId;
  final IsolationAction action;
  final DateTime date;
  final String reason;
  final String responsibleId;
}

String _day(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Operación de la cola: `ISOLATION_CREATE` o `REINTEGRATION_CREATE`, sin foto.
QueuedOperation buildIsolationOperation(
  IsolationDraft draft, {
  required String ranchId,
  required String deviceId,
  required String operationId,
}) {
  final reason = draft.reason.trim();
  if (reason.isEmpty) throw ArgumentError('El motivo es obligatorio');
  return QueuedOperation(
    operationId: operationId,
    ranchId: ranchId,
    deviceId: deviceId,
    kind: draft.action.kind,
    resourceId: draft.animalId,
    effectiveDate: _day(draft.date),
    payload: {
      'fecha_efectiva': _day(draft.date),
      'motivo': reason,
      'responsable_id': draft.responsibleId,
    },
  );
}

String newIsolationOperationId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Pantalla para aislar o reintegrar un animal.
class IsolationPage extends StatefulWidget {
  const IsolationPage({
    super.key,
    required this.animalId,
    required this.folio,
    required this.isolated,
    required this.permissions,
    required this.responsibles,
    required this.onSave,
    this.restrictions = const [],
    this.today,
  });

  final String animalId;
  final String folio;

  /// `true` si hoy está aislado: la acción es reintegrar.
  final bool isolated;
  final Set<String> permissions;

  /// (id, nombre) de quienes pueden figurar como responsables.
  final List<(String, String)> responsibles;
  final List<ActiveRestriction> restrictions;

  /// Guarda en la cola cifrada; funciona sin red.
  final Future<void> Function(IsolationDraft draft) onSave;
  final DateTime Function()? today;

  @override
  State<IsolationPage> createState() => _IsolationPageState();
}

class _IsolationPageState extends State<IsolationPage> {
  final _reason = TextEditingController();
  late DateTime _date = _today();
  String? _responsible;
  bool _saving = false;
  bool _saved = false;

  DateTime _today() {
    final n = (widget.today ?? DateTime.now)();
    return DateTime(n.year, n.month, n.day);
  }

  IsolationAction get _action =>
      widget.isolated ? IsolationAction.reintegrate : IsolationAction.isolate;

  @override
  void initState() {
    super.initState();
    if (widget.responsibles.length == 1) {
      _responsible = widget.responsibles.single.$1;
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: _today(),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.onSave(
        IsolationDraft(
          animalId: widget.animalId,
          action: _action,
          date: _date,
          reason: _reason.text.trim(),
          responsibleId: _responsible!,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo guardar en el teléfono. Tus datos siguen aquí.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final allowed = widget.permissions.contains(isolationPermission);
    final professional = widget.restrictions.any((r) => r.professional);
    return Scaffold(
      appBar: AppBar(title: Text('${_action.verb} · ${widget.folio}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!allowed)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'No tienes permiso para aislar o reintegrar.',
              message: 'Pide al dueño del rancho el permiso de aislamiento.',
            )
          else if (_saved)
            StatusPanel(
              kind: StatusKind.success,
              title: '${_action.noun} guardado en el teléfono.',
              message: 'Se enviará cuando haya conexión.',
            )
          else ...[
            if (widget.restrictions.isNotEmpty) ...[
              const SectionHeading('Sigue vigente'),
              const SizedBox(height: 4),
              for (final r in widget.restrictions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    r.professional
                        ? Icons.medical_services_outlined
                        : Icons.info_outline,
                  ),
                  title: Text(r.text),
                ),
              if (widget.isolated)
                const Text(
                  'Reintegrar no borra tratamientos, retiros ni indicaciones del '
                  'veterinario.',
                ),
              if (widget.isolated && professional) ...[
                const SizedBox(height: 8),
                const StatusPanel(
                  kind: StatusKind.warning,
                  title: 'Hay una restricción del veterinario.',
                  message:
                      'Puedes registrar lo que pasó; se anotará la diferencia y '
                      'se pedirá revisión al veterinario.',
                ),
              ],
              const SizedBox(height: 16),
            ],
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.event),
              label: Text('Fecha: ${_day(_date)}'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Motivo',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _responsible,
              decoration: const InputDecoration(
                labelText: 'Responsable',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final (id, name) in widget.responsibles)
                  DropdownMenuItem(value: id, child: Text(name)),
              ],
              onChanged: (v) => setState(() => _responsible = v),
            ),
            const SizedBox(height: 8),
            const Text('No necesita foto.'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed:
                  !_saving &&
                      _reason.text.trim().isNotEmpty &&
                      _responsible != null
                  ? _save
                  : null,
              child: Text(_saving ? 'Guardando…' : _action.verb),
            ),
          ],
        ],
      ),
    );
  }
}
