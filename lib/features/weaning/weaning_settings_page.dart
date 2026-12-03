import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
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
    final theme = Theme.of(context);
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
      appBar: AppBar(title: const Text('Destete')),
      bottomNavigationBar: canConfigure && !_saved
          ? FieldActionBar(
              child: FilledButton(
                onPressed: ready ? _apply : null,
                child: Text(
                  _saving
                      ? 'Guardando…'
                      : _applyExisting
                      ? 'Guardar para nuevas y existentes'
                      : 'Guardar para crías nuevas',
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            const SectionHeading('Referencia de destete', large: true),
            const SizedBox(height: 8),
            Text(
              '${_saved ? days ?? widget.currentDays : widget.currentDays} '
              'días desde el nacimiento',
              style: theme.textTheme.titleLarge,
            ),
            if (!_saved && widget.currentDays == initialReferenceDays)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('Referencia inicial del rancho.'),
              ),
            const SizedBox(height: 16),
            if (!canConfigure)
              const StatusPanel(
                kind: StatusKind.info,
                title: 'Solo consulta',
                message: 'La referencia la cambia el dueño o el encargado.',
              )
            else if (_saved)
              const StatusPanel(
                kind: StatusKind.success,
                title: 'Referencia guardada',
                message: 'Los destetes ya hechos no cambiaron.',
                liveRegion: true,
              )
            else ...[
              const Divider(height: 1),
              const SizedBox(height: 16),
              const SectionHeading('Cambiar referencia'),
              const SizedBox(height: 8),
              TextField(
                controller: _days,
                enabled: !_saving,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'Nueva referencia',
                  suffixText: 'días',
                  errorText: _days.text.trim().isNotEmpty && days == null
                      ? 'Escribe al menos un día, sin decimales.'
                      : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _reason,
                enabled: !_saving,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Motivo del cambio',
                  helperText: 'Escribe al menos 10 caracteres.',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              if (widget.allowExisting)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _applyExisting,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _applyExisting = value ?? false),
                  title: const Text('Aplicar también a crías existentes'),
                  subtitle: const Text(
                    'La referencia cambia para crías nuevas por defecto.',
                  ),
                ),
              if (_applyExisting && preview.isNotEmpty) ...[
                const SizedBox(height: 12),
                const SectionHeading('Fechas de referencia'),
                for (final row in preview) ...[
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(row.folio),
                    subtitle: Text(
                      'Antes: ${shortDay(row.before)}\n'
                      'Con el cambio: ${shortDay(row.after)}',
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 8),
              const Text('Los destetes ya hechos no cambian.'),
            ],
          ],
        ),
      ),
    );
  }
}
