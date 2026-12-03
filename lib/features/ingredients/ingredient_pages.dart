import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import 'ingredients.dart';

/// Versiones de un ingrediente con sus faltantes visibles (MOB-031).
///
/// En línea; no está en el menú. Recibe versiones y acciones por constructor.
class IngredientVersionsPage extends StatelessWidget {
  const IngredientVersionsPage({
    super.key,
    required this.versions,
    required this.permissions,
    this.isProfessional = false,
    required this.onNewVersion,
    this.onValidate,
  });

  /// De la más antigua a la vigente.
  final List<IngredientVersion> versions;
  final Set<String> permissions;
  final bool isProfessional;
  final Future<void> Function(IngredientDraft draft) onNewVersion;
  final Future<void> Function(IngredientVersion version)? onValidate;

  @override
  Widget build(BuildContext context) {
    final current = versions.last;
    final canManage = permissions.contains(nutritionManagePermission);
    final canValidate =
        onValidate != null &&
        isProfessional &&
        permissions.contains(nutritionValidatePermission);
    return Scaffold(
      appBar: AppBar(title: Text(current.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeading('Precios y análisis', large: true),
          const SizedBox(height: 8),
          if (canManage)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Nueva versión'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => IngredientFormPage(
                      base: current,
                      onSubmit: onNewVersion,
                    ),
                  ),
                ),
              ),
            )
          else
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Solo consulta.',
              message:
                  'Los precios y análisis los registra el dueño o encargado.',
            ),
          const SizedBox(height: 12),
          for (final v in versions.reversed) ...[
            _VersionSection(
              version: v,
              current: identical(v, current),
              canValidate: canValidate,
              onValidate: onValidate,
            ),
            const Divider(height: 1),
          ],
          const SizedBox(height: 8),
          Text(
            'Un precio nuevo no cambia los costos ya calculados: cada cálculo '
            'usa la versión de su fecha.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _VersionSection extends StatelessWidget {
  const _VersionSection({
    required this.version,
    required this.current,
    required this.canValidate,
    required this.onValidate,
  });

  final IngredientVersion version;
  final bool current;
  final bool canValidate;
  final Future<void> Function(IngredientVersion version)? onValidate;

  @override
  Widget build(BuildContext context) {
    final v = version;
    final analysis = v.analysis;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Versión ${v.version} · ${v.status.label}'
              '${current ? ' · más reciente' : ''}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Compra: ${v.purchaseUnit} = '
            '${v.kgPerUnit.toStringAsFixed(2)} kg',
          ),
          Text(
            'Precio fresco: '
            '${unknownOr(v.priceMxnKg, (p) => '\$${p.toStringAsFixed(2)} MXN/kg')}',
          ),
          Text(
            'Materia seca: '
            '${unknownOr(v.dryMatter, (d) => '${(d * 100).toStringAsFixed(1)} %')}',
          ),
          if (analysis == null)
            const Text('Análisis: Desconocido')
          else if (analysis.isEmpty)
            const Text('Análisis: sin nutrientes registrados')
          else
            for (final n in analysis)
              Text(
                '${n.code}: ${n.value} ${n.unit} '
                '(${n.base == 'DM' ? 'materia seca' : 'tal como se ofrece'})',
              ),
          Text('Fuente: ${v.source}, ${shortDay(v.sourceDate)}'),
          if (v.status == IngredientStatus.validated)
            const Text('Validado por profesional. No se edita.'),
          if (canValidate && v.canBeValidated) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => onValidate!(v),
              child: const Text('Validar análisis'),
            ),
          ],
        ],
      ),
    );
  }
}

class _NutrientRow {
  _NutrientRow({String code = '', String value = ''})
    : code = TextEditingController(text: code),
      value = TextEditingController(text: value);

  final TextEditingController code;
  final TextEditingController value;
  String unit = nutrientUnits.first;
  String base = 'DM';

  void dispose() {
    code.dispose();
    value.dispose();
  }
}

/// Alta de ingrediente o versión nueva (MOB-031).
class IngredientFormPage extends StatefulWidget {
  const IngredientFormPage({
    super.key,
    required this.onSubmit,
    this.base,
    this.today,
  });

  /// Versión de la que parte una versión nueva; `null` para un alta.
  final IngredientVersion? base;
  final Future<void> Function(IngredientDraft draft) onSubmit;
  final DateTime Function()? today;

  @override
  State<IngredientFormPage> createState() => _IngredientFormPageState();
}

class _IngredientFormPageState extends State<IngredientFormPage> {
  late final _name = TextEditingController(text: widget.base?.name);
  late final _unit = TextEditingController(text: widget.base?.purchaseUnit);
  late final _kg = TextEditingController(
    text: widget.base?.kgPerUnit.toString(),
  );
  late final _price = TextEditingController(
    text: widget.base?.priceMxnKg?.toString(),
  );
  late final _dryMatter = TextEditingController(
    text: widget.base?.dryMatter?.toString(),
  );
  late final _source = TextEditingController(text: widget.base?.source);
  final _reason = TextEditingController();
  late DateTime _sourceDate = _today();
  late final List<_NutrientRow> _rows = [
    for (final n in widget.base?.analysis ?? const <NutrientValue>[])
      _NutrientRow(code: n.code, value: n.value.toString())
        ..unit = n.unit
        ..base = n.base,
  ];
  bool _saving = false;
  bool _saved = false;

  DateTime _today() {
    final n = (widget.today ?? DateTime.now)();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void dispose() {
    for (final c in [_name, _unit, _kg, _price, _dryMatter, _source, _reason]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  bool get _isNewVersion => widget.base != null;

  String? _error() {
    if (_name.text.trim().length < 2) return 'Escribe el nombre.';
    if (_unit.text.trim().isEmpty) return 'Escribe la unidad de compra.';
    final kg = parseOptional(_kg.text);
    if (kg == null || kg <= 0) return 'Indica cuántos kg trae la unidad.';
    final price = parseOptional(_price.text);
    if (_price.text.trim().isNotEmpty && (price == null || price < 0)) {
      return 'El precio no es válido.';
    }
    final dm = parseOptional(_dryMatter.text);
    if (_dryMatter.text.trim().isNotEmpty &&
        (dm == null || dm <= 0 || dm > 1)) {
      return 'La materia seca va de 0 a 1 (por ejemplo 0.90).';
    }
    for (final r in _rows) {
      final value = parseOptional(r.value.text);
      if (r.code.text.trim().isEmpty || value == null || value < 0) {
        return 'Completa cada nutriente o quítalo.';
      }
    }
    if (_source.text.trim().length < 2) return 'Escribe la fuente.';
    if (_isNewVersion && _reason.text.trim().length < 10) {
      return 'Escribe el motivo de la versión nueva.';
    }
    return null;
  }

  Future<void> _submit() async {
    final draft = IngredientDraft(
      name: _name.text.trim(),
      purchaseUnit: _unit.text.trim(),
      kgPerUnit: parseOptional(_kg.text)!,
      priceMxnKg: parseOptional(_price.text),
      dryMatter: parseOptional(_dryMatter.text),
      analysis: _rows.isEmpty
          ? (widget.base?.analysis == null ? null : const [])
          : [
              for (final r in _rows)
                NutrientValue(
                  code: r.code.text.trim().toUpperCase(),
                  value: parseOptional(r.value.text)!,
                  unit: r.unit,
                  base: r.base,
                ),
            ],
      sourceDate: _sourceDate,
      source: _source.text.trim(),
      reason: _isNewVersion ? _reason.text.trim() : null,
    );
    setState(() => _saving = true);
    try {
      await widget.onSubmit(draft);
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

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _sourceDate,
      firstDate: DateTime(2000),
      lastDate: _today(),
    );
    if (picked != null) setState(() => _sourceDate = picked);
  }

  Widget _field(TextEditingController c, String label, {bool number = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(labelText: label),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final error = _error();
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNewVersion ? 'Nueva versión' : 'Nuevo ingrediente'),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: _saved
                  ? [
                      const StatusPanel(
                        kind: StatusKind.success,
                        title: 'Guardado como borrador.',
                        message: 'Un profesional puede validar el análisis.',
                ),
              ]
            : [
                _field(_name, 'Nombre'),
                const SectionHeading('Presentación y precio'),
                _field(_unit, 'Unidad de compra (por ejemplo, costal)'),
                _field(_kg, 'Kg por unidad', number: true),
                _field(_price, 'MXN por kg tal como se ofrece', number: true),
                const SectionHeading('Materia seca'),
                _field(_dryMatter, 'Fracción de 0 a 1', number: true),
                const Text('Si no lo sabes, déjalo vacío: queda Desconocido.'),
                const SizedBox(height: 12),
                const SectionHeading('Análisis'),
                for (final (i, r) in _rows.indexed) _nutrient(i, r),
                TextButton.icon(
                  onPressed: () => setState(() => _rows.add(_NutrientRow())),
                  icon: const Icon(Icons.add),
                  label: const Text('Agregar nutriente'),
                ),
                const SectionHeading('Fuente y vigencia'),
                _field(_source, 'Fuente (laboratorio, proveedor, tabla)'),
                OutlinedButton.icon(
                  onPressed: _pickDate,
                  icon: const Icon(Icons.event),
                  label: Text('Desde: ${shortDay(_sourceDate)}'),
                ),
                const SizedBox(height: 12),
                if (_isNewVersion)
                  _field(_reason, 'Motivo de la versión nueva'),
                if (error != null)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
          if (!_saved)
            FieldActionBar(
              child: FilledButton(
                onPressed: error == null && !_saving ? _submit : null,
                child: Text(_saving ? 'Guardando…' : 'Guardar borrador'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _nutrient(int index, _NutrientRow r) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          TextField(
            key: ValueKey('nutriente-$index'),
            controller: r.code,
            decoration: const InputDecoration(labelText: 'Nutriente'),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: ValueKey('valor-$index'),
            controller: r.value,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Valor'),
            onChanged: (_) => setState(() {}),
          ),
          DropdownButtonFormField<String>(
            initialValue: r.unit,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Unidad'),
            items: [
              for (final u in nutrientUnits)
                DropdownMenuItem(value: u, child: Text(u)),
            ],
            onChanged: (v) => setState(() => r.unit = v!),
          ),
          DropdownButtonFormField<String>(
            initialValue: r.base,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Base'),
            items: [
              for (final b in nutrientBases)
                DropdownMenuItem(value: b.$1, child: Text(b.$2)),
            ],
            onChanged: (v) => setState(() => r.base = v!),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() => _rows.removeAt(index).dispose()),
              child: const Text('Quitar'),
            ),
          ),
        ],
      ),
    ),
  );
}
