// Datos sintéticos y utilidades exclusivos de las pruebas.
//
// Todos los nombres son claramente ficticios. Nada de esto se usa en lib/.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/indicators/indicator_service.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import 'pending_intent_fakes.dart';

const testBaseUrl = 'https://api-prueba.example.test';

final testConfig = ApiConfig.parse(testBaseUrl) as ApiConfigured;

const fakeAccount = Account(id: 'cuenta-ficticia-1', name: 'Persona Ficticia');

const longAccount = Account(
  id: 'cuenta-ficticia-2',
  name:
      'Persona Ficticia con un Nombre Visible Extraordinariamente Largo para '
      'Comprobar el Recorte del Texto',
);

const ranchOne = Ranch(id: 'rancho-ficticio-1', name: 'Rancho Ficticio Uno');
const ranchTwo = Ranch(id: 'rancho-ficticio-2', name: 'Rancho Ficticio Dos');
const ranchLong = Ranch(
  id: 'rancho-ficticio-3',
  name:
      'Rancho Ficticio Tres con un Nombre Muy Largo que Debe Envolver o '
      'Recortarse sin Romper la Pantalla de Trescientos Sesenta',
);
const foreignRanch = Ranch(id: 'rancho-ajeno', name: 'Rancho Ajeno Ficticio');

RanchMembership membership(
  Ranch ranch, {
  String profile = 'OWNER',
  Set<String> permissions = const {'PERMISO_PRUEBA_A'},
  MembershipStatus status = MembershipStatus.active,
}) => RanchMembership(
  ranch: ranch,
  profile: profile,
  permissions: permissions,
  status: status,
);

/// Sesión sintética con dos ranchos y ninguno activo.
SessionController twoRanchSession({Account account = fakeAccount}) =>
    SessionController()..establish(
      account: account,
      memberships: [
        membership(ranchOne, permissions: {'PERMISO_PRUEBA_A'}),
        membership(
          ranchTwo,
          profile: 'WORKER',
          permissions: {'PERMISO_PRUEBA_B'},
        ),
      ],
    );

/// Sesión sintética con nombres largos y un rancho activo.
SessionController longNamesSession() => SessionController()
  ..establish(
    account: longAccount,
    memberships: [
      membership(ranchLong),
      membership(ranchOne, profile: 'PRIVATE_VETERINARIAN'),
      membership(ranchTwo, profile: 'WORKER'),
    ],
    activeRanchId: ranchLong.id,
  );

/// Respuesta de disponibilidad conforme a ADR-001.
http.Response healthOk({String requestId = 'req-prueba-salud'}) =>
    http.Response(
      jsonEncode({
        'success': true,
        'data': {'status': 'ok'},
        'meta': {'request_id': requestId},
      }),
      200,
      headers: {'content-type': 'application/json', 'x-request-id': requestId},
    );

/// Cliente simulado que siempre responde con disponibilidad correcta.
MockClient healthyClient() => MockClient((_) async => healthOk());

/// Apertura del almacenamiento local que nunca termina: las pruebas de
/// widgets no usan plugins nativos y el aviso de fallo no aparece.
Future<LocalStore> neverOpensLocalStore(String accountId) =>
    Completer<LocalStore>().future;

/// Apertura que siempre falla con [failure].
LocalStoreOpenFn failingLocalStore(LocalStoreFailure failure) =>
    (_) async => throw failure;

/// Monta la aplicación con dependencias de prueba.
Future<void> pumpOviApp(
  WidgetTester tester, {
  ApiConfig? config,
  http.Client? client,
  SessionController? session,
  LocalStoreOpenFn? openLocalStore,
  RanchService? ranchService,
  AnimalService? animalService,
  IndicatorService? indicatorService,
  PeopleService? peopleService,
  AffiliationService? affiliationService,
  String? affiliationTermsVersion,
  PendingIntentStore? pendingIntentStore,
  SessionNavigationDependencies? sessionNavigation,
}) async {
  await tester.pumpWidget(
    OviApp(
      requireSignIn: false,
      apiConfig: config ?? testConfig,
      httpClient: client ?? healthyClient(),
      sessionController: session,
      openLocalStore: openLocalStore ?? neverOpensLocalStore,
      ranchService: ranchService,
      animalService: animalService,
      indicatorService: indicatorService,
      peopleService: peopleService,
      affiliationService: affiliationService,
      affiliationTermsVersion: affiliationTermsVersion,
      // Sin plugins nativos: el almacén seguro real no existe en el host.
      pendingIntentStore: pendingIntentStore ?? MemoryPendingIntentStore(),
      sessionNavigation:
          sessionNavigation ??
          (session == null ? null : testSessionNavigation(session)),
    ),
  );
  await tester.pumpAndSettle();
  // Una cuenta sin vínculos queda en el área de cuenta, fuera de la puerta
  // de protección: no hay nada que desbloquear.
  final state = session?.state;
  if (state is ActiveSession && state.memberships.isNotEmpty) {
    await unlockTestSession(tester);
  }
}

Future<void> unlockTestSession(WidgetTester tester) async {
  await tester.tap(find.text('Desbloquear'));
  await tester.pumpAndSettle();
}

/// Dependencias de protección de sesión para pruebas. La autorización offline
/// cubre los ranchos de la sesión en el momento de leerla; [membershipAllows]
/// decide qué vínculos admite (por omisión, los que tienen permisos) y
/// [clock] permite avanzar el tiempo (por omisión, siempre en cero, con el
/// arranque `fixture`).
SessionNavigationDependencies testSessionNavigation(
  SessionController session, {
  bool Function(RanchMembership, OfflinePermission)? membershipAllows,
  MonotonicClock clock = const _FixtureClock(),
}) => SessionNavigationDependencies(
  deviceId: 'test-device',
  clock: clock,
  unlockProvider: const _FixtureUnlock(),
  membershipAllows:
      membershipAllows ?? (membership, _) => membership.permissions.isNotEmpty,
  readAuthorization: (identity) async {
    final state = session.state;
    if (state is! ActiveSession || state.account.id != identity.accountId) {
      return null;
    }
    final reference = DateTime.utc(2026, 11, 19);
    return OfflineAuthorizationMetadata(
      authorization: OfflineAuthorization(
        id: 'fixture-grant',
        identity: identity,
        serverReferenceAt: reference,
        expiresAt: reference.add(const Duration(days: 7)),
        permissions: {
          for (final membership in state.memberships)
            (
              ranchId: membership.ranch.id,
              section: 'test',
              capability: OfflineCapability.consult,
            ),
        },
      ),
      referenceReading: const _FixtureClock().read(),
    );
  },
);

class _FixtureClock implements MonotonicClock {
  const _FixtureClock();

  @override
  MonotonicReading read() => const MonotonicReading(Duration.zero, 'fixture');
}

class _FixtureUnlock implements LocalUnlockProvider {
  const _FixtureUnlock();

  @override
  bool get isAvailable => true;

  @override
  Future<LocalUnlockResult> unlock() async => LocalUnlockResult.unlocked;
}
