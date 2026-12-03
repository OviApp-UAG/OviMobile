import 'package:material_ui/material_ui.dart';

import '../session/offline_access_policy.dart';
import '../session/session_protection_ports.dart';
import '../ui/status_views.dart';

class SessionLockedPage extends StatelessWidget {
  const SessionLockedPage({
    super.key,
    this.unlocking = false,
    this.unlockResult,
    this.onUnlock,
    this.onReconnect,
    this.onRecoverAccount,
    this.onSupport,
  });

  final bool unlocking;
  final LocalUnlockResult? unlockResult;
  final VoidCallback? onUnlock;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;

  @override
  Widget build(BuildContext context) {
    final message = switch (unlockResult) {
      LocalUnlockResult.failed => 'No se pudo desbloquear la aplicación.',
      LocalUnlockResult.cancelled => 'Desbloqueo cancelado.',
      LocalUnlockResult.unavailable => 'Configura un PIN, un patrón o una contraseña de pantalla en los ajustes de seguridad del teléfono. Después vuelve a OviApp y toca Desbloquear.',
      _ =>
        onUnlock == null
            ? 'Este dispositivo no ofrece desbloqueo de pantalla compatible.'
            : null,
    };
    return _AccessNotice(
      title: 'Sesión bloqueada',
      description: 'Usa el bloqueo de pantalla de tu teléfono para volver al rancho.',
      icon: Icons.lock_outline,
      onReconnect: onReconnect,
      onRecoverAccount: onRecoverAccount,
      onSupport: onSupport,
      children: [
        if (message != null) ...[
          StatusPanel(
            kind: StatusKind.info,
            title: 'Desbloqueo del teléfono',
            liveRegion: true,
            message: message,
          ),
          const SizedBox(height: 16),
        ],
        if (unlocking)
          const LinearProgressIndicator(semanticsLabel: 'Desbloqueando'),
        if (onUnlock != null)
          FilledButton.icon(
            onPressed: unlocking ? null : onUnlock,
            icon: const Icon(Icons.lock_open_outlined),
            label: const Text('Desbloquear'),
          ),
      ],
    );
  }
}

class OfflineAccessBlockedPage extends StatelessWidget {
  const OfflineAccessBlockedPage({
    super.key,
    required this.status,
    this.notice,
    this.onReconnect,
    this.onRecoverAccount,
    this.onSupport,
  }) : assert(status != OfflineAccessStatus.valid);

  final OfflineAccessStatus status;

  /// Aviso que se muestra arriba de la explicación; por ejemplo, la
  /// confirmación de un rancho recién creado que todavía no tiene
  /// autorización offline. No da acceso a nada: solo informa.
  final Widget? notice;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;

  @override
  Widget build(BuildContext context) {
    final expired = status == OfflineAccessStatus.expired;
    return _AccessNotice(
      title: expired
          ? 'Venció el acceso sin conexión'
          : 'Acceso sin conexión no disponible',
      description: expired
          ? 'Conéctate para renovar el permiso y volver a trabajar.'
          : 'Conéctate para comprobar tu acceso al rancho.',
      icon: Icons.wifi_off_outlined,
      leading: notice,
      onReconnect: onReconnect,
      onRecoverAccount: onRecoverAccount,
      onSupport: onSupport,
    );
  }
}

class _AccessNotice extends StatelessWidget {
  const _AccessNotice({
    required this.title,
    required this.description,
    required this.icon,
    required this.onReconnect,
    required this.onRecoverAccount,
    required this.onSupport,
    this.leading,
    this.children = const [],
  });

  final String title;
  final String description;
  final IconData icon;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;
  final Widget? leading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('OviApp'), automaticallyImplyLeading: false),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
            children: [
              if (leading case final leading?) ...[
                leading,
                const SizedBox(height: 16),
              ],
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ExcludeSemantics(
                  child: Icon(
                    icon,
                    size: 32,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SectionHeading(title, large: true),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  description,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const SizedBox(height: 16),
              ...children,
              if (onReconnect != null) ...[
                if (children.isNotEmpty) const SizedBox(height: 8),
                if (children.isEmpty)
                  FilledButton.icon(
                    onPressed: onReconnect,
                    icon: const Icon(Icons.wifi),
                    label: const Text('Reconectar'),
                  )
                else
                  OutlinedButton(
                    onPressed: onReconnect,
                    child: const Text('Reconectar'),
                  ),
              ],
              if (onRecoverAccount != null)
                TextButton(
                  onPressed: onRecoverAccount,
                  child: const Text('Recuperar cuenta'),
                ),
              if (onSupport != null)
                TextButton(onPressed: onSupport, child: const Text('Soporte')),
            ],
          ),
        ),
      ),
    ),
  );
}
