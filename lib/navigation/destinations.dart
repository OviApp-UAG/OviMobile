import 'package:material_ui/material_ui.dart';

import '../features/animals/animals_page.dart';
import '../features/finances/finances_page.dart';
import '../pages/account_ranch_page.dart';
import '../pages/home_page.dart';
import '../sync/sync_status_page.dart';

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

/// Destinos de la navegación inferior.
final List<AppDestination> appDestinations = [
  AppDestination(
    label: 'Inicio',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    builder: (_) => const HomePage(),
  ),
  AppDestination(
    label: 'Animales',
    icon: Icons.pets_outlined,
    selectedIcon: Icons.pets,
    builder: (_) => const AnimalsPage(),
  ),
  AppDestination(
    label: 'Finanzas',
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
    builder: (_) => const FinancesPage(),
  ),
  AppDestination(
    label: 'Cuenta y rancho',
    icon: Icons.manage_accounts_outlined,
    selectedIcon: Icons.manage_accounts,
    builder: (_) => const AccountRanchPage(),
  ),
  AppDestination(
    label: 'Sincronización',
    icon: Icons.sync_outlined,
    selectedIcon: Icons.sync,
    builder: (_) => const SyncStatusPage(),
  ),
];
