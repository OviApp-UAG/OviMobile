import 'package:material_ui/material_ui.dart';

import '../storage/local_store_controller.dart';
import '../ui/local_store_notice.dart';
import 'context_bar.dart';
import 'destinations.dart';

/// Estructura principal: barra de título, contexto de cuenta y rancho
/// siempre visible, contenido del destino y navegación inferior.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.destinations});

  /// Destinos de navegación; por defecto [appDestinations].
  final List<AppDestination>? destinations;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final destinations = widget.destinations ?? appDestinations;
    final index = _selectedIndex.clamp(0, destinations.length - 1);
    final current = destinations[index];

    return Scaffold(
      appBar: AppBar(title: const Text('OviApp')),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ContextBar(),
            // Si el almacenamiento local falló, el aviso queda visible en
            // todos los destinos. Ocupa a lo sumo la mitad del espacio y se
            // desplaza si el texto crece.
            if (LocalStoreScope.maybeOf(context)?.state is LocalStoreFailed)
              const Flexible(
                child: SingleChildScrollView(child: LocalStoreNotice()),
              ),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(current.label),
                child: Builder(builder: current.builder),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (value) =>
            setState(() => _selectedIndex = value),
        destinations: [
          for (final destination in destinations)
            NavigationDestination(
              icon: Icon(destination.icon),
              selectedIcon: Icon(destination.selectedIcon),
              label: destination.label,
            ),
        ],
      ),
    );
  }
}
