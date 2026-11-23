// Datos sintéticos y utilidades exclusivos de las pruebas.
//
// Todos los nombres son claramente ficticios. Nada de esto se usa en lib/.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/local_store.dart';
import 'package:ovimobile/storage/local_store_failure.dart';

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
}) async {
  await tester.pumpWidget(
    OviApp(
      apiConfig: config ?? testConfig,
      httpClient: client ?? healthyClient(),
      sessionController: session,
      openLocalStore: openLocalStore ?? neverOpensLocalStore,
      ranchService: ranchService,
    ),
  );
  await tester.pumpAndSettle();
}
