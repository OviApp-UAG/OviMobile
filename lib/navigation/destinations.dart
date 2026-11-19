import 'package:material_ui/material_ui.dart';

import '../pages/account_ranch_page.dart';
import '../pages/home_page.dart';

/// Sección de la navegación principal.
final class AppDestination {
  const AppDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.builder,
  });

  /// Etiqueta visible y accesible del destino.
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final WidgetBuilder builder;
}

/// Construye los destinos de la navegación inferior.
///
/// Para agregar una sección nueva basta con añadir una entrada. Solo se
/// incluyen secciones con contenido real. [welcomeActions] se muestra en
/// Inicio, bajo la bienvenida.
List<AppDestination> buildAppDestinations({Widget? welcomeActions}) => [
  AppDestination(
    label: 'Inicio',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    builder: (_) => HomePage(actions: welcomeActions),
  ),
  AppDestination(
    label: 'Cuenta y rancho',
    icon: Icons.manage_accounts_outlined,
    selectedIcon: Icons.manage_accounts,
    builder: (_) => const AccountRanchPage(),
  ),
];

/// Destinos de la entrada normal de la aplicación.
final List<AppDestination> appDestinations = buildAppDestinations();
