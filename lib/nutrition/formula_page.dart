import 'package:material_ui/material_ui.dart';

import '../ui/field_action_bar.dart';
import '../ui/status_views.dart';
import 'formula_calculator.dart';

/// Pantalla para armar una fórmula, evaluarla localmente y comparar una
/// sustitución (MOB-032).
///
/// Todo lo que muestra es un borrador local: no guarda ni aprueba la fórmula.
/// Recibe los ingredientes y el perfil visibles para el rancho activo.
class FormulaPage extends StatefulWidget {
  const FormulaPage({super.key, required this.ingredients, this.profile});

  final List<NutritionIngredient> ingredients;
  final NutritionProfile? profile;

  @override
  State<FormulaPage> createState() => _FormulaPageState();
}

class _Row {
  _Row(this.ingredient) : percent = TextEditingController();

  NutritionIngredient? ingredient;
  final TextEditingController percent;
  final Key key = UniqueKey();
}

class _FormulaPageState extends State<FormulaPage> {
  final ScrollController _scroll = ScrollController();
  final List<_Row> _rows = [];
  FormulaEvaluation? _evaluation;
  NutritionIngredient? _substituteFrom;
  NutritionIngredient? _substituteTo;
  SubstitutionComparison? _comparison;

  @override
  void initState() {
    super.initState();
    _rows.add(_Row(null));
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final row in _rows) {
      row.percent.dispose();
    }
    super.dispose();
  }

  /// Interpreta «60», «60.5» o «60,5» como porcentaje.
  static double? _parsePercent(String text) {
    final value = double.tryParse(text.trim().replaceAll(',', '.'));
    if (value == null || !value.isFinite) return null;
    return value / 100;
  }

  List<FormulaLine>? _lines() {
    final lines = <FormulaLine>[];
    for (final row in _rows) {
      final fraction = _parsePercent(row.percent.text);
      if (row.ingredient == null || fraction == null) return null;
      lines.add(FormulaLine(row.ingredient!, fraction));
    }
    return lines;
  }

  void _changed() => setState(() {
    _evaluation = null;
    _comparison = null;
  });

  void _evaluate() {
    final lines = _lines();
    if (lines == null) return;
    setState(() {
      _evaluation = evaluateFormula(lines, profile: widget.profile);
      _comparison = null;
      _substituteFrom = null;
      _substituteTo = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _compare() {
    final evaluation = _evaluation;
    if (evaluation == null ||
        _substituteFrom == null ||
        _substituteTo == null) {
      return;
    }
    try {
      setState(() {
        _comparison = compareSubstitution(
          evaluation.lines,
          from: _substituteFrom!,
          to: _substituteTo!,
          profile: widget.profile,
        );
      });
    } on InvalidFormula {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ese ingrediente ya está en la fórmula. Elige otro para comparar.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines();
    final check = lines == null ? null : checkFormula(lines);
    return Scaffold(
      appBar: AppBar(title: const Text('Fórmula de alimento')),
      bottomNavigationBar: FieldActionBar(
        child: FilledButton.icon(
          onPressed: check != null && check.isValid ? _evaluate : null,
          icon: const Icon(Icons.calculate_outlined),
          label: const Text('Evaluar fórmula'),
        ),
      ),
      body: ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        children: [
          SectionHeading(
            _evaluation == null
                ? 'Preparar una mezcla'
                : 'Resultado de la mezcla',
            large: true,
          ),
          const SizedBox(height: 12),
          const StatusPanel(
            kind: StatusKind.info,
            title: 'Borrador de la mezcla',
            message:
                'Sirve para comparar mezclas. No es una dieta aprobada por un '
                'veterinario o asesor de nutrición y no se guarda.',
          ),
          if (widget.profile != null) ...[
            const SizedBox(height: 16),
            Text(
              'Perfil: ${widget.profile!.name}'
              '${widget.profile!.synthetic ? ' · Ejemplo sintético' : ''}',
            ),
          ],
          if (_evaluation != null) ...[
            const SizedBox(height: 16),
            _EvaluationView(evaluation: _evaluation!),
            const SizedBox(height: 12),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Comparar sustitución'),
              children: [_buildSubstitution(_evaluation!)],
            ),
            const Divider(),
          ],
          const SizedBox(height: 16),
          const SectionHeading('Ingredientes'),
          const SizedBox(height: 8),
          for (var i = 0; i < _rows.length; i++) _buildRow(i),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() => _rows.add(_Row(null)));
                _changed();
              },
              icon: const Icon(Icons.add),
              label: const Text('Agregar ingrediente'),
            ),
          ),
          const SizedBox(height: 8),
          _SumLine(check: check),
        ],
      ),
    );
  }

  Widget _buildRow(int index) {
    final row = _rows[index];
    return Padding(
      key: row.key,
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<NutritionIngredient>(
            initialValue: row.ingredient,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Ingrediente ${index + 1}',
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final ingredient in widget.ingredients)
                DropdownMenuItem(
                  value: ingredient,
                  child: Text(
                    _ingredientLabel(ingredient),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) {
              row.ingredient = value;
              _changed();
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: row.percent,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Porcentaje',
                    suffixText: '%',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => _changed(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Quitar ingrediente ${index + 1}',
                onPressed: _rows.length == 1
                    ? null
                    : () {
                        _rows.removeAt(index).percent.dispose();
                        _changed();
                      },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSubstitution(FormulaEvaluation evaluation) {
    final inFormula = [for (final l in evaluation.lines) l.ingredient];
    final candidates = [
      for (final i in widget.ingredients)
        if (!inFormula.any((f) => f.key == i.key)) i,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<NutritionIngredient>(
          key: ValueKey('from-${evaluation.hashCode}'),
          initialValue: _substituteFrom,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Cambiar',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final i in inFormula)
              DropdownMenuItem(value: i, child: Text(_ingredientLabel(i))),
          ],
          onChanged: (value) => setState(() {
            _substituteFrom = value;
            _comparison = null;
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<NutritionIngredient>(
          key: ValueKey('to-${evaluation.hashCode}'),
          initialValue: _substituteTo,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Por',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final i in candidates)
              DropdownMenuItem(value: i, child: Text(_ingredientLabel(i))),
          ],
          onChanged: (value) => setState(() {
            _substituteTo = value;
            _comparison = null;
          }),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _substituteFrom != null && _substituteTo != null
              ? _compare
              : null,
          child: const Text('Comparar'),
        ),
        if (_comparison != null) ...[
          const SizedBox(height: 16),
          _ComparisonView(comparison: _comparison!),
        ],
      ],
    );
  }
}

String _ingredientLabel(NutritionIngredient i) =>
    '${i.name} · v${i.version}${i.synthetic ? ' · sintético' : ''}';

/// Número con hasta [decimals] decimales, sin ceros sobrantes.
String formatNumber(double value, {int decimals = 2}) {
  var text = value.toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  return text == '-0' ? '0' : text;
}

String _money(double value) {
  final sign = value < 0 ? '−' : '';
  return '$sign${value.abs().toStringAsFixed(2)} MXN/kg';
}

class _SumLine extends StatelessWidget {
  const _SumLine({required this.check});

  final FormulaCheck? check;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final check = this.check;
    if (check == null) {
      return const Text(
        'Elige cada ingrediente y escribe su porcentaje para ver la suma.',
      );
    }
    final sum = formatNumber(check.sum * 100, decimals: 4);
    final String message;
    if (check.isValid) {
      message = 'Suma: $sum % · Base: alimento tal como se ofrece';
    } else if (check.problems.contains(FormulaProblem.repeated)) {
      message = 'Hay un ingrediente repetido. Usa cada uno una sola vez.';
    } else if (check.problems.contains(FormulaProblem.nonPositive)) {
      message = 'Cada porcentaje debe ser mayor que 0.';
    } else {
      message = 'Suma: $sum %. Debe sumar 100 % para evaluar.';
    }
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(
            check.isValid ? Icons.check_circle_outline : Icons.error_outline,
            color: check.isValid ? colors.primary : colors.error,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _EvaluationView extends StatelessWidget {
  const _EvaluationView({required this.evaluation});

  final FormulaEvaluation evaluation;

  @override
  Widget build(BuildContext context) {
    final e = evaluation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeading('Resultado'),
        const SizedBox(height: 8),
        _OverallBanner(result: e.overall),
        const SizedBox(height: 12),
        _ValueLine(
          'Materia seca de la mezcla',
          e.dryMatter == null ? null : formatNumber(e.dryMatter!, decimals: 4),
        ),
        _ValueLine(
          'Costo',
          e.costMxnPerKg == null ? null : _money(e.costMxnPerKg!),
        ),
        for (final r in e.limits) _LimitLine(result: r),
        if (e.usesSyntheticData)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Usa ejemplos sintéticos de pruebas. No describen una dieta real.',
            ),
          ),
      ],
    );
  }
}

class _OverallBanner extends StatelessWidget {
  const _OverallBanner({required this.result});

  final OverallResult result;

  @override
  Widget build(BuildContext context) => switch (result) {
    OverallResult.meets => const StatusPanel(
      kind: StatusKind.success,
      title: 'Cumple los límites del perfil',
      message:
          'Es un cumplimiento aritmético. No equivale a la aprobación de '
          'un profesional.',
    ),
    OverallResult.doesNotMeet => const StatusPanel(
      kind: StatusKind.warning,
      title: 'No cumple los límites del perfil',
      message: 'Revisa los nutrientes marcados abajo.',
    ),
    OverallResult.notEvaluable => const StatusPanel(
      kind: StatusKind.warning,
      title: 'No evaluable',
      message:
          'Falta un dato o un perfil para comparar. Un dato que falta no se '
          'cuenta como cero.',
    ),
  };
}

class _ValueLine extends StatelessWidget {
  const _ValueLine(this.label, this.value);

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value ?? 'Desconocido'),
      ],
    ),
  );
}

class _LimitLine extends StatelessWidget {
  const _LimitLine({required this.result});

  final LimitResult result;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final limit = result.limit;
    final range = [
      if (limit.min != null) 'mín. ${formatNumber(limit.min!)}',
      if (limit.max != null) 'máx. ${formatNumber(limit.max!)}',
    ].join(' · ');
    final (IconData icon, Color color, String status) = switch (result.status) {
      LimitStatus.meets => (
        Icons.check_circle_outline,
        colors.primary,
        'Cumple',
      ),
      LimitStatus.belowMin => (
        Icons.arrow_downward,
        colors.error,
        'Debajo del mínimo',
      ),
      LimitStatus.aboveMax => (
        Icons.arrow_upward,
        colors.error,
        'Arriba del máximo',
      ),
      LimitStatus.unknown => (Icons.help_outline, colors.outline, 'Sin dato'),
    };
    final value = result.value == null
        ? 'Desconocido'
        : '${formatNumber(result.value!)} ${limit.unit}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text('${limit.label}: $value\n$status ($range)')),
        ],
      ),
    );
  }
}

class _ComparisonView extends StatelessWidget {
  const _ComparisonView({required this.comparison});

  final SubstitutionComparison comparison;

  String _overall(OverallResult r) => switch (r) {
    OverallResult.meets => 'Cumple',
    OverallResult.doesNotMeet => 'No cumple',
    OverallResult.notEvaluable => 'No evaluable',
  };

  @override
  Widget build(BuildContext context) {
    final current = comparison.current;
    final proposal = comparison.proposal;
    final difference = comparison.costDifference;
    final rows = <(String, String, String)>[
      ('Resultado', _overall(current.overall), _overall(proposal.overall)),
      (
        'Costo',
        current.costMxnPerKg == null
            ? 'Desconocido'
            : _money(current.costMxnPerKg!),
        proposal.costMxnPerKg == null
            ? 'Desconocido'
            : _money(proposal.costMxnPerKg!),
      ),
      for (var i = 0; i < current.limits.length; i++)
        (
          current.limits[i].limit.label,
          current.limits[i].value == null
              ? 'Desconocido'
              : formatNumber(current.limits[i].value!),
          proposal.limits[i].value == null
              ? 'Desconocido'
              : formatNumber(proposal.limits[i].value!),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Table(
          columnWidths: const {
            0: FlexColumnWidth(3),
            1: FlexColumnWidth(2),
            2: FlexColumnWidth(2),
          },
          children: [
            const TableRow(
              children: [Text(''), Text('Actual'), Text('Propuesta')],
            ),
            for (final (label, a, b) in rows)
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(label),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(a),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(b),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          difference == null
              ? 'Diferencia de costo: desconocida, falta un precio.'
              : 'Diferencia de costo: ${_money(difference)}',
        ),
        const SizedBox(height: 4),
        const Text('La fórmula actual se conserva sin cambios.'),
      ],
    );
  }
}
