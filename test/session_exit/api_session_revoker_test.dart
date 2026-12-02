// Revocación de la sesión del dispositivo en OviAPI (`POST auth/logout/`,
// DOC-002 §1.6.3 y ADR-004).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/session_exit/api_session_revoker.dart';
import 'package:ovimobile/session_exit/session_exit_ports.dart';

import '../support/fixtures.dart';

const _token = 'renovacion-ficticia-1';

http.Response _error(int status, String code) {
  const requestId = 'req-prueba-cierre';
  return http.Response(
    jsonEncode({
      'success': false,
      'error': {'code': code, 'message': 'Mensaje ficticio.', 'details': []},
      'meta': {'request_id': requestId},
    }),
    status,
    headers: {'content-type': 'application/json', 'x-request-id': requestId},
  );
}

ApiSessionRevoker _revoker(MockClientHandler handler) => ApiSessionRevoker(
  ApiClient(config: testConfig, httpClient: MockClient(handler)),
);

void main() {
  test('envía solo la renovación, sin Authorization, a auth/logout/', () async {
    late http.Request sent;
    final revoker = _revoker((request) async {
      sent = request;
      return http.Response('', 204, headers: {'x-request-id': 'req-1'});
    });

    expect(await revoker.revoke(_token), RemoteRevocation.confirmed);
    expect(sent.method, 'POST');
    expect(sent.url.toString(), '$testBaseUrl/api/v1/auth/logout/');
    expect(jsonDecode(sent.body), {'refresh_token': _token});
    expect(sent.headers.containsKey('authorization'), isFalse);
    expect(sent.url.query, isEmpty);
  });

  test('401: el servidor ya no reconoce la credencial', () async {
    final revoker = _revoker(
      (_) async => _error(401, 'AUTHENTICATION_REQUIRED'),
    );
    expect(await revoker.revoke(_token), RemoteRevocation.notRecognized);
  });

  for (final status in [404, 408, 429, 500, 503]) {
    test('$status: se reintenta después', () async {
      final revoker = _revoker((_) async => _error(status, 'ERROR_FICTICIO'));
      expect(await revoker.revoke(_token), RemoteRevocation.unreachable);
    });
  }

  for (final (status, code) in [
    (400, 'VALIDATION_ERROR'),
    (403, 'PERMISSION_DENIED'),
  ]) {
    test('$status: repetirlo no cambia nada', () async {
      final revoker = _revoker((_) async => _error(status, code));
      expect(await revoker.revoke(_token), RemoteRevocation.refused);
    });
  }

  test('sin red no se da por revocada', () async {
    final revoker = _revoker(
      (_) async => throw http.ClientException('sin red de prueba'),
    );
    expect(await revoker.revoke(_token), RemoteRevocation.unreachable);
  });

  test('una respuesta que no es de OviAPI no se da por revocada', () async {
    // Por ejemplo, la página de un portal cautivo que responde 200.
    final revoker = _revoker(
      (_) async => http.Response(
        '<html>Portal ficticio</html>',
        200,
        headers: {'content-type': 'text/html'},
      ),
    );
    expect(await revoker.revoke(_token), RemoteRevocation.unreachable);
  });
}
