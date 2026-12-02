import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
import 'weaning.dart';

/// Días de referencia para el destete y vista previa (MOB-029).
///
/// En línea: la vista previa y la confirmación las resuelve la API
/// (`weaning-settings/previews/` y `apply/`).
class WeaningSettingsPage extends StatefulWidget {
  const WeaningSettingsPage({
    super.key,
    required this.currentDays,
    required this.calves,
    required this.permissions,
    required this.onApply,
    this.allowExisting = true,
  });

  final int currentDays;
  final List<WeaningCandidate> calves;
  final Set<String> permissions;
  final bool allowExisting;
  final Future<void> Function(int days, bool applyExisting, String reason)
  onApply;

  @override
  State<WeaningSettingsPage> createState() => _WeaningSettingsPageState();
}

class _WeaningSettingsPageState extends State<WeaningSettingsPage> {
  final _days = TextEditingController();
  final _reason = TextEditingController();
  bool _applyExisting = false;
  bool _saving = false;
  bool _saved = false;

  @override
  void dispose() {
    _days.dispose();
    _reason.dispose();
    super.dispose();
  }

  int? get _newDays {
    final n = int.tryParse(_days.text.trim());
    return n != null && n >= 1 ? n : null;
  }

  Future<void> _apply() async {
    setState(() => _saving = true);
    try {
      await widget.onApply(_newDays!, _applyExisting, _reason.text.trim());
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo guardar. Intenta de nuevo.')),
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
    final canConfigure = widget.permissions.contains(
      weaningConfigurePermission,
    );
    final days = _newDays;
    final preview = days == null || days == widget.currentDays
        ? const <PreviewRow>[]
        : previewReference(widget.calves, days);
    final ready =
        days != null &&
        days != widget.currentDays &&
        _reason.text.trim().length >= 10 &&
        !_saving;
    return Scaffold(
      appBar: AppBar(title: const Text('Referencia de destete')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Hoy: ${widget.currentDays} días desde el nacimiento',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (widget.currentDays == initialReferenceDays)
            const Text('Es la referencia inicial de OviApp.'),
          const SizedBox(height: 16),
          if (!canConfigure)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Solo consulta.',
              message: 'La referencia la cambia el dueño o el encargado.',
            )
          else if (_saved)
            const StatusPanel(
              kind: StatusKind.success,
              title: 'Referencia guardada.',
              message: 'Los destetes ya hechos no cambiaron.',
            )
          else ...[
            TextField(
              controller: _days,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Días nuevos'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              decoration: const InputDecoration(labelText: 'Motivo'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            if (widget.allowExisting)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _applyExisting,
                onChanged: (v) => setState(() => _applyExisting = v ?? false),
                title: const Text('Aplicar también a las crías que ya tengo'),
                subtitle: const Text(
                  'Si no lo marcas, solo cambia para crías nuevas.',
                ),
              ),
            if (_applyExisting && preview.isNotEmpty) ...[
              const SectionHeading('Vista previa'),
              for (final row in preview)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.folio),
                  subtitle: Text(
                    '${shortDay(row.before)} → ${shortDay(row.after)}',
                  ),
                ),
            ],
            const SizedBox(height: 8),
            const Text('Los destetes ya hechos no cambian.'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: ready ? _apply : null,
              child: Text(
                _applyExisting
                    ? 'Confirmar para nuevas y existentes'
                    : 'Guardar para crías nuevas',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
