import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'auth/account_security_services.dart';
import 'auth/auth_page.dart';
import 'auth/contact_change_page.dart';
import 'auth/preview_account_security_services.dart';
import 'auth/preview_auth_services.dart';
import 'auth/recovery_page.dart';
import 'features/births/birth_capture_page.dart';
import 'features/births/birth_draft.dart';
import 'features/births/birth_recovery.dart';
import 'session/session_controller.dart';
import 'session/session_models.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';

void main({PreviewEvidenceSink? evidenceSink}) {
  runApp(
    OviApp(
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
        TextButton(
          onPressed: () => _openBirthPreview(context),
          child: const Text('Demostrar registro de parto'),
        ),
        TextButton(
          onPressed: () => _openBirthPreview(context, recoverDrafts: true),
          child: const Text('Demostrar recuperación de borradores'),
        ),
      ],
    );
  }

  Future<void> _openBirthPreview(
    BuildContext context, {
    bool recoverDrafts = false,
  }) async {
    final current = SessionScope.of(context).state;
    final demoSession = current is NoSession || recoverDrafts
        ? _birthDemoSession()
        : null;
    final session = demoSession?.state ?? current;
    if (session is! ActiveSession ||
        session.activeRanch == null ||
        !session.effectivePermissions.contains('reproduction.capture')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona un rancho con permiso de captura.'),
        ),
      );
      return;
    }
    final scope = (
      accountId: session.account.id,
      ranchId: session.activeRanch!.id,
    );
    LocalStore? demoStore;
    final storage = recoverDrafts
        ? Future<BirthDraftStorage>.sync(() async {
            final opened = await deviceLocalStoreFactory().open(
              scope.accountId,
            );
            demoStore = opened;
            return AccountBirthDraftStorage(opened);
          })
        : null;
    const motherId = 'demo-mother-1';
    Widget preview(BirthDraftStorage? drafts) => BirthCapturePage(
      key: ValueKey(scope),
      scope: scope,
      storage: drafts,
      mothers: [
        (scope: scope, id: motherId, label: 'Madre de ejemplo 001'),
        (scope: scope, id: 'demo-mother-2', label: 'Madre de ejemplo 002'),
      ],
      pregnancies: [
        (
          scope: scope,
          id: 'demo-pregnancy-1',
          motherId: motherId,
          label: 'Gestación de ejemplo 001',
          fatherId: 'demo-sire-a',
          fatherLabel: 'Semental A',
          certainty: PaternityCertainty.documented,
        ),
      ],
      breeds: const {'PELIBUEY': 'Pelibuey'},
      colors: const {'BLANCO': 'Blanco'},
    );
    final route = MaterialPageRoute<void>(
      builder: (_) {
        final page = storage == null
            ? preview(null)
            : FutureBuilder<BirthDraftStorage>(
                future: storage,
                builder: (context, snapshot) {
                  if (snapshot.hasData) return preview(snapshot.requireData);
                  return Scaffold(
                    appBar: AppBar(title: const Text('Borradores de prueba')),
                    body: Center(
                      child: snapshot.hasError
                          ? const Text(
                              'No se pudo abrir el almacenamiento de prueba.',
                            )
                          : const CircularProgressIndicator(),
                    ),
                  );
                },
              );
        return demoSession == null
            ? page
            : SessionScope(controller: demoSession, child: page);
      },
    );
    try {
      await Navigator.of(context).push<void>(route);
      await route.completed;
    } finally {
      demoSession?.dispose();
      if (storage != null) {
        try {
          await storage;
          await demoStore?.close();
        } catch (_) {
          // The demo owner cannot recover unavailable device storage here.
        }
      }
    }
  }

  SessionController _birthDemoSession() => SessionController()
    ..establish(
      account: const Account(
        id: 'demo-birth-account',
        name: 'Cuenta de ejemplo',
      ),
      memberships: [
        RanchMembership(
          ranch: const Ranch(id: 'demo-birth-ranch', name: 'Rancho de ejemplo'),
          profile: 'OWNER',
          permissions: const {'reproduction.capture'},
          status: MembershipStatus.active,
        ),
      ],
    );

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
