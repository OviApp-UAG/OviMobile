/// Piezas de pantalla compartidas por MOB-033.
library;

import 'package:material_ui/material_ui.dart';

import '../../api/user_messages.dart';
import '../../ui/status_views.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'pending_diet_writes.dart';

/// Aviso a mostrar tras una acción.
final class DietNotice {
  const DietNotice(this.kind, this.title, this.message, {this.reference});

  final StatusKind kind;
  final String title;
  final String message;
  final String? reference;

  factory DietNotice.fromMessage(
    StatusKind kind,
    UserMessage message, {
    String? reference,
  }) => DietNotice(kind, message.title, message.action, reference: reference);

  Widget panel() => StatusPanel(
    kind: kind,
    title: title,
    message: message,
    supportReference: reference,
    liveRegion: true,
  );
}

/// Aviso de un resultado que no es «aplicada» (esa la explica cada
/// pantalla, porque sabe qué cambió).
DietNotice? dietOutcomeNotice(DietWriteOutcome outcome) {
  switch (outcome) {
    case DietWriteApplied():
      return null;
    case DietWriteUnderReview():
      return const DietNotice(
        StatusKind.info,
        'El servidor recibió la acción para revisión.',
        'Todavía no está aplicada. Consulta la lista más tarde.',
      );
    case DietWriteRefused(
      :final message,
      :final details,
      :final serverMessage,
      :final supportReference,
    ):
      final reasons = [
        for (final detail in details) detail.message,
        if (details.isEmpty && serverMessage != null) serverMessage,
      ];
      return DietNotice(
        StatusKind.error,
        'El servidor no aplicó la acción. ${message.title}',
        [message.action, ...reasons].join('\n'),
        reference: supportReference,
      );
    case DietWriteKept(:final message, :final write):
      return DietNotice(
        StatusKind.warning,
        write.state == DietWriteState.notProcessed
            ? 'El servidor no procesó la acción. ${message.title}'
            : 'No se sabe si el servidor aplicó la acción. ${message.title}',
        '${message.action}\nQueda guardada en «Pendientes de nutrición» con '
        'los mismos datos; al reintentar se consulta primero si llegó.',
        reference: write.supportReference,
      );
    case DietWriteNotSaved():
      return DietNotice.fromMessage(StatusKind.error, dietNotSavedMessage);
  }
}

/// Un dato con su etiqueta, legible con lector de pantalla.
class DietFact extends StatelessWidget {
  const DietFact(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelMedium),
            Text(value, style: theme.textTheme.bodyLarge),
          ],
        ),
      ),
    );
  }
}

/// Encabezado de sección.
class DietSectionTitle extends StatelessWidget {
  const DietSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

/// Estado de una escritura conservada, con su único botón: «Reintentar».
class PendingDietWriteCard extends StatelessWidget {
  const PendingDietWriteCard({
    super.key,
    required this.write,
    required this.sending,
    required this.onRetry,
  });

  final DietWrite write;
  final bool sending;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final state = sending
        ? 'Enviando…'
        : write.state == DietWriteState.notProcessed
        ? 'El servidor no la procesó; se puede reenviar igual.'
        : 'No se sabe si el servidor la aplicó.';
    final message = write.lastMessage;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(write.label, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(state),
            if (message != null) Text('${message.title} ${message.action}'),
            if (write.supportReference != null)
              Text(
                'Referencia para soporte: ${write.supportReference}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: sending ? null : onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Aviso de una lista que no se pudo cargar.
Widget dietListProblem<T>(
  DietListResult<T> result, {
  required String withheldTitle,
  required VoidCallback onRetry,
}) => switch (result) {
  DietListLoaded() => const SizedBox.shrink(),
  DietListWithheld(:final supportReference) => StatusPanel(
    kind: StatusKind.info,
    title: withheldTitle,
    message:
        'El servidor no la entrega a tu cuenta en este rancho. Si la '
        'necesitas, pide al dueño la concesión de consulta nutricional.',
    supportReference: supportReference,
  ),
  DietListFailed(:final message, :final supportReference) => StatusPanel(
    kind: StatusKind.error,
    title: message.title,
    message: message.action,
    supportReference: supportReference,
    actionLabel: 'Reintentar',
    actionIcon: Icons.refresh,
    onAction: onRetry,
  ),
};

/// Restricciones de ingredientes de [profile], con el nombre de cada
/// ingrediente si se conoce.
List<Widget> restrictionFacts(
  NutritionProfileView profile,
  Map<String, String> names,
) => [
  const DietSectionTitle('Restricciones de ingredientes'),
  if (profile.restrictions.isEmpty) const Text('Sin restricciones.'),
  for (final restriction in profile.restrictions)
    DietFact(
      names[restriction.ingredientId.toLowerCase()] ??
          'Ingrediente que no se puede ver',
      'Fracción tal como se ofrece ${restriction.rangeLabel}',
    ),
];

/// Texto de una versión de fórmula: «Nombre, versión 2».
String formulaTitle(FormulaVersionView formula) =>
    '${formula.name}, versión ${formula.version}';

/// Texto de una versión de perfil: «Nombre, versión 1».
String profileTitle(NutritionProfileView profile) =>
    '${profile.name}, versión ${profile.version}';

/// Las asignaciones de un animal, con la versión de la fórmula que conservan.
///
/// Una asignación pendiente de reevaluación se muestra como tal, con la
/// cantidad que ya tenía: la aplicación no propone otra.
class DietAssignmentsList extends StatelessWidget {
  const DietAssignmentsList({
    super.key,
    required this.assignments,
    required this.formulas,
    required this.profiles,
  });

  final List<DietAssignmentView> assignments;
  final Map<String, FormulaVersionView> formulas;
  final Map<String, NutritionProfileView> profiles;

  @override
  Widget build(BuildContext context) {
    if (assignments.isEmpty) {
      return const Text('Sin dietas asignadas.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final assignment in assignments)
          _AssignmentTile(
            assignment: assignment,
            formula: formulas[assignment.formulaKey],
            profiles: profiles,
          ),
      ],
    );
  }
}

class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile({
    required this.assignment,
    required this.formula,
    required this.profiles,
  });

  final DietAssignmentView assignment;
  final FormulaVersionView? formula;
  final Map<String, NutritionProfileView> profiles;

  @override
  Widget build(BuildContext context) {
    final formula = this.formula;
    final profile = formula?.profileKey == null
        ? null
        : profiles[formula!.profileKey];
    final pending =
        assignment.status == DietAssignmentStatus.pendingReevaluation;
    final title = formula == null
        ? 'Fórmula no visible, versión ${assignment.formulaVersion}'
        : formulaTitle(formula);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            Text('Estado: ${assignment.status.label}'),
            if (profile != null) Text('Condición: ${profile.conditionLabel}'),
            Text(
              'Cantidad diaria registrada: '
              '${formatDietNumber(assignment.dailyKg)} kg tal como se ofrece',
            ),
            Text(validityLabel(assignment.startDate, assignment.endDate)),
            if (pending) ...[
              const SizedBox(height: 8),
              const StatusPanel(
                kind: StatusKind.warning,
                title: 'Pendiente de reevaluación',
                message:
                    'Hubo un cambio clínico o de etapa. Se conserva esta '
                    'dieta y su cantidad registrada hasta que una persona '
                    'autorizada asigne otra. La aplicación no calcula una '
                    'cantidad nueva.',
              ),
            ],
          ],
        ),
      ),
    );
  }
}
