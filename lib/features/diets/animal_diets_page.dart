/// Dietas de un animal (MOB-033; DOC-002 §1.6.8 `GET A/diet-assignments/`):
/// asignaciones con la versión de fórmula que conservan y las pendientes de
/// reevaluación por un cambio clínico o de etapa. Solo consulta.
library;

import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import 'diet_animal_list.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'diet_widgets.dart';

class AnimalDietsPage extends StatefulWidget {
  const AnimalDietsPage({
    super.key,
    required this.ranchId,
    required this.service,
    required this.animals,
    required this.formulas,
    required this.profiles,
  });

  final String ranchId;
  final DietService service;
  final AnimalService? animals;
  final Map<String, FormulaVersionView> formulas;
  final Map<String, NutritionProfileView> profiles;

  @override
  State<AnimalDietsPage> createState() => _AnimalDietsPageState();
}

class _AnimalDietsPageState extends State<AnimalDietsPage> {
  final _scroll = ScrollController();
  bool _choosing = true;
  AnimalRecord? _animal;
  DietListResult<DietAssignmentView>? _assignments;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _choose(AnimalRecord animal) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _animal = animal;
      _assignments = null;
      _choosing = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final result = await widget.service.listAssignments(
      ranchId: widget.ranchId,
      animalId: animal.id,
    );
    if (mounted && _animal?.id == animal.id) {
      setState(() => _assignments = result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final animal = _animal;
    final assignments = _assignments;
    return Scaffold(
      appBar: AppBar(title: const Text('Nutrición')),
      bottomNavigationBar: animal != null && !_choosing
          ? FieldActionBar(
              child: OutlinedButton.icon(
                onPressed: () {
                  setState(() => _choosing = true);
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                },
                icon: const Icon(Icons.search),
                label: const Text('Buscar otro ovino'),
              ),
            )
          : null,
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            Visibility(
              visible: _choosing,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeading(
                    animal == null
                        ? 'Consulta la dieta de un ovino'
                        : 'Buscar otro ovino',
                    large: true,
                  ),
                  if (animal != null)
                    TextButton(
                      onPressed: () => setState(() => _choosing = false),
                      child: Text('Volver a la dieta de ${animal.folio}'),
                    ),
                  const SizedBox(height: 8),
                  DietAnimalList(
                    ranchId: widget.ranchId,
                    animals: widget.animals,
                    itemBuilder: (context, item) => Column(
                      children: [
                        const Divider(height: 1),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            'Folio ${item.folio}',
                            style: theme.textTheme.titleMedium,
                          ),
                          selected: item.id == animal?.id,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _choose(item),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (animal != null && !_choosing) ...[
              Semantics(
                liveRegion: true,
                child: SectionHeading('Folio ${animal.folio}', large: true),
              ),
              const SizedBox(height: 8),
              const DietSectionTitle('Dietas asignadas'),
              switch (assignments) {
                null => const LoadingView(label: 'Cargando dietas…'),
                DietListLoaded(:final items) when items.isEmpty =>
                  const StatusPanel(
                    kind: StatusKind.empty,
                    title: 'Sin dietas asignadas',
                    message: 'No hay asignaciones registradas para este ovino.',
                  ),
                DietListLoaded(:final items) => DietAssignmentsList(
                  assignments: items,
                  formulas: widget.formulas,
                  profiles: widget.profiles,
                ),
                _ => dietListProblem(
                  assignments,
                  withheldTitle:
                      'No puedes consultar las dietas de este '
                      'animal.',
                  onRetry: () => _choose(animal),
                ),
              },
            ],
          ],
        ),
      ),
    );
  }
}
