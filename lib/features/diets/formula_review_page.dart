/// Revisión de una versión de fórmula, su evaluación aritmética en el
/// servidor contra su perfil destino y su validación profesional en línea
/// (MOB-033; DOC-002 §1.6.8 `POST R/formula-evaluations/` y
/// `POST R/formulas/{id}/validate/`).
///
/// La validación solo se ofrece con `nutrition.validate`, una versión en
/// borrador, un perfil destino validado y vigente cuya fuente y vigencia se
/// ven, y una evaluación de esta misma versión que cumple todos los límites
/// del perfil (6.3: «Aprobación profesional solo si todas las restricciones
/// del perfil aplicable están evaluadas»).
library;

import 'package:material_ui/material_ui.dart';

import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import 'api_diet_service.dart' show formulaEvaluationsPath, formulaValidatePath;
import 'diet_evidence.dart';
import 'diet_grants.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'diet_widgets.dart';
import 'pending_diet_writes.dart';
import 'validation_form.dart';

String formulaValidationTarget(FormulaVersionView formula) =>
    'formula:${formula.key}';

String formulaEvaluationTarget(FormulaVersionView formula) =>
    'evaluation:${formula.key}';

/// Por qué no se puede validar [formula] con [evaluation] hoy; vacío si se
/// puede.
List<String> formulaValidationBlockers(
  FormulaVersionView formula,
  NutritionProfileView? profile,
  FormulaEvaluationView? evaluation,
  CalendarDate today,
) => [
  if (formula.status != NutritionStatus.draft)
    'Esta versión ya no es un borrador (${formula.status.label}). Una '
        'versión validada no se sobrescribe; para cambiarla se crea otra.',
  if (formula.profileKey == null)
    'La versión no indica su perfil destino.'
  else if (profile == null)
    'Su perfil destino no está en la lista que entregó el servidor.'
  else ...[
    if (profile.status != NutritionStatus.validated)
      'Su perfil destino no está validado por un profesional.',
    if (!profile.showsSourceAndValidity)
      'El servidor no entregó la fuente o la vigencia del perfil destino.',
    if (profile.showsSourceAndValidity && !profile.isCurrentOn(today))
      'Su perfil destino no está vigente hoy.',
    if (evaluation == null)
      'Primero evalúa esta versión contra su perfil destino.'
    else if (!evaluation.coversAllLimitsOf(profile))
      'La evaluación no confirma todos los límites y restricciones de ingredientes '
          'del perfil.',
  ],
];

class FormulaReviewPage extends StatefulWidget {
  const FormulaReviewPage({
    super.key,
    required this.account,
    required this.ranchId,
    required this.formula,
    required this.profile,
    this.ingredientNames = const {},
    required this.grants,
    required this.service,
    required this.writes,
    required this.today,
  });

  final Account account;
  final String ranchId;
  final FormulaVersionView formula;
  final NutritionProfileView? profile;
  final Map<String, String> ingredientNames;
  final DietGrants grants;
  final DietService service;
  final PendingDietWrites writes;
  final CalendarDate today;

  @override
  State<FormulaReviewPage> createState() => _FormulaReviewPageState();
}

class _FormulaReviewPageState extends State<FormulaReviewPage> {
  FormulaEvaluationView? _evaluation;
  bool _evaluating = false;
  bool _validating = false;
  bool _validated = false;
  DietNotice? _evaluationNotice;
  DietNotice? _validationNotice;

  FormulaVersionView get _formula => widget.formula;

  Future<void> _evaluate(NutritionProfileView profile) async {
    setState(() {
      _evaluating = true;
      _evaluationNotice = null;
      _evaluation = null;
    });
    final outcome = await widget.writes.submit(
      service: widget.service,
      accountId: widget.account.id,
      ranchId: widget.ranchId,
      kind: DietWriteKind.evaluation,
      target: formulaEvaluationTarget(_formula),
      label: 'Evaluación de la fórmula ${formulaTitle(_formula)}',
      path: formulaEvaluationsPath(widget.ranchId),
      content: {
        'formula_id': _formula.id,
        'formula_version': _formula.version,
        'perfil_id': profile.id,
        'perfil_version': profile.version,
      },
    );
    if (!mounted) return;
    setState(() {
      _evaluating = false;
      if (outcome is DietWriteApplied) {
        final parsed = outcome.data == null
            ? null
            : FormulaEvaluationView.tryParse(
                outcome.data,
                formula: _formula,
                profile: profile,
              );
        _evaluation = parsed;
        if (parsed == null) {
          _evaluationNotice = DietNotice(
            StatusKind.warning,
            outcome.data == null
                ? 'La evaluación quedó registrada, pero sus resultados no se '
                      'pueden consultar.'
                : 'El servidor respondió la evaluación de una forma que esta '
                      'versión no reconoce.',
            'Pide una evaluación nueva para ver sus resultados.',
          );
        }
      } else {
        _evaluationNotice = dietOutcomeNotice(outcome);
      }
    });
  }

  Future<void> _validate(String reason, String evidenceId) async {
    final evaluation = _evaluation!;
    setState(() {
      _validating = true;
      _validationNotice = null;
    });
    final outcome = await widget.writes.submit(
      service: widget.service,
      accountId: widget.account.id,
      ranchId: widget.ranchId,
      kind: DietWriteKind.formulaValidation,
      target: formulaValidationTarget(_formula),
      label: 'Validación de la fórmula ${formulaTitle(_formula)}',
      path: formulaValidatePath(widget.ranchId, _formula.id),
      content: {
        'base_version': _formula.version,
        'evaluation_id': evaluation.id,
        'evaluation_version': evaluation.version,
        'evidence_ids': [evidenceId],
        'motivo': reason,
      },
    );
    if (!mounted) return;
    setState(() {
      _validating = false;
      _validated = outcome is DietWriteApplied;
      _validationNotice =
          dietOutcomeNotice(outcome) ??
          const DietNotice(
            StatusKind.success,
            'El servidor registró la validación de esta versión.',
            'Al volver, la lista muestra el estado que guardó el servidor.',
          );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final formula = _formula;
    final profile = widget.profile;
    final writes = widget.writes;
    final loaded = writes.isLoaded(widget.account.id);
    final pendingEvaluation = writes.forTarget(
      widget.account.id,
      widget.ranchId,
      formulaEvaluationTarget(formula),
    );
    final pendingValidation = writes.forTarget(
      widget.account.id,
      widget.ranchId,
      formulaValidationTarget(formula),
    );
    final children = <Widget>[
      SectionHeading(formula.name, large: true),
      const SizedBox(height: 4),
      Text(
        'Versión ${formula.version}',
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 12),
      if (_validated && _validationNotice != null)
        _validationNotice!.panel()
      else
        StatusPanel(
          kind: switch (formula.status) {
            NutritionStatus.draft => StatusKind.warning,
            NutritionStatus.validated => StatusKind.success,
            NutritionStatus.inactive => StatusKind.info,
          },
          title: formula.status.label,
          message: switch (formula.status) {
            NutritionStatus.draft =>
              'Requiere validación profesional para poder asignarse.',
            NutritionStatus.validated =>
              validityLabel(formula.validFrom, formula.validUntil),
            NutritionStatus.inactive => 'La fórmula ya no está activa.',
          },
        ),
      const DietSectionTitle('Cantidad registrada'),
      DietFact(
        'Por ovino al día',
        formula.dailyKg == null
            ? 'No indicada'
            : '${formatDietNumber(formula.dailyKg!)} kg tal como se ofrece',
      ),
      const DietSectionTitle('Ingredientes'),
      Text('Proporciones en ${dietBaseLabel(formula.base)}'),
      const SizedBox(height: 8),
      if (formula.components.isEmpty) const Text('Sin ingredientes registrados.'),
      for (final component in formula.components) ...[
        const Divider(height: 1),
        DietFact(
          '${component.name ?? 'Ingrediente sin nombre'}, versión ${component.version}',
          '${formatDietNumber(component.fraction * 100, decimals: 4)} %',
        ),
      ],
      const DietSectionTitle('Perfil al que aplica'),
      if (formula.profileKey == null)
        const Text('La versión no indica su perfil destino.')
      else if (profile == null)
        const Text('No se pudo consultar el perfil de esta fórmula.')
      else ...[
        DietFact('Perfil', profileTitle(profile)),
        DietFact('Estado del perfil', profile.status.label),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: const Text('Fuente, vigencia y restricciones'),
          initiallyExpanded: widget.grants.canValidate,
          children: [
            DietFact('Fuente', profile.source ?? 'Sin dato'),
            DietFact(
              'Vigencia del perfil',
              validityLabel(profile.validFrom, profile.validUntil),
            ),
            ...restrictionFacts(profile, widget.ingredientNames),
          ],
        ),
        DietFact('Condición', profile.conditionLabel),
      ],
      if (formula.status != NutritionStatus.validated)
        DietFact('Vigencia', validityLabel(formula.validFrom, formula.validUntil)),
      if (DateTime.tryParse(formula.validatedAt ?? '') case final approved?)
        DietFact(
          'Validación registrada el',
          MaterialLocalizations.of(context).formatMediumDate(approved.toLocal()),
        ),
    ];

    if (widget.grants.canView && profile != null) {
      children.add(const DietSectionTitle('Comprobar límites del perfil'));
      if (pendingEvaluation != null) {
        children.add(
          const Text(
            'Hay una evaluación de esta versión sin resultado conocido. '
            'Reintenta desde «Pendientes de nutrición».',
          ),
        );
      } else {
        children.add(
          OutlinedButton.icon(
            onPressed: _evaluating || !loaded ? null : () => _evaluate(profile),
            icon: const Icon(Icons.calculate_outlined),
            label: Text(_evaluating ? 'Evaluando…' : 'Evaluar fórmula'),
          ),
        );
      }
      if (_evaluationNotice != null) children.add(_evaluationNotice!.panel());
      final evaluation = _evaluation;
      if (evaluation != null) children.addAll(_evaluationView(evaluation));
    }

    if (!_validated && _validationNotice != null) {
      children.add(_validationNotice!.panel());
    }
    if (widget.grants.canValidate) {
      children.add(const DietSectionTitle('Validación profesional'));
      children.add(
        ProfessionalValidationForm(
          blockers: [
            ...formulaValidationBlockers(
              formula,
              profile,
              _evaluation,
              widget.today,
            ),
            if (!loaded)
              'No se han podido leer las acciones guardadas en el teléfono.',
            if (pendingValidation != null)
              'Hay una validación de esta versión sin resultado conocido. '
                  'Reintenta desde «Pendientes de nutrición».',
            if (_validated) 'Ya se envió la validación de esta versión.',
          ],
          reviewedLabel:
              'Revisé los ingredientes, la evaluación, la fuente y la '
              'vigencia del perfil destino de esta versión.',
          summary: [
            'Fórmula: ${formulaTitle(formula)}',
            if (profile != null) 'Perfil destino: ${profileTitle(profile)}',
            if (profile != null) 'Fuente del perfil: ${profile.source}',
            if (profile != null)
              'Vigencia del perfil: '
                  '${validityLabel(profile.validFrom, profile.validUntil)}',
            'Evaluación: cumple los límites y restricciones del perfil.',
          ],
          buttonLabel: 'Validar esta versión',
          busy: _validating,
          document: formula.versionResourceId != null
              ? (
                  resourceId: formula.versionResourceId!,
                  purpose: DietReviewPurpose.formula,
                  accountId: widget.account.id,
                  ranchId: widget.ranchId,
                )
              : null,
          evidenceService: widget.service is DietReviewEvidenceService
              ? widget.service as DietReviewEvidenceService
              : null,
          onValidate: _validate,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Nutrición')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: children,
        ),
      ),
    );
  }

  List<Widget> _evaluationView(FormulaEvaluationView evaluation) => [
    const SizedBox(height: 8),
    StatusPanel(
      kind: evaluation.evaluable ? StatusKind.info : StatusKind.warning,
      title: evaluation.evaluable
          ? 'Resultados de la evaluación'
          : 'Faltan datos para evaluar',
      message:
          'Esta revisión de límites no equivale a una aprobación profesional.',
    ),
    for (final line in evaluation.lines)
      DietFact(
        '${line.nutrientCode} (${dietBaseLabel(line.base)}): '
            '${line.compliance.label}',
        '${line.value == null ? 'Valor desconocido' : '${formatDietNumber(line.value!, decimals: 4)} ${line.unit}'}'
            ' · límite ${limitRangeLabel(line.min, line.max, line.unit)}',
      ),
    if (evaluation.missingFields.contains('perfil.vigencia'))
      const Text('Revisa la vigencia del perfil.'),
    if (evaluation.missingFields.any((field) => field != 'perfil.vigencia'))
      const Text('Faltan datos para comprobar uno o más límites.'),
    DietFact(
      'Costo previsto por kg tal como se ofrece',
      evaluation.costMxnPerKg == null
          ? 'Desconocido'
          : '${evaluation.costMxnPerKg!.toStringAsFixed(2)} MXN '
                '(previsto, no gasto observado)',
    ),
  ];
}
