import 'package:material_ui/material_ui.dart';

import '../api/connection_status.dart';
import '../api/user_messages.dart';
import '../features/indicators/indicators_page.dart';
import '../features/finances/finances_page.dart';
import '../session/session_controller.dart';
import '../features/commercial/commercial_page.dart';
import '../ui/status_views.dart';
import '../features/exports/export_entry_button.dart';

/// Texto de bienvenida de la pantalla de inicio.
const String welcomeText = 'El trabajo de tu rancho, en un solo lugar.';

/// Destino «Inicio»: bienvenida y estado de conexión con el servidor.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        const SectionHeading('Mi rancho', large: true),
        const SizedBox(height: 4),
        Text(
          welcomeText,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 16),
        const SectionHeading('Conexión con el servidor'),
        const SizedBox(height: 8),
        const ConnectionStatusView(),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Indicadores')),
                body: const IndicatorsPage(),
              ),
            ),
          ),
          icon: const Icon(Icons.insights_outlined),
          label: const Text('Consultar indicadores'),
        ),
        const Align(
          alignment: Alignment.centerLeft,
          child: ExportEntryButton(),
        ),
        const SizedBox(height: 16),
        const CommercialEntryButton(),
        const SizedBox(height: 16),
        const _FinanceShortcut(),
      ],
    );
  }
}

class _FinanceShortcut extends StatelessWidget {
  const _FinanceShortcut();

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    if (state case ActiveSession(activeMembership: final membership?)
        when membership.permissions.contains(financeViewPermission)) {
      return OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const FinancesPage()),
        ),
        icon: const Icon(Icons.account_balance_wallet_outlined),
        label: const Text('Consultar finanzas del rancho'),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Muestra el estado de conexión con OviAPI y permite reintentar.
class ConnectionStatusView extends StatelessWidget {
  const ConnectionStatusView({super.key});

  static const String checkingLabel = 'Comprobando la conexión con el servidor';
  static const String retryLabel = 'Reintentar';

  @override
  Widget build(BuildContext context) {
    final controller = ConnectionScope.of(context);
    return switch (controller.status) {
      ConnectionIdle() || ConnectionChecking() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: LoadingView(label: checkingLabel),
      ),
      ConnectionNotConfigured(:final config) => () {
        final message = describeMissingConfig(config);
        return StatusPanel(
          kind: StatusKind.warning,
          title: message.title,
          message: message.action,
          liveRegion: true,
        );
      }(),
      ConnectionAvailable() => const StatusPanel(
        kind: StatusKind.success,
        title: 'Conexión disponible.',
        message: 'El servidor de OviApp respondió correctamente.',
        liveRegion: true,
      ),
      ConnectionUnavailable(:final failure) => () {
        final message = describeApiFailure(failure);
        return StatusPanel(
          kind: StatusKind.error,
          title: message.title,
          message:
              '${message.action} Esta comprobación no guarda ni cambia '
              'datos.',
          supportReference: failure.requestId,
          actionLabel: retryLabel,
          actionIcon: Icons.refresh,
          onAction: controller.check,
          liveRegion: true,
        );
      }(),
    };
  }
}
