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
const otherRanch = '42cafeb9-4e84-4dcb-a66a-ef9ab11b0db4';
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
  late bool initiallyNoLinks;
  late bool strictContacts;
  late bool phoneVerified;
  late bool alteredGrants;
  late bool secondRanch;
  late int? denialStatus;
  late int? refreshDenialStatus;
  late bool otherDevice;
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
    initiallyNoLinks = false;
    strictContacts = false;
    phoneVerified = false;
    alteredGrants = false;
    secondRanch = false;
    denialStatus = null;
    refreshDenialStatus = null;
    otherDevice = false;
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
          if (denialStatus != null) {
            return http.Response('', denialStatus!);
          }
          return reply({
            'id': account,
            'nombre': 'Productora de ensayo',
            'device_id': otherDevice ? association : device,
            'contact_verification_required': strictContacts,
            'phone_verified': phoneVerified,
            'email_verified': false,
            'telefono': '+12025550199',
            'email': 'productor@example.test',
            'memberships': [
              if (!initiallyNoLinks)
                {
                  'scope_type': 'ASSOCIATION',
                  'scope_id': association,
                  'scope_name': 'Asociación de ensayo',
                  'profile': 'ASSOCIATION_ADMIN',
                  'permissions': ['affiliation.resolve'],
                  'principal': true,
                },
              if (!institutional && !initiallyNoLinks)
                {
                  'scope_type': 'RANCH',
                  'scope_id': ranch,
                  'scope_name': 'Rancho de ensayo',
                  'profile': 'OWNER',
                  'permissions': [
                    'animal.read',
                    if (!alteredGrants) 'animal.capture',
                  ],
                  'principal': false,
                },
              if (secondRanch && !institutional && !initiallyNoLinks)
                {
                  'scope_type': 'RANCH',
                  'scope_id': otherRanch,
                  'scope_name': 'Rancho secundario',
                  'profile': 'WORKER',
                  'permissions': ['measurement.capture'],
                  'principal': false,
                },
            ],
          });
        case '/api/v1/auth/phone-verifications/':
          expect(jsonDecode(request.body), {'telefono': '+12025550199'});
          expect(request.headers['authorization'], 'Bearer access-initial');
          return reply({
            'challenge_id': association,
            'status': 'PENDING',
          }, status: 202);
        case '/api/v1/auth/verifications/$association/confirm/':
          expect(jsonDecode(request.body), {'code': '012345'});
          phoneVerified = true;
          return reply({
            'challenge_id': association,
            'status': 'VERIFIED',
            'channel': 'PHONE',
          });
        case '/api/v1/auth/refresh/':
          renewals++;
          if (refreshDenialStatus != null) {
            return http.Response('', refreshDenialStatus!);
          }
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

  test('revalida el perfil en línea y rechaza alcance distinto', () async {
    expect(await signIn(), AccessResult.authenticated);
    final active = session.state as ActiveSession;
    expect(await auth.verifyOnlineProfile(active), isTrue);
    alteredGrants = true;
    expect(await auth.verifyOnlineProfile(active), isFalse);
    expect(identical(session.state, active), isTrue);
  });

  test(
    'verifica el teléfono propio y carga permisos solo después de auth/me',
    () async {
      strictContacts = true;
      expect(await signIn(), AccessResult.authenticated);
      final restricted = session.state as ActiveSession;
      expect(restricted.memberships, isEmpty);
      final contacts = (await auth.loadPendingContacts(restricted))!;
      expect(
        await contacts.service.sendCode(ContactChannel.phone, '+12025550000'),
        VerificationSendResult.unavailable,
      );
      expect(
        await contacts.service.sendCode(ContactChannel.phone, contacts.phone!),
        VerificationSendResult.sent,
      );
      expect(
        await contacts.service.verifyCode(
          ContactChannel.phone,
          contacts.phone!,
          '012345',
        ),
        VerificationResult.verified,
      );
      expect(identical(session.state, restricted), isTrue);
      expect(await auth.refreshVerifiedProfile(restricted), isTrue);
      expect(
        (session.state as ActiveSession).effectivePermissions,
        contains('animals.view'),
      );
      expect(
        await contacts.service.sendCode(ContactChannel.phone, contacts.phone!),
        VerificationSendResult.unavailable,
      );
      expect(storage.values.values.join(), isNot(contains('+12025550199')));
    },
  );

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
    'la política estricta impide abrir un rancho sin verificar ningún contacto',
    () async {
      strictContacts = true;
      expect(await signIn(), AccessResult.authenticated);
      final current = session.state as ActiveSession;
      expect(current.account.needsContactVerification, isTrue);
      expect(current.memberships, isEmpty);
    },
  );

  test('un acceso confirmado con el servidor caído se retoma desde el almacén seguro', () async {
    expect(await signIn(), AccessResult.authenticated);
    offline = true;
    expect(await auth.refreshMembership(account, ranch), isFalse);
    expect(await auth.pendingMembership(account), ranch);
    final reopened = SessionController();
    addTearDown(reopened.dispose);
    final next = createAuth(reopened);
    await next.restore();
    expect(await next.pendingMembership(account), ranch);
    expect(await next.pendingMembership(association), isNull);
    offline = false;
    expect(await next.refreshMembership(account, ranch), isTrue);
    expect(await next.pendingMembership(account), isNull);
  });

  test('incorpora el primer rancho solamente con los permisos revalidados por auth/me', () async {
    initiallyNoLinks = true;
    expect(await signIn(), AccessResult.authenticated);
    expect((session.state as ActiveSession).memberships, isEmpty);
    expect(await auth.refreshMembership(account, ranch), isFalse);
    initiallyNoLinks = false;
    expect(await auth.refreshMembership(association, ranch), isFalse);
    expect(await auth.refreshMembership(account, ranch), isTrue);
    final current = session.state as ActiveSession;
    expect(current.activeRanch?.id, ranch);
    expect(current.effectivePermissions, contains('animal.capture'));
    expect(storage.values.values.join(), contains('animal.capture'));
  });

  test(
    'solo envía un registro con la versión del aviso presentada y aceptada',
    () async {
      var requests = 0;
      final server = MockClient((request) async {
        requests++;
        expect(request.url.path, '/api/v1/auth/register/');
        expect(request.headers['authorization'], isNull);
        expect(jsonDecode(request.body), {
          'nombre': 'Cuenta de ensayo',
          'telefono': '+12025550123',
          'email': 'registro@example.test',
          'password': 'una frase de prueba larga',
          'privacy_notice_version': 'ensayo',
          'privacy_accepted': true,
        });
        return reply({'id': account}, status: 201);
      });
      addTearDown(server.close);
      final service = MobileAccessSession(
        config: ApiConfig.parse('http://localhost:8000') as ApiConfigured,
        httpClient: server,
        session: session,
        storage: storage,
        exitStore: exitStore,
        noticeVersion: 'ensayo',
        noticeText: 'Texto del aviso de ensayo.',
      );
      Future<AccessResult> register(String? accepted) => service.register(
        name: 'Cuenta de ensayo',
        email: 'registro@example.test',
        phone: '+12025550123',
        password: 'una frase de prueba larga',
        acceptedNoticeVersion: accepted,
      );
      expect(await register(null), AccessResult.unavailable);
      expect(await register('otra'), AccessResult.unavailable);
      expect(requests, 0);
      expect(await register('ensayo'), AccessResult.registered);
      expect(requests, 1);
      expect(session.state, isA<NoSession>());
    },
  );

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

  test('conserva el rancho elegido al reiniciar sin señal', () async {
    secondRanch = true;
    expect(await signIn(), AccessResult.authenticated);
    final original = session.state as ActiveSession;
    expect(original.activeRanch?.id, ranch);
    expect(await auth.selectRanch(original, association), isFalse);
    expect(session.state, same(original));
    expect(await auth.selectRanch(original, otherRanch), isTrue);
    expect(await auth.selectRanch(original, ranch), isFalse);

    final reopened = SessionController();
    addTearDown(reopened.dispose);
    offline = true;
    await createAuth(reopened).restore();
    final restored = reopened.state as ActiveSession;
    expect(restored.activeRanch?.id, otherRanch);
    expect(restored.effectivePermissions, {
      'measurement.capture',
      'weights.capture',
    });
  });

  test(
    'al reiniciar online conserva solo selecciones todavía autorizadas',
    () async {
      secondRanch = true;
      expect(await signIn(), AccessResult.authenticated);
      expect(
        await auth.selectRanch(session.state as ActiveSession, otherRanch),
        isTrue,
      );

      final restored = SessionController();
      addTearDown(restored.dispose);
      await createAuth(restored).restore();
      expect((restored.state as ActiveSession).activeRanch?.id, otherRanch);
    },
  );

  test(
    'al reiniciar online descarta la selección si se retiró el vínculo',
    () async {
      secondRanch = true;
      expect(await signIn(), AccessResult.authenticated);
      expect(
        await auth.selectRanch(session.state as ActiveSession, otherRanch),
        isTrue,
      );
      secondRanch = false;

      final restored = SessionController();
      addTearDown(restored.dispose);
      await createAuth(restored).restore();
      final current = restored.state as ActiveSession;
      expect(current.activeRanch?.id, ranch);
      expect(current.memberships.map((link) => link.ranch.id), [ranch]);
    },
  );

  test(
    'revalidar conserva un contexto idéntico y distingue una caída de red',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      final current = session.state as ActiveSession;
      expect(
        await auth.revalidateOperationalProfile(current),
        OperationalProfileStatus.current,
      );
      expect(session.state, same(current));

      offline = true;
      expect(
        await auth.revalidateOperationalProfile(current),
        OperationalProfileStatus.unavailable,
      );
      expect(session.state, same(current));
    },
  );

  test(
    'revalidar sustituye el vínculo retirado y guarda los permisos nuevos',
    () async {
      secondRanch = true;
      expect(await signIn(), AccessResult.authenticated);
      expect(
        await auth.selectRanch(session.state as ActiveSession, otherRanch),
        isTrue,
      );
      final previous = session.state as ActiveSession;
      secondRanch = false;
      alteredGrants = true;
      expect(
        await auth.revalidateOperationalProfile(previous),
        OperationalProfileStatus.updated,
      );
      final current = session.state as ActiveSession;
      expect(current.activeRanch?.id, ranch);
      expect(current.effectivePermissions, {'animal.read', 'animals.view'});
      expect(
        await auth.revalidateOperationalProfile(previous),
        OperationalProfileStatus.unavailable,
      );

      final restored = SessionController();
      addTearDown(restored.dispose);
      offline = true;
      await createAuth(restored).restore();
      final reopened = restored.state as ActiveSession;
      expect(reopened.memberships.map((link) => link.ranch.id), [ranch]);
      expect(reopened.effectivePermissions, current.effectivePermissions);
    },
  );

  test(
    'un rechazo de perfil elimina la sesión y evita reabrirla sin red',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      final current = session.state as ActiveSession;
      denialStatus = 401;
      expect(
        await auth.revalidateOperationalProfile(current),
        OperationalProfileStatus.denied,
      );
      expect(session.state, isA<NoSession>());
      expect(storage.values.values, [device]);
    },
  );

  test('un rechazo al renovar un acceso restaurado borra la sesión', () async {
    expect(await signIn(), AccessResult.authenticated);
    final restored = SessionController();
    addTearDown(restored.dispose);
    final resumed = createAuth(restored);
    offline = true;
    await resumed.restore();
    final previous = restored.state as ActiveSession;

    offline = false;
    refreshDenialStatus = 403;
    expect(
      await resumed.revalidateOperationalProfile(previous),
      OperationalProfileStatus.denied,
    );
    expect(restored.state, isA<NoSession>());
    expect(storage.values.values, [device]);
  });

  test(
    'un perfil emitido para otro dispositivo no conserva el acceso',
    () async {
      expect(await signIn(), AccessResult.authenticated);
      final current = session.state as ActiveSession;
      otherDevice = true;
      expect(
        await auth.revalidateOperationalProfile(current),
        OperationalProfileStatus.denied,
      );
      expect(session.state, isA<NoSession>());
      expect(storage.values.values, [device]);
    },
  );
}
