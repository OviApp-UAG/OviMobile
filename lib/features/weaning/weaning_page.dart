import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import 'weaning.dart';

typedef WeaningSave = Future<void> Function(
  List<WeaningChoice> choices,
  DateTime date,
  String responsibleId,
);

/// Confirmar el destete de las crías elegidas de una madre (MOB-029).
///
/// Guarda en la cola cifrada (`WEANING_CREATE`), así funciona sin red. No
/// está en el menú: recibe crías, corrales y la acción por constructor.
class WeaningPage extends StatefulWidget {
  const WeaningPage({
    super.key,
    required this.motherFolio,
    required this.calves,
    required this.corrals,
    required this.responsibles,
    required this.permissions,
    required this.onSave,
    this.alerts = const [],
    this.onSilence,
    this.today,
    this.online = false,
  });

  final String motherFolio;
  final List<WeaningCandidate> calves;

  /// (id, nombre) de los corrales activos.
  final List<(String, String)> corrals;
  final List<(String, String)> responsibles;
  final Set<String> permissions;
  final WeaningSave onSave;
  final List<WeaningAlert> alerts;
  final Future<void> Function(WeaningAlert alert)? onSilence;
  final DateTime Function()? today;
  final bool online;

  @override
  State<WeaningPage> createState() => _WeaningPageState();
}

class _CalfForm {
  bool selected = false;
  bool noWeight = false;
  final weight = TextEditingController();
  final reason = TextEditingController();

  void dispose() {
    weight.dispose();
    reason.dispose();
  }
}

class _WeaningPageState extends State<WeaningPage> {
  late final Map<String, _CalfForm> _forms = {
    for (final c in widget.calves.where((c) => c.nursing))
      c.animalId: _CalfForm(),
  };
  late DateTime _date = _today();
  String? _corral;
  String? _responsible;
  bool _saving = false;
  List<WeaningCandidate>? _after;
  late final Set<String> _silenced = {};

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
    for (final f in _forms.values) {
      f.dispose();
    }
    super.dispose();
  }

  double? _parseKg(String text) {
    final clean = text.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,4}(\.\d{1,2})?$').hasMatch(clean)) return null;
    final value = double.parse(clean);
    return value < 0.01 ? null : value;
  }

  List<WeaningChoice>? _choices() {
    final result = <WeaningChoice>[];
    for (final calf in widget.calves.where((c) => c.nursing)) {
      final form = _forms[calf.animalId]!;
      if (!form.selected) continue;
      final choice = WeaningChoice(
        animalId: calf.animalId,
        version: calf.version,
        weightKg: form.noWeight ? null : _parseKg(form.weight.text),
        noWeightReason: form.noWeight ? form.reason.text.trim() : null,
        corralId: _corral,
      );
      if (!choice.complete ||
          widget.online &&
              choice.weightKg == null &&
              (choice.noWeightReason?.length ?? 0) < 10) {
        return null;
      }
      result.add(choice);
    }
    return result.isEmpty || result.length > 100 ? null : result;
  }

  Future<void> _save() async {
    final choices = _choices()!;
    setState(() => _saving = true);
    try {
      await widget.onSave(choices, _date, _responsible!);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.online
                ? 'El destete sigue sin confirmar. Puedes reintentar.'
                : 'No se pudo guardar en el teléfono. Tus datos siguen aquí.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    final weaned = {for (final c in choices) c.animalId};
    setState(() {
      _saving = false;
      _after = [
        for (final c in widget.calves)
          weaned.contains(c.animalId)
              ? WeaningCandidate(
                  animalId: c.animalId,
                  folio: c.folio,
                  version: c.version,
                  birth: c.birth,
                  alive: c.alive,
                  weaned: true,
                )
              : c,
      ];
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: _today(),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final canCapture = widget.permissions.contains(weaningCapturePermission);
    final calves = _after ?? widget.calves;
    final capturing = canCapture && _after == null && _forms.isNotEmpty;
    final selected = _forms.values.where((form) => form.selected).length;
    final colors = Theme.of(context).colorScheme;
    final alerts = _alerts();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.online
              ? 'Destetes pendientes'
              : 'Destete · ${widget.motherFolio}',
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                if (!widget.online) ...[
                  SectionHeading('Madre · ${widget.motherFolio}', large: true),
                  _Row('Lactancia', motherCycle(calves).label),
                  const Text(
                    'La lactancia termina al destetar a todas las crías activas.',
                  ),
                  const SizedBox(height: 16),
                ],
                if (!canCapture)
                  const StatusPanel(
                    kind: StatusKind.info,
                    title: 'Solo consulta',
                    message: 'Pide permiso al responsable del rancho para capturar.',
                  )
                else if (_after != null)
                  StatusPanel(
                    kind: widget.online ? StatusKind.success : StatusKind.info,
                    title: widget.online
                        ? 'Destete confirmado'
                        : 'Destete guardado en el teléfono',
                    message: widget.online
                        ? 'Quedó registrado el destete de las crías elegidas.'
                        : 'Se enviará cuando haya conexión.',
                    liveRegion: true,
                  )
                else
                  ..._form(),
                if (alerts.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Avisos de destete'),
                    children: alerts,
                  ),
                ],
              ],
            ),
          ),
          if (capturing)
            FieldActionBar(
              child: FilledButton(
                onPressed: _choices() != null && _responsible != null && !_saving
                    ? _save
                    : null,
                child: Text(_saving ? 'Guardando…' : 'Guardar destete'),
              ),
              supporting: Text(
                selected == 1 ? '1 cría elegida' : '$selected crías elegidas',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _alerts() {
    final visible = widget.alerts.where((a) => !_silenced.contains(a.id));
    if (visible.isEmpty) return const [];
    return [
      for (final alert in visible)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_outlined),
          title: Text('${alert.folio}: ${alert.moment.label}'),
          subtitle: Text('Fecha prevista ${shortDay(alert.expectedDate)}'),
          trailing: widget.onSilence == null
              ? null
              : TextButton(
                  onPressed: () async {
                    await widget.onSilence!(alert);
                    if (mounted) setState(() => _silenced.add(alert.id));
                  },
                  child: const Text('Silenciar'),
                ),
        ),
      const Text('Silenciar un aviso no registra el destete.'),
      const SizedBox(height: 16),
    ];
  }

  List<Widget> _form() {
    final nursing = widget.calves.where((c) => c.nursing).toList();
    if (nursing.isEmpty) {
      return const [
        StatusPanel(
          kind: StatusKind.empty,
          title: 'No hay crías lactantes.',
          message: 'Todas ya se destetaron o requieren revisión.',
        ),
      ];
    }
    return [
      const SectionHeading('Crías que se destetan'),
      for (final calf in nursing) ..._calf(calf),
      const SizedBox(height: 20),
      const SectionHeading('Datos del destete'),
      const SizedBox(height: 8),
      DropdownButtonFormField<String?>(
        initialValue: _corral,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Corral destino'),
        items: [
          const DropdownMenuItem<String?>(
            value: null,
            child: Text('Sin corral asignado'),
          ),
          for (final c in widget.corrals)
            DropdownMenuItem<String?>(value: c.$1, child: Text(c.$2)),
        ],
        onChanged: (v) => setState(() => _corral = v),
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
        label: Text('Fecha real: ${shortDay(_date)}'),
      ),
    ];
  }

  List<Widget> _calf(WeaningCandidate calf) {
    final form = _forms[calf.animalId]!;
    return [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: form.selected,
        onChanged: (v) => setState(() => form.selected = v ?? false),
        title: Text(calf.folio),
        subtitle: Text('Prevista ${shortDay(calf.expectedDate)}'),
      ),
      if (form.selected)
        Padding(
          padding: const EdgeInsets.only(left: 16, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: form.noWeight,
                onChanged: (v) => setState(() => form.noWeight = v),
                title: const Text('No se pesó'),
              ),
              if (form.noWeight)
                TextField(
                  key: ValueKey('motivo-${calf.animalId}'),
                  controller: form.reason,
                  decoration: const InputDecoration(
                    labelText: 'Motivo de no tener peso',
                  ),
                  onChanged: (_) => setState(() {}),
                )
              else
                TextField(
                  key: ValueKey('peso-${calf.animalId}'),
                  controller: form.weight,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Peso (kg)'),
                  onChanged: (_) => setState(() {}),
                ),
            ],
          ),
        ),
      const Divider(height: 1),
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
    trailing: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Text(value, textAlign: TextAlign.end),
    ),
  );
}
