import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import 'exits.dart';

/// Venta externa, donación, sacrificio o extravío (MOB-036).
///
/// En línea, porque el dueño confirma la salida. No está en el menú.
class ExitPage extends StatefulWidget {
  const ExitPage({
    super.key,
    required this.animalId,
    required this.animalVersion,
    required this.folio,
    required this.permissions,
    required this.responsibles,
    required this.onSave,
    this.healthAlerts = const [],
    this.today,
    this.allowedTypes = const {...ExitType.values},
    this.allowDateSelection = true,
    this.minReasonLength = 3,
  });

  final String animalId;
  final int animalVersion;
  final String folio;
  final Set<String> permissions;
  final List<(String, String)> responsibles;
  final Future<void> Function(ExitDraft draft) onSave;

  /// Avisos sanitarios vigentes (retiros, tratamientos) que hay que reconocer.
  final List<String> healthAlerts;
  final DateTime Function()? today;
  final Set<ExitType> allowedTypes;
  final bool allowDateSelection;
  final int minReasonLength;

  @override
  State<ExitPage> createState() => _ExitPageState();
}

class _ExitPageState extends State<ExitPage> {
  final _reason = TextEditingController();
  final _recipient = TextEditingController();
  final _destination = TextEditingController();
  ExitType? _type;
  late DateTime _date = _today();
  String? _responsible;
  final Set<String> _acknowledged = {};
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
    _reason.dispose();
    _recipient.dispose();
    _destination.dispose();
    super.dispose();
  }

  bool get _ready =>
      _type != null &&
      _responsible != null &&
      _reason.text.trim().length >= widget.minReasonLength &&
      (!_type!.hasRecipient || _recipient.text.trim().length >= 2) &&
      (_type != ExitType.slaughter || _destination.text.trim().length != 1) &&
      (_type == ExitType.lost ||
          _acknowledged.length == widget.healthAlerts.length) &&
      !_saving;

  Future<void> _save() async {
    final destination = _destination.text.trim();
    setState(() => _saving = true);
    try {
      await widget.onSave(
        ExitDraft(
          animalId: widget.animalId,
          animalVersion: widget.animalVersion,
          type: _type!,
          date: _date,
          reason: _reason.text.trim(),
          responsibleId: _responsible!,
          recipient: _type!.hasRecipient ? _recipient.text.trim() : null,
          destination: _type == ExitType.slaughter && destination.isNotEmpty
              ? destination
              : null,
          acknowledgedAlerts: _type == ExitType.lost
              ? const []
              : List.of(widget.healthAlerts),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo registrar. Intenta de nuevo.'),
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
    final allowed = widget.permissions.contains(movementPermission);
    return Scaffold(
      appBar: AppBar(title: const Text('Salida del rancho')),
      bottomNavigationBar: allowed && !_saved
          ? FieldActionBar(
              child: FilledButton(
                onPressed: _ready ? _save : null,
                child: const Text('Registrar salida'),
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
              title: 'No puedes registrar salidas.',
              message: 'La salida la confirma el dueño del rancho.',
            )
          else if (_saved)
            StatusPanel(
              kind: StatusKind.success,
              title: '${_type!.label} registrada.',
              message: _type == ExitType.lost
                  ? 'Queda como Extravío reportado, aparte del stock. No cuenta '
                        'como muerte.'
                  : 'La ficha y su historia se conservan.',
            )
          else ...[
            const SectionHeading('Datos de la salida'),
            const SizedBox(height: 10),
            ..._form(),
          ],
          const SizedBox(height: 16),
          const ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Alcance del registro'),
            children: [
              Text(
                'Este registro no sustituye el certificado de movilización '
                'ni la autorización sanitaria.',
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _form() => [
    DropdownButtonFormField<ExitType>(
      initialValue: _type,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Tipo de salida'),
      items: [
        for (final t in ExitType.values.where(widget.allowedTypes.contains))
          DropdownMenuItem(value: t, child: Text(t.label)),
      ],
      onChanged: (v) => setState(() {
        _type = v;
        _acknowledged.clear();
      }),
    ),
    if (_type == ExitType.lost)
      const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'Un extravío se muestra aparte del stock y no se cuenta como muerte. '
          'Después se marca Recuperado o Cierre.',
        ),
      ),
    const SizedBox(height: 12),
    OutlinedButton.icon(
      onPressed: widget.allowDateSelection
          ? () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(2000),
                lastDate: _today(),
              );
              if (picked != null && mounted) setState(() => _date = picked);
            }
          : null,
      icon: const Icon(Icons.event),
      label: Text('Fecha: ${shortDay(_date)}'),
    ),
    const SizedBox(height: 12),
    if (_type?.hasRecipient ?? false) ...[
      TextField(
        controller: _recipient,
        decoration: const InputDecoration(
          labelText: 'Quién lo recibe',
          helperText: 'No se le crea una cuenta.',
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
    ],
    if (_type == ExitType.slaughter) ...[
      TextField(
        controller: _destination,
        decoration: const InputDecoration(labelText: 'Destino (opcional)'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
    ],
    TextField(
      controller: _reason,
      decoration: const InputDecoration(labelText: 'Motivo'),
      onChanged: (_) => setState(() {}),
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
    if (_type != null &&
        _type != ExitType.lost &&
        widget.healthAlerts.isNotEmpty) ...[
      const SizedBox(height: 12),
      const SectionHeading('Avisos sanitarios'),
      for (final alert in widget.healthAlerts)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _acknowledged.contains(alert),
          onChanged: (v) => setState(
            () => v == true
                ? _acknowledged.add(alert)
                : _acknowledged.remove(alert),
          ),
          title: Text(alert),
        ),
      const Text('Reconocer el aviso no lo vuelve apto ni autorizado.'),
    ],
  ];
}
