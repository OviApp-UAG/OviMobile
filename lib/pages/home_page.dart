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
import '../features/producer/producer_field_tools.dart';
import '../navigation/app_sections.dart';
import '../session/session_controller.dart';
import '../sync/sync_status_page.dart';
import '../ui/status_views.dart';

/// Texto de bienvenida de la pantalla de inicio.
const String welcomeText = 'Trabajo de hoy';

/// Destino «Hoy»: acciones de campo y estado de conexión.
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
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      children: [
        const SectionHeading(welcomeText, large: true),
        const SizedBox(height: 6),
        const ConnectionStatusView(),
        const SizedBox(height: 16),
        if (session != null && ranch == null && openAccount != null) ...[
          FilledButton.icon(
            onPressed: openAccount,
            icon: const Icon(Icons.agriculture_outlined),
            label: const Text('Elegir rancho'),
          ),
        ],
        if (ranch != null) ...[
          if (openAnimals != null && canViewAnimals) ...[
            Material(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Trabajo con el rebaño',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text('Abre una ficha para consultar o registrar una actividad.'),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: openAnimals,
                      icon: const Icon(Icons.search),
                      label: const Text('Buscar un ovino'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          const HealthEntryButton(),
          const ProducerRanchTools(showReferenceTools: false),
        ],
        if (openSync != null && (toSend > 0 || toReview > 0)) ...[
          FieldActionTile(
            icon: Icons.sync,
            label: 'Revisar pendientes',
            onTap: openSync,
            detail: [
              if (toSend > 0) '$toSend por enviar',
              if (toReview > 0) '$toReview por revisar',
            ].join(' · '),
          ),
          const SizedBox(height: 12),
        ],
        if (ranch != null) ...[
          const Divider(),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 12),
            title: const Text('Consultas y trámites'),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (canViewIndicators)
                FieldActionTile(
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Indicadores')),
                        body: const IndicatorsPage(),
                      ),
                    ),
                  ),
                  icon: Icons.insights_outlined,
                  label: 'Consultar indicadores',
                ),
              const ExportEntryButton(),
              if (!canViewAnimals) const DietsEntryButton(),
              const CommercialEntryButton(),
              const _FinanceShortcut(),
            ],
          ),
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
      return FieldActionTile(
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const FinancesPage()),
        ),
        icon: Icons.account_balance_wallet_outlined,
        label: 'Consultar finanzas del rancho',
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
        padding: EdgeInsets.symmetric(vertical: 8),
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
      ConnectionAvailable() => Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Icon(
              Icons.cloud_done_outlined,
              color: Theme.of(context).colorScheme.primary,
              size: 18,
            ),
            const SizedBox(width: 8),
            const Expanded(child: Text('Con conexión')),
          ],
        ),
      ),
      ConnectionUnavailable(:final failure) => () {
        final message = describeApiFailure(failure);
        return StatusPanel(
          kind: StatusKind.warning,
          title: 'Sin conexión con OviApp',
          message: message.action,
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
