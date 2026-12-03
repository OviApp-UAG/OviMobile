import 'package:material_ui/material_ui.dart';

import '../session/offline_access_policy.dart';
import '../session/session_protection_ports.dart';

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
      description: 'Desbloquea la aplicación para continuar.',
      onReconnect: onReconnect,
      onRecoverAccount: onRecoverAccount,
      onSupport: onSupport,
      children: [
        if (message != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(message, style: Theme.of(context).textTheme.bodyLarge),
          ),
          const SizedBox(height: 16),
        ],
        if (unlocking)
          const LinearProgressIndicator(semanticsLabel: 'Desbloqueando'),
        if (onUnlock != null)
          FilledButton(
            onPressed: unlocking ? null : onUnlock,
            child: const Text('Desbloquear'),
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
          ? 'Autorización offline vencida'
          : 'Acceso offline no disponible',
      description: expired
          ? 'La autorización venció. Reconecta para validar el acceso antes de consultar o capturar.'
          : 'No se pudo verificar la autorización offline. Reconecta para validar el acceso.',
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
    required this.onReconnect,
    required this.onRecoverAccount,
    required this.onSupport,
    this.leading,
    this.children = const [],
  });

  final String title;
  final String description;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;
  final Widget? leading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), automaticallyImplyLeading: false),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (leading case final leading?) ...[
            leading,
            const SizedBox(height: 16),
          ],
          Semantics(liveRegion: true, child: Text(description)),
          const SizedBox(height: 16),
          ...children,
          if (onReconnect != null)
            TextButton(onPressed: onReconnect, child: const Text('Reconectar')),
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
  );
}
