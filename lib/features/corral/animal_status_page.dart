import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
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
    final colors = Theme.of(context).colorScheme;
    final canSave = _selected != null && _responsible != null && !_saving;
    return Scaffold(
      appBar: AppBar(title: const Text('Ubicación y estado')),
      bottomNavigationBar: canEdit && widget.online
          ? FieldActionBar(
              child: _editing
                  ? FilledButton(
                      onPressed: canSave ? _save : null,
                      child: const Text('Guardar corral'),
                    )
                  : FilledButton.icon(
                      onPressed: _startEditing,
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Cambiar corral'),
                    ),
              supporting: _editing
                  ? TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _editing = false),
                      child: const Text('Cancelar'),
                    )
                  : null,
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Folio ${widget.folio}'),
          const SizedBox(height: 8),
          ColoredBox(
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Corral actual'),
                  const SizedBox(height: 4),
                  SectionHeading(_corralName ?? 'Sin corral asignado'),
                ],
              ),
            ),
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
          else if (_editing) ...[
            const SectionHeading('Elegir ubicación'),
            const SizedBox(height: 8),
            ..._form(),
          ],
          const SizedBox(height: 16),
          const SectionHeading('Situación del ovino'),
          const SizedBox(height: 8),
          _Row('Inventario', d.inventory.label),
          _Row('Etapa', d.stageText),
          _Row('Sanidad', d.health.label),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Reproducción y lactancia'),
            children: [
              if (d.gestation != null) _Row('Gestación', d.gestation!.label),
              _Row('Aptitud reproductiva', d.aptitude.label),
              if (d.lactation != null) _Row('Lactancia', d.lactation!.label),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('La aptitud la determina el veterinario.'),
              ),
              if (d.lactation == Lactation.toConfirm)
                const Text(
                  'La lactancia está por confirmar porque no hay datos de destete.',
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _form() {
    final active = widget.corrals.where((c) => c.active).toList();
    return [
      DropdownButtonFormField<String>(
        initialValue: _selected,
        isExpanded: true,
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
        isExpanded: true,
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
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: ListTile(
      title: Text(value, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(label),
    ),
  );
}
