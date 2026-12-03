import 'package:material_ui/material_ui.dart';

import '../ui/field_action_bar.dart';
import '../ui/status_views.dart';
import 'weight_capture.dart';
import 'weight_rules.dart';

/// Persona que puede figurar como responsable de la medición.
final class WeightResponsible {
  const WeightResponsible(this.id, this.name);

  final String id;
  final String name;
}

/// Resultado de pedir una corrección en línea.
enum CorrectionOutcome { applied, noConnection, rejected }

/// Pesos e hitos de un animal (MOB-028).
///
/// Registrar guarda en el teléfono mediante [onSave] (cola cifrada), así que
/// funciona sin red. Corregir es en línea y solo aparece con [canCorrect].
class WeightPage extends StatefulWidget {
  const WeightPage({
    super.key,
    required this.animalId,
    required this.folio,
    required this.records,
    required this.responsibles,
    required this.onSave,
    this.birthDate,
    this.canCapture = true,
    this.canCorrect = false,
    this.onCorrect,
    this.today,
  });

  final String animalId;
  final String folio;

  /// Fecha de nacimiento exacta; `null` si se desconoce o solo hay edad estimada.
  final DateTime? birthDate;
  final List<WeightRecord> records;
  final List<WeightResponsible> responsibles;
  final bool canCapture;
  final bool canCorrect;
  final Future<void> Function(WeightDraft draft) onSave;
  final Future<CorrectionOutcome> Function(
    WeightRecord record,
    double kg,
    String reason,
  )?
  onCorrect;
  final DateTime Function()? today;

  @override
  State<WeightPage> createState() => _WeightPageState();
}

class _WeightPageState extends State<WeightPage> {
  late List<WeightRecord> _records = [...widget.records];
  final _kg = TextEditingController();
  late DateTime _date = _today();
  WeightMilestone? _milestone;
  WeightResponsible? _responsible;
  String? _kgError;
  bool _saving = false;

  DateTime _today() {
    final now = (widget.today ?? DateTime.now)();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    if (widget.responsibles.length == 1) {
      _responsible = widget.responsibles.first;
    }
  }

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: widget.birthDate ?? DateTime(2000),
      lastDate: _today(),
      helpText: 'Fecha en que se pesó',
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    final parsed = parseWeightKg(_kg.text);
    if (parsed is InvalidWeight) {
      setState(() => _kgError = parsed.message);
      return;
    }
    final kg = (parsed as ValidWeight).kg;
    final responsible = _responsible;
    if (responsible == null) return;

    setState(() {
      _kgError = null;
      _saving = true;
    });
    final draft = WeightDraft(
      animalId: widget.animalId,
      date: _date,
      kg: kg,
      responsibleId: responsible.id,
      milestone: _milestone,
    );
    try {
      await widget.onSave(draft);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _snack(
        'No se pudo guardar en el teléfono. Tu captura sigue en pantalla.',
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _records = [
        WeightRecord(
          id: 'local-${_records.length}',
          date: _date,
          kg: kg,
          responsibleName: responsible.name,
          milestone: _milestone,
          pendingOnDevice: true,
        ),
        ..._records,
      ];
      _kg.clear();
      _milestone = null;
    });
    _snack('Peso guardado en el teléfono. Se enviará cuando haya conexión.');
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _correct(WeightRecord record) async {
    final result = await showDialog<(double, String)>(
      context: context,
      builder: (_) => _CorrectionDialog(record: record),
    );
    if (result == null || widget.onCorrect == null) return;
    final outcome = await widget.onCorrect!(record, result.$1, result.$2);
    if (!mounted) return;
    switch (outcome) {
      case CorrectionOutcome.applied:
        setState(() {
          _records = [
            for (final r in _records)
              if (r.id == record.id)
                WeightRecord(
                  id: r.id,
                  date: r.date,
                  kg: result.$1,
                  responsibleName: r.responsibleName,
                  milestone: r.milestone,
                  version: r.version + 1,
                  previous: [...r.previous, r],
                )
              else
                r,
          ];
        });
        _snack('Corrección guardada. El valor anterior queda en el historial.');
      case CorrectionOutcome.noConnection:
        _snack('Corregir necesita conexión. Intenta cuando tengas señal.');
      case CorrectionOutcome.rejected:
        _snack('No se pudo corregir. Revisa que tengas permiso.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [..._records]..sort((a, b) => b.date.compareTo(a.date));
    return Scaffold(
      appBar: AppBar(title: const Text('Pesos')),
      bottomNavigationBar: widget.canCapture
          ? FieldActionBar(
              child: FilledButton(
                onPressed: _saving || _responsible == null ? null : _save,
                child: Text(_saving ? 'Guardando…' : 'Guardar peso'),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionHeading('Folio ${widget.folio}', large: true),
          const SizedBox(height: 16),
          if (widget.canCapture) ...[
            const SectionHeading('Registrar peso'),
            const SizedBox(height: 12),
            _buildForm(),
            const SizedBox(height: 24),
          ],
          const SectionHeading('Pesos anteriores'),
          const SizedBox(height: 8),
          if (sorted.isEmpty)
            const StatusPanel(
              kind: StatusKind.empty,
              title: 'Sin pesos registrados.',
              message: 'Cuando registres un peso aparecerá aquí con su fecha.',
            )
          else
            for (final r in sorted) ...[
              _RecordTile(
                record: r,
                onCorrect: widget.canCorrect && !r.pendingOnDevice
                    ? () => _correct(r)
                    : null,
              ),
              const Divider(height: 1),
            ],
          const SizedBox(height: 12),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Pesos por edad'),
            children: [
              for (final m in WeightMilestone.values)
                _MilestoneLine(
                  selectMilestone(_records, m, birthDate: widget.birthDate),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _kg,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          style: Theme.of(context).textTheme.headlineSmall,
          decoration: InputDecoration(
            labelText: 'Peso',
            suffixText: 'kg',
            errorText: _kgError,
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _pickDate,
          icon: const Icon(Icons.event),
          label: Text('Pesado el ${formatDate(_date)}'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<WeightMilestone?>(
          key: ValueKey('hito-${_records.length}'),
          initialValue: _milestone,
          isExpanded: true,
          itemHeight: null,
          decoration: const InputDecoration(
            labelText: 'Peso de referencia (opcional)',
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('Sin referencia')),
            for (final m in WeightMilestone.values)
              DropdownMenuItem(value: m, child: Text(m.label)),
          ],
          onChanged: (value) => setState(() => _milestone = value),
        ),
        if (widget.responsibles.length == 1)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Responsable: ${_responsible?.name ?? ''}'),
          )
        else ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<WeightResponsible>(
            initialValue: _responsible,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(labelText: 'Responsable'),
            items: [
              for (final p in widget.responsibles)
                DropdownMenuItem(value: p, child: Text(p.name)),
            ],
            onChanged: (value) => setState(() => _responsible = value),
          ),
        ],
      ],
    );
  }
}

class _MilestoneLine extends StatelessWidget {
  const _MilestoneLine(this.selection);

  final MilestoneSelection selection;

  @override
  Widget build(BuildContext context) {
    final label = selection.milestone.label;
    final String text = switch (selection) {
      MilestoneFound(:final record, :final targetDate, :final distanceDays) =>
        targetDate == null
            ? '${formatKg(record.kg)} · ${formatDate(record.date)}'
            : '${formatKg(record.kg)} · ${formatDate(record.date)} · '
                  '${distanceDays == 0 ? 'el día del hito' : 'a $distanceDays ${distanceDays == 1 ? 'día' : 'días'} del hito'}',
      MilestoneMissing(:final targetDate) when targetDate != null =>
        'Sin medición entre ${formatDate(targetDate.subtract(Duration(days: selection.milestone.windowDays!)))} '
            'y ${formatDate(targetDate.add(Duration(days: selection.milestone.windowDays!)))}',
      MilestoneMissing() => 'Sin medición registrada',
      MilestoneNeedsBirthDate() =>
        'No se calcula: falta la fecha de nacimiento exacta',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(text),
    );
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({required this.record, this.onCorrect});

  final WeightRecord record;
  final VoidCallback? onCorrect;

  @override
  Widget build(BuildContext context) {
    final details = [
      formatDate(record.date),
      if (record.milestone != null) record.milestone!.label,
      'Responsable: ${record.responsibleName}',
      if (record.pendingOnDevice) 'En el teléfono, sin enviar',
      if (record.previous.isNotEmpty)
        'Corregido. Antes: '
            '${record.previous.map((p) => formatKg(p.kg)).join(', ')}',
    ];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        record.pendingOnDevice
            ? Icons.cloud_upload_outlined
            : Icons.scale_outlined,
      ),
      title: Text(formatKg(record.kg)),
      subtitle: Text(details.join('\n')),
      trailing: onCorrect == null
          ? null
          : TextButton(onPressed: onCorrect, child: const Text('Corregir')),
    );
  }
}

class _CorrectionDialog extends StatefulWidget {
  const _CorrectionDialog({required this.record});

  final WeightRecord record;

  @override
  State<_CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<_CorrectionDialog> {
  late final _kg = TextEditingController(
    text: widget.record.kg.toStringAsFixed(2),
  );
  final _reason = TextEditingController();
  String? _kgError;
  String? _reasonError;

  @override
  void dispose() {
    _kg.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final parsed = parseWeightKg(_kg.text);
    final reason = _reason.text.trim();
    setState(() {
      _kgError = parsed is InvalidWeight ? parsed.message : null;
      _reasonError = reason.isEmpty
          ? 'Escribe el motivo de la corrección.'
          : null;
    });
    if (parsed is ValidWeight && reason.isNotEmpty) {
      Navigator.of(context).pop((parsed.kg, reason));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Corregir peso del ${formatDate(widget.record.date)}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _kg,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Peso correcto',
            suffixText: 'kg',
            errorText: _kgError,
          ),
        ),
        TextField(
          controller: _reason,
          decoration: InputDecoration(
            labelText: 'Motivo',
            errorText: _reasonError,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _confirm, child: const Text('Corregir')),
    ],
  );
}
