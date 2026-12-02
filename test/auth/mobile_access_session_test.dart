import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/auth/auth_services.dart';
import 'package:ovimobile/auth/mobile_access_session.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session_exit/session_exit_records.dart';

import '../support/session_exit_fakes.dart';

const account = '72c4379d-b2e2-46a3-b8e2-f8dbc50ecd56';
const ranch = '8819d5bd-5881-42d0-978c-0f37e723ecf4';
const association = 'b508a749-b490-41f8-b68b-084c8f63a543';
const _requestId = 'ovi-auth-test';

http.Response reply(Object data, {int status = 200}) => http.Response(
  jsonEncode({
    'success': true,
    'data': data,
    'meta': {'request_id': _requestId},
  }),
  status,
  headers: {
    'x-request-id': _requestId,
    'content-type': 'application/json; charset=utf-8',
  },
);

Map<String, Object?> credentials(String version) => {
  'access_token': 'access-$version',
  'refresh_token': 'refresh-$version',
  'token_type': 'Bearer',
  'expires_in': 900,
  'user': {'id': account},
};

class _MemoryStorage implements MobileSessionStorage {
  final values = <String, String>{};

  @override
  Future<void> delete(String entry) async => values.remove(entry);
  @override
  Future<String?> read(String entry) async => values[entry];
  @override
  Future<void> write(String entry, String value) async => values[entry] = value;
}

void main() {
  late _MemoryStorage storage;
  late MemoryExitStore exitStore;
  late SessionController session;
  late bool offline;
  late bool institutional;
  late int renewals;
  late int logouts;
  late String device;
  late MockClient client;

  late MobileAccessSession auth;
  MobileAccessSession createAuth(SessionController controller) =>
      MobileAccessSession(
        config: ApiConfig.parse('http://localhost:8000') as ApiConfigured,
        httpClient: client,
        session: controller,
        storage: storage,
        exitStore: exitStore,
      );

  Future<AccessResult> signIn() => auth.signIn(
    identifier: 'productor@example.test',
    password: 'contraseña sintética',
  );

  setUp(() {
    storage = _MemoryStorage();
    exitStore = MemoryExitStore();
    session = SessionController();
    institutional = false;
    offline = false;
    renewals = 0;
    logouts = 0;
    client = MockClient((request) async {
      if (offline) throw http.ClientException('sin conexión de ensayo');
      switch (request.url.path) {
        case '/api/v1/auth/login/':
          final params = jsonDecode(request.body) as Map<String, Object?>;
          expect(params['identifier'], 'productor@example.test');
          expect(params['password'], 'contraseña sintética');
          expect(params['client_type'], 'MOBILE');
          expect(request.headers['authorization'], isNull);
          device = params['device_id']! as String;
          expect(device, matches(RegExp(r'^[a-f0-9-]{36}$')));
          return reply(credentials('initial'));
        case '/api/v1/auth/me/':
          expect(
            request.headers['authorization'],
            startsWith('Bearer access-'),
          );
          return reply({
            'id': account,
            'nombre': 'Productora de ensayo',
            'device_id': device,
            'memberships': [
              {
                'scope_type': 'ASSOCIATION',
                'scope_id': association,
                'scope_name': 'Asociación de ensayo',
                'profile': 'ASSOCIATION_ADMIN',
                'permissions': ['affiliation.resolve'],
                'principal': true,
              },
              if (!institutional)
                {
                  'scope_type': 'RANCH',
                  'scope_id': ranch,
                  'scope_name': 'Rancho de ensayo',
                  'profile': 'OWNER',
                  'permissions': ['animal.read', 'animal.capture'],
                  'principal': false,
                },
            ],
          });
        case '/api/v1/auth/refresh/':
          renewals++;
          expect(jsonDecode(request.body), {
            'refresh_token': 'refresh-initial',
          });
          return reply(credentials('renewed'));
        case '/api/v1/auth/logout/':
          logouts++;
          expect(jsonDecode(request.body), {
            'refresh_token': 'refresh-initial',
          });
          return http.Response('', 204);
        default:
          fail('Solicitud inesperada: ${request.url.path}');
      }
    });
    auth = createAuth(session);
  });

  tearDown(() {
    session.dispose();
    client.close();
  });

  test(
    'inicia sesión móvil y obtiene permisos del rancho desde auth/me',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      final active = session.state as ActiveSession;
      expect(active.account.id, account);
      expect(active.activeRanch?.id, ranch);
      expect(active.memberships, hasLength(1));
      expect(active.effectivePermissions, {
        'animal.read',
        'animal.capture',
        'animals.view',
        'animals.create',
      });
      expect(await auth.accessToken(), 'access-initial');
      expect(storage.values.values.join(), contains('refresh-initial'));
      expect(storage.values.values.join(), isNot(contains('access-initial')));
    },
  );

  test('revoca el token de una cuenta exclusivamente institucional', () async {
    institutional = true;
    expect(await signIn(), AccessResult.institutionalAccount);
    expect(session.state, isA<NoSession>());
    expect(await auth.accessToken(), isNull);
    expect(logouts, 1);
    expect(storage.values.values, [device]);
  });

  test(
    'un reinicio no restaura una sesión que ya había iniciado el cierre',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      await SessionExitRecords(exitStore).markCredentialRemoval(account);
      final reopened = SessionController();
      addTearDown(reopened.dispose);
      auth = createAuth(reopened);
      await auth.restore();
      expect(reopened.state, isA<NoSession>());
      expect(renewals, 0);
      expect(await auth.surrender(account), 'refresh-initial');
    },
  );

  test(
    'restaura el contexto sin red y renueva una vez al reconectar',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      final reopened = SessionController();
      addTearDown(reopened.dispose);
      auth = createAuth(reopened);
      offline = true;
      await auth.restore();
      expect((reopened.state as ActiveSession).activeRanch?.id, ranch);
      expect(await auth.accessToken(), isNull);

      offline = false;
      expect(await Future.wait([auth.accessToken(), auth.accessToken()]), [
        'access-renewed',
        'access-renewed',
      ]);
      expect(renewals, 1);
      expect(storage.values.values.join(), contains('refresh-renewed'));
    },
  );

  test(
    'retira el refresh solo después de cerrar la cuenta correspondiente',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      expect(await auth.surrender(account), isNull);
      session.clear();
      expect(await auth.surrender(association), isNull);
      expect(await auth.surrender(account), 'refresh-initial');
      expect(await auth.surrender(account), isNull);
      expect(storage.values.values, [device]);
    },
  );
}
