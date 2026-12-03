import 'package:material_ui/material_ui.dart';

import '../features/animals/animals_page.dart';
import '../pages/account_ranch_page.dart';
import '../pages/home_page.dart';
import '../sync/sync_status_page.dart';
import 'app_sections.dart';

/// Sección de la navegación principal.
final class AppDestination {
  const AppDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
    this.section,
  });

  /// Etiqueta visible y accesible del destino.
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final WidgetBuilder builder;
  final AppSection? section;
}

/// Destinos de la navegación inferior.
final List<AppDestination> appDestinations = [
  AppDestination(
    label: 'Hoy',
    section: AppSection.home,
    icon: Icons.today_outlined,
    selectedIcon: Icons.today,
    builder: (_) => const HomePage(),
  ),
  AppDestination(
    label: 'Ovinos',
    section: AppSection.animals,
    icon: Icons.pets_outlined,
    selectedIcon: Icons.pets,
    builder: (_) => const AnimalsPage(),
  ),
  AppDestination(
    label: 'Pendientes',
    section: AppSection.sync,
    icon: Icons.sync_outlined,
    selectedIcon: Icons.sync,
    builder: (_) => const SyncStatusPage(),
  ),
  AppDestination(
    label: 'Rancho',
    section: AppSection.account,
    icon: Icons.agriculture_outlined,
    selectedIcon: Icons.agriculture,
    builder: (_) => const AccountRanchPage(),
  ),
];
