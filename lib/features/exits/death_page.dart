import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import 'exits.dart';

/// Registrar una muerte sin foto (MOB-036).
class DeathPage extends StatefulWidget {
  const DeathPage({
    super.key,
    required this.animalId,
    required this.folio,
    required this.permissions,
    required this.responsibles,
    required this.onSave,
    this.today,
    this.online = false,
  });

  final String animalId;
  final String folio;
  final Set<String> permissions;
  final List<(String, String)> responsibles;
  final Future<void> Function(DeathDraft draft) onSave;
  final DateTime Function()? today;
  final bool online;

  @override
  State<DeathPage> createState() => _DeathPageState();
}

class _DeathPageState extends State<DeathPage> {
  final _cause = TextEditingController();
  late DateTime _date = _today();
  TimeOfDay? _time;
  String? _responsible;
  bool _saving = false;
  bool _saved = false;

  DateTime _today() {
    final n = (widget.today ?? DateTime.now)();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    if (widget.responsibles.length == 1) {
      _responsible = widget.responsibles.single.$1;
    }
  }

  @override
  void dispose() {
    _cause.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final cause = _cause.text.trim();
    try {
      await widget.onSave(
        DeathDraft(
          animalId: widget.animalId,
          date: _date,
          time: _time == null ? null : _time!.hour * 60 + _time!.minute,
          responsibleId: _responsible!,
          cause: cause.isEmpty ? null : cause,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.online
                ? 'No se pudo confirmar la muerte. Tus datos siguen aquí.'
                : 'No se pudo guardar en el teléfono. Tus datos siguen aquí.',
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
    final allowed = widget.permissions.contains(deathCapturePermission);
    return Scaffold(
      appBar: AppBar(title: const Text('Registrar muerte')),
      bottomNavigationBar: allowed && !_saved
          ? FieldActionBar(
              child: FilledButton(
                onPressed: _responsible != null && !_saving ? _save : null,
                child: const Text('Guardar muerte'),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionHeading('Folio ${widget.folio}', large: true),
          const SizedBox(height: 16),
          if (!allowed)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'No tienes permiso para registrar muertes.',
              message: 'Pide al dueño del rancho el permiso de captura.',
            )
          else if (_saved)
            StatusPanel(
              kind: widget.online ? StatusKind.success : StatusKind.info,
              title: widget.online
                  ? 'Muerte registrada.'
                  : 'Muerte guardada en el teléfono.',
              message: widget.online
                  ? 'La ficha y su genealogía se conservan.'
                  : 'La ficha y su genealogía se conservan. La ficha se '
                        'actualizará cuando se sincronice la captura.',
              liveRegion: true,
            )
          else ...[
            const SectionHeading('Datos de la muerte'),
            const SizedBox(height: 6),
            const Text('Puedes guardar este registro sin fotografía.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2000),
                  lastDate: _today(),
                );
                if (picked != null && mounted) setState(() => _date = picked);
              },
              icon: const Icon(Icons.event),
              label: Text('Fecha: ${shortDay(_date)}'),
            ),
            const SizedBox(height: 8),
            if (!widget.online)
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: _time ?? const TimeOfDay(hour: 8, minute: 0),
                  );
                  if (picked != null && mounted) setState(() => _time = picked);
                },
                icon: const Icon(Icons.schedule),
                label: Text(
                  _time == null
                      ? 'Hora (opcional): no se sabe'
                      : 'Hora: ${formatTime(_time!.hour * 60 + _time!.minute)}',
                ),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _responsible,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Responsable'),
              items: [
                for (final r in widget.responsibles)
                  DropdownMenuItem(value: r.$1, child: Text(r.$2)),
              ],
              onChanged: (v) => setState(() => _responsible = v),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cause,
              decoration: const InputDecoration(
                labelText: 'Causa (opcional)',
                helperText: 'Si no se sabe, queda Pendiente.',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Muerte registrada y su anulación según la afiliación (MOB-036).
class DeathDetailPage extends StatefulWidget {
  const DeathDetailPage({
    super.key,
    required this.folio,
    required this.death,
    required this.affiliated,
    required this.permissions,
    required this.onAnnul,
    required this.onRequestAnnulment,
  });

  final String folio;
  final DeathRecord death;
  final bool affiliated;
  final Set<String> permissions;

  /// En línea: `POST A/deaths/{id}/annul/`.
  final Future<void> Function(String reason) onAnnul;

  /// En línea: solicitud `DEATH_ANNULMENT` a la asociación.
  final Future<void> Function(String reason) onRequestAnnulment;

  @override
  State<DeathDetailPage> createState() => _DeathDetailPageState();
}

class _DeathDetailPageState extends State<DeathDetailPage> {
  final _reason = TextEditingController();
  bool _sending = false;
  String? _done;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send(AnnulmentRoute route) async {
    setState(() => _sending = true);
    final reason = _reason.text.trim();
    try {
      if (route == AnnulmentRoute.direct) {
        await widget.onAnnul(reason);
      } else {
        await widget.onRequestAnnulment(reason);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo enviar. Intenta de nuevo.')),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _done = route == AnnulmentRoute.direct
          ? 'Muerte anulada. El animal vuelve a su situación anterior.'
          : 'Solicitud enviada a la asociación.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final death = widget.death;
    final route = annulmentRoute(
      death,
      affiliated: widget.affiliated,
      permissions: widget.permissions,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Muerte registrada')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionHeading('Folio ${widget.folio}', large: true),
          const SizedBox(height: 8),
          Text('Fecha: ${shortDay(death.date)} · ${death.causeText}'),
          const SizedBox(height: 16),
          if (_done != null)
            StatusPanel(kind: StatusKind.success, title: _done!, message: '')
          else
            ..._annulment(route),
        ],
      ),
    );
  }

  List<Widget> _annulment(AnnulmentRoute route) {
    switch (route) {
      case AnnulmentRoute.alreadyHandled:
        return [
          StatusPanel(
            kind: StatusKind.info,
            title: widget.death.annulled
                ? 'Esta muerte ya fue anulada.'
                : 'Ya hay una solicitud de anulación en espera.',
            message: 'No se puede anular dos veces.',
          ),
        ];
      case AnnulmentRoute.none:
        return [
          StatusPanel(
            kind: StatusKind.info,
            title: 'No puedes anular esta muerte.',
            message: widget.affiliated
                ? 'En ranchos afiliados la anulación la resuelve la asociación.'
                : 'Necesitas el permiso de corrección.',
          ),
        ];
      case AnnulmentRoute.direct:
      case AnnulmentRoute.requestToAssociation:
        final ready = _reason.text.trim().length >= 3 && !_sending;
        return [
          Text(
            route == AnnulmentRoute.direct
                ? 'Solo si se registró por error. Una muerte real no se borra.'
                : 'Tu rancho está afiliado: la anulación la decide la '
                      'asociación.',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _reason,
            decoration: const InputDecoration(labelText: 'Motivo'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: ready ? () => _send(route) : null,
            style: route == AnnulmentRoute.direct
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  )
                : null,
            child: Text(
              route == AnnulmentRoute.direct
                  ? 'Anular por error'
                  : 'Solicitar anulación a la asociación',
            ),
          ),
        ];
    }
  }
}
