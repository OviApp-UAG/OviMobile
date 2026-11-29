import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
import 'animal_status.dart';

/// Estados del animal y corral actual (MOB-030).
///
/// La pantalla no está en el menú: recibe la ficha y la acción de asignar por
/// constructor, igual que las demás vistas previas.
class AnimalStatusPage extends StatefulWidget {
  const AnimalStatusPage({
    super.key,
    required this.animalId,
    required this.folio,
    required this.dimensions,
    required this.corrals,
    required this.permissions,
    required this.responsibles,
    required this.online,
    required this.onAssign,
    this.today,
  });

  final String animalId;
  final String folio;
  final AnimalDimensions dimensions;
  final List<CorralOption> corrals;
  final Set<String> permissions;

  /// (id, nombre) de quienes pueden figurar como responsables.
  final List<(String, String)> responsibles;

  /// Asignar el corral es en línea; sin red solo se consulta.
  final bool online;
  final Future<void> Function(CorralAssignment assignment) onAssign;
  final DateTime Function()? today;

  @override
  State<AnimalStatusPage> createState() => _AnimalStatusPageState();
}

const _noCorral = '__sin_corral__';

class _AnimalStatusPageState extends State<AnimalStatusPage> {
  late String? _corralName = widget.dimensions.corralName;
  bool _editing = false;
  String? _selected;
  String? _responsible;
  late DateTime _date = _today();
  bool _saving = false;

  DateTime _today() {
    final n = (widget.today ?? DateTime.now)();
    return DateTime(n.year, n.month, n.day);
  }

  void _startEditing() {
    setState(() {
      _editing = true;
      _selected = widget.dimensions.corralId ?? _noCorral;
      if (widget.responsibles.length == 1) {
        _responsible = widget.responsibles.single.$1;
      }
    });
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
    final corralId = _selected == _noCorral ? null : _selected;
    setState(() => _saving = true);
    try {
      await widget.onAssign(
        CorralAssignment(
          animalId: widget.animalId,
          corralId: corralId,
          date: _date,
          responsibleId: _responsible!,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo cambiar el corral. Intenta de nuevo.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _editing = false;
      _corralName = corralId == null
          ? null
          : widget.corrals.firstWhere((c) => c.id == corralId).name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.dimensions;
    final canEdit = widget.permissions.contains(corralPermission);
    return Scaffold(
      appBar: AppBar(title: Text('Estado · ${widget.folio}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeading('Cada estado va por separado'),
          _Row('Inventario', d.inventory.label),
          _Row('Etapa', d.stageText),
          _Row('Sanidad', d.health.label),
          if (d.gestation != null) _Row('Gestación', d.gestation!.label),
          _Row('Aptitud reproductiva', d.aptitude.label),
          if (d.lactation != null) _Row('Lactancia', d.lactation!.label),
          _Row('Corral actual', _corralName ?? 'Sin corral asignado'),
          const SizedBox(height: 8),
          Text(
            'La etapa es una agrupación administrativa por edad, no un '
            'diagnóstico. La aptitud solo la define el veterinario.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (d.lactation == Lactation.toConfirm)
            Text(
              'Animal comprado sin datos de destete: la lactancia queda por '
              'confirmar.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 16),
          if (!canEdit)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Solo consulta.',
              message: 'Para cambiar el corral necesitas permiso de ubicación.',
            )
          else if (!widget.online)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Sin conexión.',
              message: 'El corral se cambia con conexión. Puedes consultarlo.',
            )
          else if (!_editing)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _startEditing,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Cambiar corral'),
              ),
            )
          else
            ..._form(),
          const SizedBox(height: 16),
          Text(
            'OviApp guarda el corral actual. No lleva un historial de cambios '
            'de corral; cada evento guarda el corral que tenía ese día.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  List<Widget> _form() {
    final active = widget.corrals.where((c) => c.active).toList();
    final ready = _selected != null && _responsible != null && !_saving;
    return [
      DropdownButtonFormField<String>(
        initialValue: _selected,
        decoration: const InputDecoration(labelText: 'Corral'),
        items: [
          const DropdownMenuItem(
            value: _noCorral,
            child: Text('Sin corral asignado'),
          ),
          for (final c in active)
            DropdownMenuItem(value: c.id, child: Text(c.name)),
        ],
        onChanged: (v) => setState(() => _selected = v),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _responsible,
        decoration: const InputDecoration(labelText: 'Responsable'),
        items: [
          for (final r in widget.responsibles)
            DropdownMenuItem(value: r.$1, child: Text(r.$2)),
        ],
        onChanged: (v) => setState(() => _responsible = v),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _pickDate,
        icon: const Icon(Icons.event),
        label: Text('Fecha: ${_date.day}/${_date.month}/${_date.year}'),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            onPressed: ready ? _save : null,
            child: const Text('Guardar corral'),
          ),
          TextButton(
            onPressed: _saving ? null : () => setState(() => _editing = false),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label),
    trailing: Text(value),
  );
}
