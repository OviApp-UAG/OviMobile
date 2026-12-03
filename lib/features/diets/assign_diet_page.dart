/// Asignación de una dieta autorizada por condición o a un animal (MOB-033;
/// DOC-002 §1.6.8 `POST A/diet-assignments/`, reglas 6.3 y DOC-003).
///
/// - Solo se ofrecen versiones de fórmula validadas y vigentes cuyo perfil
///   destino (la condición) está validado y vigente.
/// - Nada viene elegido: la persona elige la versión y cada animal. «Por
///   condición» expande la selección a participantes explícitos (DOC-003:
///   «Selección por lote se expande a participantes explícitos»); cada
///   animal recibe su propia asignación con su propio `operation_id`.
/// - La cantidad diaria la escribe la persona; no se calcula ni se propone.
/// - Si el animal ya tiene en esas fechas una dieta de otra condición, se
///   advierte que compiten sin perfil combinado validado y no se asigna: no
///   se suman recomendaciones independientes.
library;

import 'package:material_ui/material_ui.dart';

import '../../session/session_models.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import '../animals/animal_display.dart' show describeStatusCode;
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import 'api_diet_service.dart' show dietAssignmentsPath;
import 'diet_animal_list.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'diet_widgets.dart';
import 'pending_diet_writes.dart';

/// Sexo, etapa, gestación e inventario de [animal], tal como los entrega el
/// servidor.
String dietAnimalSummary(AnimalRecord animal) => [
  animal.sex.label,
  if (animal.stageCode != null)
    'Etapa: ${describeStatusCode(animal.stage?.label, animal.stageCode!)}',
  if (animal.sex != AnimalSex.male)
    'Gestación: '
        '${describeStatusCode(animal.condition?.label, animal.conditionCode)}',
  'Inventario: '
      '${describeStatusCode(animal.inventory?.label, animal.inventoryCode)}',
].join(' · ');

String assignmentTarget(String animalId) =>
    'assignment:${animalId.toLowerCase()}';

/// Por qué [formula] no se puede asignar; vacío si se puede.
///
/// No exige que esté vigente hoy (se puede programar una asignación futura
/// dentro de su vigencia: lo revisa [assignmentPeriodProblems]), pero sí
/// que no haya vencido y que declare desde cuándo es vigente (duda en
/// docs/MOB-033.md).
List<String> formulaAssignBlockers(
  FormulaVersionView formula,
  NutritionProfileView? profile,
  CalendarDate today,
) => [
  if (formula.status != NutritionStatus.validated)
    'No está validada por un profesional.',
  if (formula.validFrom == null) 'No declara desde cuándo es vigente.',
  if (formula.validUntil != null && formula.validUntil!.isBefore(today))
    'Su vigencia ya terminó.',
  if (formula.profileKey == null)
    'No indica su perfil destino (la condición).'
  else if (profile == null)
    'Su perfil destino no es visible.'
  else ...[
    if (profile.status != NutritionStatus.validated)
      'Su perfil destino no está validado.',
    if (profile.validFrom == null)
      'Su perfil destino no declara desde cuándo es vigente.',
    if (profile.validUntil != null && profile.validUntil!.isBefore(today))
      'La vigencia de su perfil destino ya terminó.',
  ],
];

/// Problemas del periodo [start]–[end] para [formula] y su [profile].
List<String> assignmentPeriodProblems(
  FormulaVersionView formula,
  NutritionProfileView profile,
  CalendarDate start,
  CalendarDate? end,
) {
  final limits = [?formula.validUntil, ?profile.validUntil]..sort();
  final until = limits.isEmpty ? null : limits.first;
  return [
    if (end != null && end.isBefore(start))
      'La fecha de fin no puede ser anterior a la de inicio.',
    if (formula.validFrom != null && start.isBefore(formula.validFrom!))
      'La fórmula es vigente desde ${formula.validFrom}.',
    if (profile.validFrom != null && start.isBefore(profile.validFrom!))
      'El perfil es vigente desde ${profile.validFrom}.',
    if (until != null && end == null)
      'La versión es vigente hasta $until: indica una fecha de fin.',
    if (until != null && end != null && end.isAfter(until))
      'La fecha de fin no puede pasar de $until, fin de la vigencia.',
  ];
}

/// Revisión de un animal antes de asignarle [formula] en [start]–[end].
final class AnimalAssignmentCheck {
  const AnimalAssignmentCheck({required this.blockers, required this.notes});

  /// Impiden asignar a este animal.
  final List<String> blockers;

  /// Se informan, pero no impiden.
  final List<String> notes;
}

AnimalAssignmentCheck checkAnimalAssignment({
  required FormulaVersionView formula,
  required List<DietAssignmentView>? existing,
  required Map<String, FormulaVersionView> formulas,
  required Map<String, NutritionProfileView> profiles,
  required CalendarDate start,
  required CalendarDate? end,
  required bool hasPendingWrite,
}) {
  final blockers = <String>[];
  final notes = <String>[];
  if (hasPendingWrite) {
    blockers.add(
      'Tiene una asignación sin resultado conocido. Reintenta desde '
      '«Pendientes de nutrición».',
    );
  }
  if (existing == null) {
    blockers.add(
      'No se pudieron consultar sus dietas; no se asigna sin revisarlas.',
    );
    return AnimalAssignmentCheck(blockers: blockers, notes: notes);
  }
  for (final current in existing) {
    if (!current.overlaps(start, end)) continue;
    final other = formulas[current.formulaKey];
    final name = other == null
        ? 'una dieta de la versión ${current.formulaVersion} de otra fórmula'
        : formulaTitle(other);
    switch (current.status) {
      case DietAssignmentStatus.ended:
        continue;
      case DietAssignmentStatus.pendingReevaluation:
        notes.add(
          'Su dieta $name está pendiente de reevaluación. Esta asignación '
          'será la que la sustituya.',
        );
      case DietAssignmentStatus.active || DietAssignmentStatus.unknown:
        final otherProfile = other?.profileKey;
        if (otherProfile == null) {
          // Sin la fórmula o sin su perfil destino no se sabe la condición:
          // no se afirma que compiten, pero tampoco se asigna a ciegas.
          blockers.add(
            'Ya tiene $name en esas fechas y no se pudo comprobar su '
            'condición. Revísala antes de asignar otra.',
          );
        } else if (otherProfile != formula.profileKey) {
          final profile = profiles[otherProfile];
          blockers.add(
            'Ya tiene $name de otra condición'
            '${profile == null ? '' : ' (${profile.conditionLabel})'} en '
            'esas fechas. Las condiciones compiten y no hay un perfil '
            'combinado validado: requiere revisión profesional. No se suman '
            'dietas.',
          );
        } else {
          // Misma condición: es un ajuste (reglas 6.3: «ajuste individual
          // por personas autorizadas»). El servidor decide cómo queda la
          // anterior; no se bloquea.
          notes.add(
            'Ya tiene $name, de esta misma condición, en esas fechas. Esta '
            'asignación es un ajuste de esa dieta; el servidor no suma '
            'dietas.',
          );
        }
    }
  }
  return AnimalAssignmentCheck(blockers: blockers, notes: notes);
}

class AssignDietPage extends StatefulWidget {
  const AssignDietPage({
    super.key,
    required this.account,
    required this.membership,
    required this.service,
    required this.writes,
    required this.animals,
    required this.formulas,
    required this.profiles,
    required this.individual,
    required this.today,
  });

  final Account account;
  final RanchMembership membership;
  final DietService service;
  final PendingDietWrites writes;
  final AnimalService? animals;
  final List<FormulaVersionView> formulas;
  final Map<String, NutritionProfileView> profiles;

  /// `true`: un solo animal (ajuste individual); `false`: por condición.
  final bool individual;
  final DateTime Function() today;

  @override
  State<AssignDietPage> createState() => _AssignDietPageState();
}

class _AssignDietPageState extends State<AssignDietPage> {
  FormulaVersionView? _formula;
  final Map<String, AnimalRecord> _selected = {};
  final Map<String, DietListResult<DietAssignmentView>?> _existing = {};
  final TextEditingController _kg = TextEditingController();
  final TextEditingController _start = TextEditingController();
  final TextEditingController _end = TextEditingController();
  final TextEditingController _reason = TextEditingController();
  bool _showErrors = false;
  bool _sending = false;
  Map<String, DietWriteOutcome>? _results;

  String get _ranchId => widget.membership.ranch.id;
  CalendarDate get _today => CalendarDate.fromDateTime(widget.today());

  /// Versiones de fórmula de dietas actuales que no venían en la lista.
  final Map<String, FormulaVersionView> _extraFormulas = {};

  Map<String, FormulaVersionView> get _formulasByKey => {
    ..._extraFormulas,
    for (final formula in widget.formulas) formula.key: formula,
  };

  @override
  void dispose() {
    _kg.dispose();
    _start.dispose();
    _end.dispose();
    _reason.dispose();
    super.dispose();
  }

  NutritionProfileView? _profileOf(FormulaVersionView formula) =>
      formula.profileKey == null ? null : widget.profiles[formula.profileKey];

  Future<void> _toggle(AnimalRecord animal, bool selected) async {
    setState(() {
      if (widget.individual) _selected.clear();
      if (selected) {
        _selected[animal.id] = animal;
      } else {
        _selected.remove(animal.id);
      }
    });
    if (!selected || _existing[animal.id] is DietListLoaded) return;
    setState(() => _existing[animal.id] = null);
    final result = await widget.service.listAssignments(
      ranchId: _ranchId,
      animalId: animal.id,
    );
    if (result is DietListLoaded<DietAssignmentView>) {
      final known = _formulasByKey;
      for (final current in result.items) {
        if (known.containsKey(current.formulaKey)) continue;
        final fetched = await widget.service.fetchFormula(
          ranchId: _ranchId,
          formulaId: current.formulaId,
          version: current.formulaVersion,
        );
        if (fetched != null) _extraFormulas[fetched.key] = fetched;
      }
    }
    if (mounted) setState(() => _existing[animal.id] = result);
  }

  CalendarDate? get _startDate => CalendarDate.tryParse(_start.text.trim());

  CalendarDate? get _endDate =>
      _end.text.trim().isEmpty ? null : CalendarDate.tryParse(_end.text.trim());

  bool get _endInvalid => _end.text.trim().isNotEmpty && _endDate == null;

  AnimalAssignmentCheck? _check(String animalId) {
    final formula = _formula;
    final start = _startDate;
    if (formula == null || start == null || _endInvalid) return null;
    final existing = _existing[animalId];
    if (existing == null) return null;
    return checkAnimalAssignment(
      formula: formula,
      existing: existing is DietListLoaded<DietAssignmentView>
          ? existing.items
          : null,
      formulas: _formulasByKey,
      profiles: widget.profiles,
      start: start,
      end: _endDate,
      hasPendingWrite:
          widget.writes.forTarget(
            widget.account.id,
            _ranchId,
            assignmentTarget(animalId),
          ) !=
          null,
    );
  }

  List<String> _formProblems() {
    final formula = _formula;
    final start = _startDate;
    return [
      if (formula == null) 'Elige la versión de fórmula.',
      if (_selected.isEmpty)
        widget.individual ? 'Elige el animal.' : 'Elige al menos un animal.',
      if (parseDailyKg(_kg.text) == null)
        'Escribe la cantidad diaria en kg: un número mayor que cero con hasta '
            '6 decimales.',
      if (start == null) 'Escribe la fecha de inicio como AAAA-MM-DD.',
      if (_endInvalid)
        'Escribe la fecha de fin como AAAA-MM-DD o déjala vacía.',
      if (formula != null && start != null && !_endInvalid)
        ...assignmentPeriodProblems(
          formula,
          _profileOf(formula)!,
          start,
          _endDate,
        ),
      ?dietReasonProblem(_reason.text),
      for (final animal in _selected.values)
        if (_check(animal.id) == null)
          'Espera a que se consulten las dietas del folio ${animal.folio}.'
        else if (_check(animal.id)!.blockers.isNotEmpty)
          'Quita de la selección el folio ${animal.folio}: requiere revisión.',
    ];
  }

  Future<void> _review() async {
    final problems = _formProblems();
    if (problems.isNotEmpty) {
      setState(() => _showErrors = true);
      return;
    }
    final formula = _formula!;
    final profile = _profileOf(formula)!;
    final kg = parseDailyKg(_kg.text)!;
    final start = _startDate!;
    final end = _endDate;
    final reason = _reason.text.trim();
    final animals = _selected.values.toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirma la asignación'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Fórmula: ${formulaTitle(formula)}'),
              Text('Condición: ${profile.conditionLabel}'),
              Text(
                'Cantidad diaria por animal: ${formatDietNumber(kg)} kg tal '
                'como se ofrece',
              ),
              Text('Periodo: ${validityLabel(start, end)}'),
              Text('Motivo: $reason'),
              const SizedBox(height: 8),
              Text(
                animals.length == 1
                    ? 'Animal: folio ${animals.single.folio}'
                    : '${animals.length} animales, cada uno con su propia '
                          'asignación:',
              ),
              if (animals.length > 1)
                for (final animal in animals) Text('· Folio ${animal.folio}'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Asignar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _sending = true;
      _results = {};
    });
    for (final animal in animals) {
      final outcome = await widget.writes.submit(
        service: widget.service,
        accountId: widget.account.id,
        ranchId: _ranchId,
        kind: DietWriteKind.assignment,
        target: assignmentTarget(animal.id),
        label:
            'Asignación de ${formulaTitle(formula)} al folio ${animal.folio}',
        path: dietAssignmentsPath(_ranchId, animal.id),
        content: {
          'formula_id': formula.id,
          'formula_version': formula.version,
          'cantidad_diaria_kg': kg,
          'fecha_inicio': start.toWire(),
          'fecha_fin': ?end?.toWire(),
          'motivo': reason,
        },
      );
      // Si la pantalla se cerró por un cambio de sesión, no se envía nada
      // más en nombre de esta cuenta: los animales siguientes no llegaron a
      // tener operación (docs/MOB-033.md, «Límites»).
      if (!mounted) return;
      setState(() => _results![animal.id] = outcome);
    }
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.individual
        ? 'Asignar a un animal'
        : 'Asignar por condición';
    // Mientras se envían las asignaciones confirmadas no se sale con «Atrás».
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: _results == null ? _form() : _resultView(),
                ),
              ),
              if (_results == null)
                FieldActionBar(
                  child: FilledButton.icon(
                    onPressed: _sending || !widget.writes.isLoaded(widget.account.id)
                        ? null
                        : _review,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text('Revisar y confirmar'),
                  ),
                  supporting: Text(
                    '${_selected.length} ${_selected.length == 1 ? 'ovino elegido' : 'ovinos elegidos'}',
                    textAlign: TextAlign.center,
                  ),
                )
              else if (!_sending)
                FieldActionBar(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Volver a dietas'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _resultView() {
    final results = _results!;
    return [
      if (_sending) const LoadingView(label: 'Enviando asignaciones…'),
      for (final MapEntry(key: id, value: outcome) in results.entries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child:
              (dietOutcomeNotice(outcome) ??
                      DietNotice(
                        StatusKind.success,
                        'Folio ${_selected[id]?.folio}: asignación registrada.',
                        'Se envió la versión ${_formula?.version} de la '
                            'fórmula elegida.',
                      ))
                  .panel(),
        ),
    ];
  }

  List<Widget> _form() {
    final today = _today;
    final assignable = <FormulaVersionView>[];
    var excluded = 0;
    for (final formula in widget.formulas) {
      if (formulaAssignBlockers(formula, _profileOf(formula), today).isEmpty) {
        assignable.add(formula);
      } else {
        excluded++;
      }
    }
    final formula = _formula;
    final profile = formula == null ? null : _profileOf(formula);
    final problems = _showErrors ? _formProblems() : const <String>[];
    return [
      const SectionHeading('Fórmula autorizada', large: true),
      const SizedBox(height: 8),
      if (assignable.isEmpty)
        const StatusPanel(
          kind: StatusKind.empty,
          title: 'No hay versiones que se puedan asignar.',
          message:
              'Solo se asignan versiones validadas por un profesional y '
              'vigentes, con un perfil destino validado y vigente.',
        ),
      for (final option in assignable)
        CheckboxListTile(
          value: _formula?.key == option.key,
          onChanged: (value) =>
              setState(() => _formula = value == true ? option : null),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(formulaTitle(option)),
          subtitle: Text(
            'Condición: ${_profileOf(option)!.conditionLabel}\n'
            '${validityLabel(option.validFrom, option.validUntil)}',
          ),
          isThreeLine: true,
        ),
      if (excluded > 0)
        Text(
          '$excluded versiones no se ofrecen porque no están validadas, '
          'vigentes o con perfil destino validado.',
        ),
      if (formula != null && profile != null) ...[
        DietFact('Perfil destino', profileTitle(profile)),
        DietFact('Fuente del perfil', profile.source ?? 'No entregada'),
        if (formula.dailyKg != null)
          DietFact(
            'Cantidad diaria registrada en la versión validada',
            '${formatDietNumber(formula.dailyKg!)} kg tal como se ofrece '
                '(dato de la fórmula; no se copia a la asignación)',
          ),
      ],
      const DietSectionTitle('Cantidad y vigencia'),
      const Text('Indica la cantidad. La app no calcula la ración.'),
      const SizedBox(height: 8),
      _field(
        _kg,
        'Cantidad diaria por animal (kg tal como se ofrece)',
        keyboard: const TextInputType.numberWithOptions(decimal: true),
      ),
      _field(_start, 'Fecha de inicio (AAAA-MM-DD)'),
      _field(_end, 'Fecha de fin (AAAA-MM-DD, opcional)'),
      _field(_reason, 'Motivo de la asignación', lines: 3),
      DietSectionTitle(
        widget.individual ? 'Ovino' : 'Ovinos de esta condición',
      ),
      for (final animal in _selected.values) _selectedAnimal(animal),
      DietAnimalList(
        ranchId: _ranchId,
        animals: widget.animals,
        itemBuilder: (context, animal) => CheckboxListTile(
          value: _selected.containsKey(animal.id),
          onChanged: _sending
              ? null
              : (value) => _toggle(animal, value ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('Folio ${animal.folio}'),
          // Datos para que la persona compruebe la condición; no se filtra
          // ni se elige por ella.
          subtitle: Text(dietAnimalSummary(animal)),
        ),
      ),
      const SizedBox(height: 12),
      if (problems.isNotEmpty)
        StatusPanel(
          kind: StatusKind.error,
          title: 'Revisa la asignación.',
          message: problems.join('\n'),
          liveRegion: true,
        ),
    ];
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    TextInputType? keyboard,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      keyboardType: keyboard,
      minLines: lines,
      maxLines: lines,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  Widget _selectedAnimal(AnimalRecord animal) {
    final existing = _existing[animal.id];
    final check = _check(animal.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Folio ${animal.folio}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            switch (existing) {
              null => const LoadingView(label: 'Consultando sus dietas…'),
              DietListLoaded(:final items) => DietAssignmentsList(
                assignments: items,
                formulas: _formulasByKey,
                profiles: widget.profiles,
              ),
              _ => dietListProblem(
                existing,
                withheldTitle: 'No puedes consultar sus dietas.',
                onRetry: () {
                  _existing.remove(animal.id);
                  _toggle(animal, true);
                },
              ),
            },
            if (check != null && check.blockers.isNotEmpty)
              StatusPanel(
                kind: StatusKind.warning,
                title: 'Requiere revisión antes de asignar.',
                message: check.blockers.join('\n'),
              ),
            if (check != null && check.notes.isNotEmpty)
              StatusPanel(
                kind: StatusKind.info,
                title: 'Antes de asignar',
                message: check.notes.join('\n'),
              ),
            if (check == null && existing is DietListLoaded)
              const Text(
                'Escribe la fecha de inicio para revisar si se cruza con sus '
                'dietas.',
              ),
          ],
        ),
      ),
    );
  }
}
