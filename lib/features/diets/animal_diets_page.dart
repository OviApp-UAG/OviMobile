/// Dietas de un animal (MOB-033; DOC-002 §1.6.8 `GET A/diet-assignments/`):
/// asignaciones con la versión de fórmula que conservan y las pendientes de
/// reevaluación por un cambio clínico o de etapa. Solo consulta.
library;

import 'package:material_ui/material_ui.dart';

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
  AnimalRecord? _animal;
  DietListResult<DietAssignmentView>? _assignments;

  Future<void> _choose(AnimalRecord animal) async {
    setState(() {
      _animal = animal;
      _assignments = null;
    });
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
    final animal = _animal;
    final assignments = _assignments;
    return Scaffold(
      appBar: AppBar(title: const Text('Dietas de un animal')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            if (animal != null) ...[
              Text(
                'Folio ${animal.folio}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              switch (assignments) {
                null => const LoadingView(label: 'Cargando dietas…'),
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
              const DietSectionTitle('Elegir otro animal'),
            ],
            DietAnimalList(
              ranchId: widget.ranchId,
              animals: widget.animals,
              itemBuilder: (context, item) => Card(
                child: ListTile(
                  title: Text('Folio ${item.folio}'),
                  selected: item.id == animal?.id,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _choose(item),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
