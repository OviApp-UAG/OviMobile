import 'package:material_ui/material_ui.dart';

import '../../session/ranch_day.dart';
import '../../session/session_controller.dart';
import 'evaluation_form.dart';

export '../../session/ranch_day.dart' show RanchToday;

enum EvaluationAccess { denied, historyOnly, professionalRegistration }

typedef EvaluationAuthorization = EvaluationAccess Function(
  ActiveSession session,
  EvaluationScope scope,
);

/// Isolated local preview. The caller supplies an animal scope, fictitious data
/// and an explicit authorization policy. This page does not persist or send data.
class EvaluationPreviewPage extends StatelessWidget {
  const EvaluationPreviewPage({
    super.key,
    required this.session,
    required this.scope,
    required this.authorization,
    required this.professionals,
    required this.ranchToday,
    this.examples = const [],
    this.authorizationChanges,
  });

  final SessionController session;
  final EvaluationScope scope;
  final EvaluationAuthorization authorization;
  final List<ScopedEvaluationProfessional> professionals;
  final RanchToday ranchToday;
  final List<ExampleEvaluation> examples;
  final Listenable? authorizationChanges;

  EvaluationAccess _access() {
    final active = session.state;
    if (active is! ActiveSession ||
        active.account.id != scope.accountId ||
        active.activeRanch?.id != scope.ranchId ||
        scope.animalId.isEmpty) {
      return EvaluationAccess.denied;
    }
    return authorization(active, scope);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Evaluación reproductiva')),
    body: AnimatedBuilder(
      animation: Listenable.merge([session, authorizationChanges]),
      builder: (context, _) {
        final access = _access();
        if (access == EvaluationAccess.denied) {
          return const Center(child: Text('Sin acceso a esta evaluación.'));
        }
        return _Preview(
          key: ValueKey((scope, session.state)),
          scope: scope,
          examples: examples,
          professionals: professionals,
          ranchToday: ranchToday,
          canRegister: access == EvaluationAccess.professionalRegistration,
          checkAccess: _access,
        );
      },
    ),
  );
}

class _Preview extends StatefulWidget {
  const _Preview({
    super.key,
    required this.scope,
    required this.examples,
    required this.professionals,
    required this.ranchToday,
    required this.canRegister,
    required this.checkAccess,
  });

  final EvaluationScope scope;
  final List<ExampleEvaluation> examples;
  final List<ScopedEvaluationProfessional> professionals;
  final RanchToday ranchToday;
  final bool canRegister;
  final EvaluationAccess Function() checkAccess;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _added = <ExampleEvaluation>[];
  bool _editing = false;

  @override
  void didUpdateWidget(covariant _Preview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canRegister ||
        professionalsForScope(widget.scope, widget.professionals).isEmpty) {
      _editing = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text('Datos de prueba. Los cambios solo duran en esta vista.'),
      if (widget.canRegister &&
          !_editing &&
          professionalsForScope(widget.scope, widget.professionals).isNotEmpty)
        FilledButton(
          onPressed: () {
            if (widget.checkAccess() ==
                EvaluationAccess.professionalRegistration) {
              setState(() => _editing = true);
            }
          },
          child: const Text('Registrar evaluación de prueba'),
        ),
      if (widget.canRegister &&
          professionalsForScope(widget.scope, widget.professionals).isEmpty)
        const Text('No hay profesionales autorizados en este ámbito.'),
      if (widget.canRegister && _editing)
        _CaptureForm(
          scope: widget.scope,
          professionals: widget.professionals,
          ranchToday: widget.ranchToday,
          onReview: (form, professional) {
            if (widget.checkAccess() !=
                EvaluationAccess.professionalRegistration) {
              return false;
            }
            setState(() {
              _added.insert(
                0,
                ExampleEvaluation(
                  scope: widget.scope,
                  date: form.date.trim(),
                  time: form.effectiveTime,
                  professional: professional,
                  result: form.result!,
                  protocol: form.protocol.trim(),
                  observations: form.observations.trim(),
                ),
              );
              _editing = false;
            });
            return true;
          },
        ),
      const SizedBox(height: 16),
      Text(
        'Historial de prueba',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      if (_added.isEmpty &&
          !widget.examples.any((entry) => entry.scope == widget.scope))
        const Text('No hay evaluaciones de prueba.'),
      for (final entry in [
        ..._added,
        ...widget.examples.where((entry) => entry.scope == widget.scope),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            minTileHeight: 56,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_note_outlined),
            title: Text('${entry.date} · ${entry.result.label}'),
            subtitle: Text(
              [
                ?entry.time,
                entry.professional.name,
                entry.protocol,
                entry.observations,
              ].join('\n'),
            ),
          ),
        ),
      const Divider(height: 1),
    ],
  );
}

class _CaptureForm extends StatefulWidget {
  const _CaptureForm({
    required this.scope,
    required this.professionals,
    required this.ranchToday,
    required this.onReview,
  });

  final EvaluationScope scope;

  final List<ScopedEvaluationProfessional> professionals;
  final RanchToday ranchToday;
  final bool Function(EvaluationForm, EvaluationProfessional) onReview;

  @override
  State<_CaptureForm> createState() => _CaptureFormState();
}

class _CaptureFormState extends State<_CaptureForm> {
  final _date = TextEditingController();
  final _time = TextEditingController();
  final _protocol = TextEditingController();
  final _observations = TextEditingController();
  String? _professionalId;
  EvaluationResult? _result;
  Map<EvaluationField, String> _errors = {};
  String? _reviewError;

  Iterable<EvaluationProfessional> get _eligibleProfessionals =>
      professionalsForScope(widget.scope, widget.professionals);

  @override
  void didUpdateWidget(covariant _CaptureForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_eligibleProfessionals.any((item) => item.id == _professionalId)) {
      _professionalId = null;
    }
  }

  @override
  void dispose() {
    for (final controller in [_date, _time, _protocol, _observations]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _review() {
    final form = EvaluationForm(
      date: _date.text,
      time: _time.text,
      professionalId: _professionalId,
      result: _result,
      protocol: _protocol.text,
      observations: _observations.text,
    );
    final errors = form.validate(
      widget.scope,
      widget.professionals,
      ranchToday: widget.ranchToday(widget.scope.ranchId),
    );
    setState(() {
      _errors = errors;
      _reviewError = null;
    });
    if (errors.isNotEmpty) return;
    final professional = _eligibleProfessionals.firstWhere(
      (item) => item.id == form.professionalId,
    );
    if (!widget.onReview(form, professional)) {
      setState(
        () => _reviewError = 'La facultad de registro ya no está disponible.',
      );
    }
  }

  Widget _textInput(
    EvaluationField field,
    String label,
    TextEditingController controller, {
    String? hint,
    int lines = 1,
    ValueChanged<String>? onChanged,
  }) => TextField(
    key: ValueKey(field),
    controller: controller,
    maxLines: lines,
    onChanged: onChanged,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      errorText: _errors[field],
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _textInput(
        EvaluationField.date,
        'Fecha efectiva',
        _date,
        hint: 'AAAA-MM-DD',
        onChanged: (value) {
          if (value.trim().length < 10 &&
              !_errors.containsKey(EvaluationField.date)) {
            return;
          }
          final error = EvaluationForm.dateError(
            value,
            widget.ranchToday(widget.scope.ranchId),
          );
          setState(() {
            if (error == null) {
              _errors.remove(EvaluationField.date);
            } else {
              _errors[EvaluationField.date] = error;
            }
          });
        },
      ),
      _textInput(
        EvaluationField.time,
        'Hora efectiva (opcional)',
        _time,
        hint: 'HH:MM:SSZ o HH:MM:SS±HH:MM',
      ),
      InputDecorator(
        decoration: InputDecoration(
          labelText: 'Profesional responsable',
          errorText: _errors[EvaluationField.professional],
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: const ValueKey(EvaluationField.professional),
            isExpanded: true,
            value:
                _eligibleProfessionals.any((item) => item.id == _professionalId)
                ? _professionalId
                : null,
            hint: const Text('Seleccionar profesional'),
            items: [
              for (final item in _eligibleProfessionals)
                DropdownMenuItem(value: item.id, child: Text(item.name)),
            ],
            onChanged: (value) => setState(() => _professionalId = value),
          ),
        ),
      ),
      InputDecorator(
        decoration: InputDecoration(
          labelText: 'Resultado profesional',
          errorText: _errors[EvaluationField.result],
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<EvaluationResult>(
            key: const ValueKey(EvaluationField.result),
            isExpanded: true,
            value: _result,
            hint: const Text('Seleccionar resultado'),
            items: [
              for (final result in EvaluationResult.values)
                DropdownMenuItem(value: result, child: Text(result.label)),
            ],
            onChanged: (value) => setState(() => _result = value),
          ),
        ),
      ),
      _textInput(
        EvaluationField.protocol,
        'Referencia del protocolo',
        _protocol,
      ),
      _textInput(
        EvaluationField.observations,
        'Observaciones',
        _observations,
        lines: 3,
      ),
      if (_reviewError case final error?) Text(error, semanticsLabel: error),
      const SizedBox(height: 16),
      OutlinedButton(
        onPressed: _review,
        child: const Text('Agregar al historial de prueba'),
      ),
    ],
  );
}
