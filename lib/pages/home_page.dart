import 'package:material_ui/material_ui.dart';

import '../api/connection_status.dart';
import '../api/user_messages.dart';
import '../features/animals/animals_page.dart' show animalsViewPermission;
import '../features/commercial/commercial_page.dart';
import '../features/diets/diets_page.dart';
import '../features/exports/export_entry_button.dart';
import '../features/finances/finances_page.dart';
import '../features/health/health_page.dart';
import '../features/indicators/indicators_page.dart';
import '../navigation/app_sections.dart';
import '../session/session_controller.dart';
import '../sync/sync_status_page.dart';
import '../ui/status_views.dart';

/// Texto de bienvenida de la pantalla de inicio.
const String welcomeText = 'Trabajo de hoy';

/// Destino «Inicio»: bienvenida y estado de conexión con el servidor.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    final session = state is ActiveSession ? state : null;
    final ranch = session?.activeRanch;
    final canViewAnimals =
        session?.effectivePermissions.contains(animalsViewPermission) ?? false;
    final canViewIndicators =
        canViewAnimals ||
        (session?.effectivePermissions.contains('animal.read') ?? false);
    final openAnimals = AppSections.open(context, AppSection.animals);
    final openAccount = AppSections.open(context, AppSection.account);
    final openSync = AppSections.open(context, AppSection.sync);
    final sync = QueueSyncScope.maybeOf(context)?.snapshot;
    final sameScope =
        ranch != null &&
        sync?.scope?.ranchId == ranch.id &&
        sync?.scope?.accountId == session!.account.id;
    final toSend = sameScope ? sync!.withoutReceipt : 0;
    final toReview = sameScope ? sync!.needingAttention : 0;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        const SectionHeading(welcomeText, large: true),
        if (session != null && ranch == null && openAccount != null) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: openAccount,
            icon: const Icon(Icons.agriculture_outlined),
            label: const Text('Elegir rancho'),
          ),
        ],
        if (ranch != null) ...[
          const SizedBox(height: 12),
          if (openAnimals != null && canViewAnimals) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 56)),
              onPressed: openAnimals,
              icon: const Icon(Icons.search),
              label: const Text('Buscar un ovino'),
            ),
            const SizedBox(height: 8),
          ],
          const HealthEntryButton(),
        ],
        if (openSync != null && (toSend > 0 || toReview > 0)) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: openSync,
            icon: const Icon(Icons.sync),
            label: Text(
              [
                if (toSend > 0) '$toSend por enviar',
                if (toReview > 0) '$toReview por revisar',
              ].join(' · '),
            ),
          ),
        ],
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 16),
        const SectionHeading('Conexión con el servidor'),
        const SizedBox(height: 8),
        const ConnectionStatusView(),
        const SizedBox(height: 16),
        if (ranch != null) ...[
          const SectionHeading('Consultas y trámites'),
          const SizedBox(height: 8),
          if (canViewIndicators)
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
          const ExportEntryButton(),
          if (!canViewAnimals) const DietsEntryButton(),
          const CommercialEntryButton(),
          const _FinanceShortcut(),
        ],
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
