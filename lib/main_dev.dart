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

void main({PreviewEvidenceSink? evidenceSink}) {
  runApp(
    OviApp(
      ranchService: PreviewRanchService(),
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
          'ejemplo. Los ranchos que crees no se guardan.',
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
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Sesión de demostración abierta. Revisa «Cuenta y rancho».',
        ),
      ),
    );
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
