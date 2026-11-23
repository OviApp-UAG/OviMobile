import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'auth/account_security_services.dart';
import 'auth/auth_page.dart';
import 'auth/contact_change_page.dart';
import 'auth/preview_account_security_services.dart';
import 'auth/preview_auth_services.dart';
import 'auth/recovery_page.dart';
import 'ranches/preview_ranch_service.dart';
import 'session/session_controller.dart';
import 'session/session_models.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_ports.dart';

void main({PreviewEvidenceSink? evidenceSink}) {
  final session = SessionController();
  runApp(
    OviApp(
      sessionController: session,
      ranchService: PreviewRanchService(),
      sessionNavigation: _demoSessionNavigation(session),
      welcomeActions: _PreviewActions(
        evidenceSink: evidenceSink ?? (kDebugMode ? _printEvidence : null),
      ),
    ),
  );
}

void _printEvidence(
  PreviewEvidencePurpose purpose,
  SecurityChallenge challenge,
  String code,
) {
  debugPrint('MOB-005 · Evidencia ficticia · ${purpose.name} · $code');
}

class _PreviewActions extends StatelessWidget {
  _PreviewActions({required this.evidenceSink})
    : recovery = PreviewAccountSecurityServices(onEvidence: evidenceSink);

  final PreviewEvidenceSink? evidenceSink;
  final PreviewAccountSecurityServices recovery;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Demostración de acceso. Usa datos de ejemplo.'),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => _openAuth(context, register: false),
          child: const Text('Iniciar sesión'),
        ),
        TextButton(
          onPressed: () => _openAuth(context, register: true),
          child: const Text('Registrarme'),
        ),
        TextButton(
          onPressed: () => _openSecurity(context, changeContact: true),
          child: const Text('Demostrar cambio de contacto'),
        ),
        const SizedBox(height: 12),
        const Text(
          'Demostración de cuenta y ranchos: usa una cuenta y ranchos de '
          'ejemplo. Los ranchos que crees no se guardan. La autorización '
          'offline y el desbloqueo también son de demostración: cada cambio '
          'de rancho bloquea la sesión y basta tocar «Desbloquear».',
        ),
        if (SessionScope.of(context).state is NoSession)
          TextButton(
            onPressed: () => _openRanchDemo(context),
            child: const Text('Demostrar cuenta y ranchos'),
          )
        else
          TextButton(
            onPressed: () => SessionScope.of(context).clear(),
            child: const Text('Cerrar la demostración de cuenta'),
          ),
      ],
    );
  }

  /// Sesión de ejemplo con dos ranchos ficticios y perfiles distintos. No
  /// concede permisos: ninguna pantalla los usa todavía.
  void _openRanchDemo(BuildContext context) {
    SessionScope.of(context).establish(
      account: const Account(
        id: 'cuenta-demostracion',
        name: 'Persona de ejemplo',
      ),
      memberships: [
        RanchMembership(
          ranch: const Ranch(
            id: 'rancho-demostracion-uno',
            name: 'Rancho de ejemplo Uno',
          ),
          profile: 'OWNER',
          permissions: const {},
          status: MembershipStatus.active,
        ),
        RanchMembership(
          ranch: const Ranch(
            id: 'rancho-demostracion-dos',
            name: 'Rancho de ejemplo Dos',
          ),
          profile: 'WORKER',
          permissions: const {},
          status: MembershipStatus.active,
        ),
      ],
    );
    // Abrir la sesión la bloquea y reinicia la navegación (MOB-006): la
    // página de bloqueo sustituye cualquier aviso que se mostrara aquí.
  }

  void _openAuth(BuildContext context, {required bool register}) {
    const services = PreviewAuthServices();
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AuthPage(
          register: register,
          access: services,
          verification: services,
          onRecoverAccount: register
              ? null
              : () => _openSecurity(context, changeContact: false),
        ),
      ),
    );
  }

  void _openSecurity(BuildContext context, {required bool changeContact}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => changeContact
            ? ContactChangePage(
                service: PreviewAccountSecurityServices(
                  onEvidence: evidenceSink,
                ),
              )
            : RecoveryPage(service: recovery),
      ),
    );
  }
}

// --- Solo demostración -----------------------------------------------------
//
// Protección de sesión de MOB-006 con piezas simuladas, para que la
// demostración de cuenta y ranchos pueda pasar la puerta. En producción
// (`lib/main.dart`) no existe nada de esto: mientras no haya API-028
// (`POST sync/authorization/`) ni adaptadores nativos de reloj y desbloqueo,
// la aplicación no admite ninguna sesión.

/// Dependencias de demostración: autorización offline simulada que cubre
/// los ranchos de ejemplo de la sesión en el momento de leerla, incluido un
/// rancho recién creado (como se espera que lo haga API-028), y desbloqueo
/// que no verifica a nadie.
SessionNavigationDependencies _demoSessionNavigation(
  SessionController session,
) {
  final clock = _DemoClock();
  return SessionNavigationDependencies(
    deviceId: 'dispositivo-demostracion',
    clock: clock,
    unlockProvider: const _DemoUnlock(),
    membershipAllows: (membership, _) => membership.isActive,
    readAuthorization: (identity) async {
      final state = session.state;
      final reading = clock.read();
      if (state is! ActiveSession || state.account.id != identity.accountId) {
        return null;
      }
      final reference = DateTime.now().toUtc();
      return OfflineAuthorizationMetadata(
        authorization: OfflineAuthorization(
          id: 'autorizacion-demostracion',
          identity: identity,
          serverReferenceAt: reference,
          expiresAt: reference.add(const Duration(days: 1)),
          permissions: {
            for (final membership in state.memberships)
              (
                ranchId: membership.ranch.id,
                section: 'demostracion',
                capability: OfflineCapability.consult,
              ),
          },
        ),
        referenceReading: reading,
      );
    },
  );
}

/// Reloj de demostración: tiempo transcurrido desde que abrió la
/// aplicación.
final class _DemoClock implements MonotonicClock {
  final _stopwatch = Stopwatch()..start();

  @override
  MonotonicReading read() =>
      MonotonicReading(_stopwatch.elapsed, 'demostracion');
}

/// Desbloqueo de demostración: no verifica identidad.
final class _DemoUnlock implements LocalUnlockProvider {
  const _DemoUnlock();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}
