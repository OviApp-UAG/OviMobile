import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'auth/membership_refresh_scope.dart';
import 'auth/mobile_access_session.dart';
import 'config/api_config.dart';
import 'features/diets/diet_evidence.dart';
import 'features/evidence/android_evidence_source.dart';
import 'offline_trust/device_boot_clock.dart';
import 'offline_trust/offline_trust_controller.dart';
import 'offline_trust/secure_revocation_store.dart';
import 'session/device_unlock.dart';
import 'session/session_controller.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_ports.dart';
import 'session_exit/session_exit_controller.dart';

Future<void> main() => runMobileApp();

@visibleForTesting
Future<void> runMobileApp({
  LocalUnlockProvider unlockProvider = const DeviceUnlock(),
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = ApiConfig.fromEnvironment();
  if (config is! ApiConfigured) {
    runApp(OviApp(apiConfig: config));
    return;
  }

  final session = SessionController();
  final client = http.Client();
  final auth = MobileAccessSession(
    config: config,
    httpClient: client,
    session: session,
  );
  String? deviceId;
  try {
    deviceId = await auth.deviceId();
  } on Exception {
    // Without a protected device identity, no offline authorization is used.
  }
  final clock = deviceId == null
      ? DeviceBootClock.unavailable()
      : await DeviceBootClock.load(
          deviceId: deviceId,
          resolveBootId: persistedBootIdentity,
        );
  runApp(
    MembershipRefreshScope(
      refresh: auth.refreshMembership,
      pending: auth.pendingMembership,
      remember: auth.rememberMembership,
      selectRanch: auth.selectRanch,
      loadContacts: auth.loadPendingContacts,
      refreshContacts: auth.refreshVerifiedProfile,
      reauthenticate: auth.reauthenticate,
      child: DietEvidenceSourceScope(
        source: AndroidEvidenceSource.isAvailable
            ? AndroidEvidenceSource(session: session, pdf: true)
            : null,
        child: OviApp(
          apiConfig: config,
          httpClient: client,
          sessionController: session,
          accessService: auth,
          accessTokenProvider: auth.accessToken,
          verifyOnlineProfile: auth.verifyOnlineProfile,
          revalidateOperationalProfile: (expected) async =>
              await auth.revalidateOperationalProfile(expected) ==
              OperationalProfileStatus.current,
          evidenceSource: AndroidEvidenceSource.isAvailable
              ? AndroidEvidenceSource(session: session)
              : null,
          sessionExit: SessionExitDependencies(credentials: auth),
          offlineTrust: const OfflineTrustDependencies(
            records: SecureRevocationRecordStore(),
          ),
          sessionNavigation: deviceId == null
              ? null
              : SessionNavigationDependencies(
                  deviceId: deviceId,
                  clock: clock,
                  readAuthorization: (_) async => null,
                  unlockProvider: unlockProvider,
                  membershipAllows: (link, permission) {
                    final code = switch ((
                      permission.section,
                      permission.capability,
                    )) {
                      ('inventory', OfflineCapability.consult) => 'animal.read',
                      ('inventory', OfflineCapability.capture) =>
                        'animal.capture',
                      ('weights', OfflineCapability.consult) =>
                        'measurement.read',
                      ('weights', OfflineCapability.capture) =>
                        'measurement.capture',
                      ('reproduction', OfflineCapability.consult) =>
                        'birth.read',
                      ('reproduction', OfflineCapability.capture) =>
                        'birth.capture',
                      ('birth_evidence', OfflineCapability.capture) =>
                        'birth.attach_evidence',
                      _ => null,
                    };
                    return code != null && link.permissions.contains(code);
                  },
                ),
        ),
      ),
    ),
  );
  unawaited(auth.restore());
}
