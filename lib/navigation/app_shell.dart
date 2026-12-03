import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../features/animals/animals_page.dart';
import '../ranches/ranch_change_notices.dart';
import '../session/session_controller.dart';
import '../storage/local_store_controller.dart';
import '../ui/local_store_notice.dart';
import 'app_sections.dart';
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
  AppDestination? _selected;

  /// Confirmación de un cambio de rancho o de un alta. Se recibe una sola
  /// vez, al montarse esta estructura (justo después de desbloquear, en el
  /// inicio), y se muestra hasta que la persona la descarta o cambia de
  /// destino. Un bloqueo posterior sin cambio de sesión no la vuelve a
  /// entregar.
  RanchChangeNotice? _notice;
  bool _noticeTaken = false;

  void _selectDestination(AppDestination destination) {
    setState(() {
      _notice = null;
      _selected = destination;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_noticeTaken) {
      _noticeTaken = true;
      _notice = RanchChangeNoticesScope.maybeOf(context)?.take();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    final destinations =
        widget.destinations ??
        [
          for (final destination in appDestinations)
            if (session is! ActiveSession ||
                switch (destination.section) {
                  AppSection.animals => session.effectivePermissions.contains(
                    animalsViewPermission,
                  ),
                  AppSection.sync => session.activeRanch != null,
                  _ => true,
                })
              destination,
        ];
    final selected = destinations.indexOf(_selected ?? destinations.first);
    final index = selected < 0 ? 0 : selected;
    final current = destinations[index];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: AppSections(
          destinations: {
            for (final (destinationIndex, destination) in destinations.indexed)
              if (destinationIndex != index)
                ?destination.section: () => _selectDestination(destination),
          },
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const ContextBar(),
                    // El aviso queda visible en todos los destinos y se
                    // desplaza si el texto crece.
                    if (LocalStoreScope.maybeOf(context)?.state
                        is LocalStoreFailed)
                      const Flexible(
                        child: SingleChildScrollView(child: LocalStoreNotice()),
                      ),
                    // Arriba del contenido del inicio. Ocupa a lo sumo la mitad
                    // del espacio y se desplaza si el texto crece, como el aviso
                    // del almacenamiento.
                    if (_notice case final notice?)
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                          child: RanchChangeNoticePanel(
                            notice: notice,
                            onDismiss: () => setState(() => _notice = null),
                          ),
                        ),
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
            ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: NavigationBar(
              selectedIndex: index,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (value) {
                if (value != index) _selectDestination(destinations[value]);
              },
              destinations: [
                for (final destination in destinations)
                  NavigationDestination(
                    icon: Icon(destination.icon),
                    selectedIcon: Icon(destination.selectedIcon),
                    label: destination.label,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
