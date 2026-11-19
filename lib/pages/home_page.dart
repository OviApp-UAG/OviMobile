import 'package:material_ui/material_ui.dart';

import '../api/connection_status.dart';
import '../api/user_messages.dart';
import '../ui/status_views.dart';

/// Texto de bienvenida de la pantalla de inicio.
const String welcomeText = 'El trabajo de tu rancho, en un solo lugar.';

/// Destino «Inicio»: bienvenida y estado de conexión con el servidor.
class HomePage extends StatelessWidget {
  const HomePage({super.key, this.actions});

  /// Acciones opcionales bajo la bienvenida. La entrada normal no pasa
  /// ninguna; la demostración de desarrollo (`lib/main_dev.dart`) las usa
  /// para abrir sus formularios simulados.
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Semantics(
          header: true,
          child: Text(
            welcomeText,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        if (actions case final welcomeActions?) ...[
          const SizedBox(height: 24),
          welcomeActions,
        ],
        const SizedBox(height: 24),
        const SectionHeading('Conexión con el servidor'),
        const SizedBox(height: 8),
        const ConnectionStatusView(),
      ],
    );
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
