/// Consulta de animales del rancho para elegir participantes de una dieta
/// (MOB-033). Usa la interfaz pública de «Animales» (MOB-010) sin cambiarla.
library;

import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';

/// Carga la primera página (hasta 100) de animales, con búsqueda opcional
/// por folio exacto. No elige a nadie: solo entrega la lista.
class DietAnimalList extends StatefulWidget {
  const DietAnimalList({
    super.key,
    required this.ranchId,
    required this.animals,
    required this.itemBuilder,
  });

  final String ranchId;
  final AnimalService? animals;
  final Widget Function(BuildContext context, AnimalRecord animal) itemBuilder;

  @override
  State<DietAnimalList> createState() => _DietAnimalListState();
}

class _DietAnimalListState extends State<DietAnimalList> {
  final TextEditingController _folio = TextEditingController();
  AnimalListResult? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _folio.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final service = widget.animals;
    if (service == null) return;
    setState(() => _result = null);
    final folio = _folio.text.trim();
    final result = await service.listAnimals(
      ranchId: widget.ranchId,
      pageSize: maxAnimalPageSize,
      folio: folio.isEmpty ? null : folio,
    );
    if (mounted) setState(() => _result = result);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.animals == null) {
      return const StatusPanel(
        kind: StatusKind.info,
        title: 'No se puede consultar el inventario.',
        message: 'Esta versión no tiene configurado el servicio de animales.',
      );
    }
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _folio,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _load(),
                decoration: const InputDecoration(
                  labelText: 'Buscar por folio exacto',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Buscar',
              onPressed: _load,
              icon: const Icon(Icons.search),
            ),
          ],
        ),
        const SizedBox(height: 8),
        switch (result) {
          null => const LoadingView(label: 'Cargando animales…'),
          AnimalListFailed(:final message, :final supportReference) =>
            StatusPanel(
              kind: StatusKind.error,
              title: message.title,
              message: message.action,
              supportReference: supportReference,
              actionLabel: 'Reintentar',
              actionIcon: Icons.refresh,
              onAction: _load,
            ),
          AnimalListLoaded(:final animals, :final pagination) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (animals.isEmpty) const Text('No hay animales que mostrar.'),
              for (final animal in animals) widget.itemBuilder(context, animal),
              if (pagination.hasNext)
                const Text(
                  'Se muestran los primeros 100 por folio. Busca por folio '
                  'para encontrar otro.',
                ),
            ],
          ),
        },
      ],
    );
  }
}
