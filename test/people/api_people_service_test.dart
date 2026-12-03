import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/people/api_people_service.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/session/session_models.dart';

const _operationId = '3f2b8c1e-4d5a-4b6c-8d7e-9f0a1b2c3d4e';
const _otherOperationId = '5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d';
const _ranchId = '8a1f0c2e-1b2c-4d3e-8f40-5a6b7c8d9e0f';
const _invitationId = 'b7c6d5e4-f3a2-4b1c-9d8e-7f6a5b4c3d2e';
const _otherInvitationId = 'e1e2e3e4-f5f6-4a7b-8c9d-0e1f2a3b4c5d';
const _memberId = 'c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f';
const _otherMemberId = 'f0e1d2c3-b4a5-4968-8776-655443322110';
const _userId = 'd0000000-0000-4000-8000-000000000001';
const _ownerId = 'd0000000-0000-4000-8000-000000000002';
const _phone = '+5200000000001';
const _reason = 'Motivo ficticio de prueba';
const _requestId = 'req-prueba-personas';
const _base = 'https://api-prueba.example.test/api/v1/';
final _config =
    ApiConfig.parse('https://api-prueba.example.test') as ApiConfigured;

// Ayudantes del envoltorio ADR-001/ADR-002, copiados del estilo de
// `test/ranches/api_ranch_service_test.dart`.

http.Response envelope(
  Map<String, Object?> body,
  int status, {
  String? requestId = _requestId,
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': ?requestId},
);

http.Response success(
  Object? data,
  int status, {
  Map<String, Object?> meta = const {},
}) => envelope({
  'success': true,
  'data': data,
  'meta': {'request_id': _requestId, ...meta},
}, status);

http.Response failure(
  int status,
  String code, {
  String message = 'Mensaje del servidor.',
  List<Map<String, Object?>> details = const [],
  Map<String, Object?> meta = const {},
}) => envelope({
  'success': false,
  'error': {'code': code, 'message': message, 'details': details},
  'meta': {'request_id': _requestId, ...meta},
}, status);

Map<String, Object?> detail(String? field, String message) => {
  'field': field,
  'code': 'INVALID_VALUE',
  'message': message,
};

Map<String, Object?> pagination({
  int page = 1,
  int pageSize = 100,
  int totalItems = 1,
}) {
  final pages = totalItems == 0 ? 1 : (totalItems + pageSize - 1) ~/ pageSize;
  return {
    'pagination': {
      'page': page,
      'page_size': pageSize,
      'total_items': totalItems,
      'total_pages': pages,
      'has_next': page < pages,
      'has_previous': page > 1,
    },
  };
}

Map<String, Object?> receipt({
  String operationId = _operationId,
  String status = 'REJECTED',
}) => {
  'receipt': {
    'operation_id': operationId,
    'status': status,
    'received_at': '2026-11-30T18:00:00Z',
    'resource_id': null,
    'resource_version': null,
  },
};

Map<String, Object?> invitationData({Map<String, Object?> extra = const {}}) =>
    {
      'id': _invitationId,
      'version': 2,
      'telefono': _phone,
      'profile': 'WORKER',
      'permissions': ['animals.view'],
      'status': 'PENDING',
      'expires_at': '2026-12-08T18:00:00Z',
      'ranch_id': _ranchId,
      ...extra,
    };

Map<String, Object?> memberData({Map<String, Object?> extra = const {}}) => {
  'id': _memberId,
  'version': 4,
  'user_id': _userId,
  'profile': 'WORKER',
  'permissions': ['animals.view'],
  'status': 'ACTIVE',
  'valid_from': '2026-11-20T18:00:00Z',
  'valid_until': null,
  ...extra,
};

Map<String, Object?> ranchData({Map<String, Object?> extra = const {}}) => {
  'id': _ranchId,
  'version': 1,
  'created_at': '2026-11-20T18:00:00Z',
  'updated_at': '2026-11-20T18:00:00Z',
  'nombre': 'Rancho Ficticio',
  'pais': 'MX',
  'estado': 'Jalisco',
  'municipio': 'Municipio Ficticio',
  'localidad': 'Localidad Ficticia',
  'ubicacion_descriptiva': 'A dos kilómetros del entronque ficticio',
  'timezone': 'America/Mexico_City',
  'upp': null,
  'affiliation': null,
  ...extra,
};

final RanchInvitation _invitation = RanchInvitation.tryParse(invitationData())!;
final RanchMember _member = RanchMember.tryParse(memberData())!;

PeopleOperation inviteOp({String operationId = _operationId}) =>
    PeopleOperation.invite(
      operationId: operationId,
      ranchId: _ranchId,
      ranchName: 'Rancho Ficticio',
      phone: _phone,
      profile: 'WORKER',
      permissions: const ['animals.view', 'weights.capture'],
    );

PeopleOperation cancelOp() => PeopleOperation.cancelInvitation(
  operationId: _operationId,
  ranchId: _ranchId,
  ranchName: 'Rancho Ficticio',
  invitation: _invitation,
  reason: _reason,
);

PeopleOperation resendOp() => PeopleOperation.resendInvitation(
  operationId: _operationId,
  ranchId: _ranchId,
  ranchName: 'Rancho Ficticio',
  invitation: _invitation,
);

PeopleOperation permissionsOp() => PeopleOperation.changePermissions(
  operationId: _operationId,
  ranchId: _ranchId,
  ranchName: 'Rancho Ficticio',
  member: _member,
  permissions: const ['animals.view', 'weights.capture'],
  reason: _reason,
);

PeopleOperation revokeOp() => PeopleOperation.revokeMember(
  operationId: _operationId,
  ranchId: _ranchId,
  ranchName: 'Rancho Ficticio',
  member: _member,
  reason: _reason,
);

PeopleOperation acceptOp({RanchInvitation? invitation}) =>
    PeopleOperation.acceptInvitation(
      operationId: _operationId,
      invitation: invitation ?? _invitation,
    );

PeopleOperation rejectOp({String? reason}) => PeopleOperation.rejectInvitation(
  operationId: _operationId,
  invitation: _invitation,
  reason: reason,
);

/// Consulta de acuses que solo registra lo que se le pide.
final class _RecordingLookup implements OperationReceiptLookup {
  final List<String> asked = [];

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    asked.add(operationId);
    return const ReceiptAbsent(supportReference: 'req-acuse');
  }
}

void main() {
  late List<http.Request> requests;

  ApiPeopleService serviceFor(
    FutureOr<http.Response> Function(http.Request) handler, {
    Duration timeout = const Duration(seconds: 5),
  }) {
    requests = [];
    return ApiPeopleService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
        accessTokenProvider: () => 'token-de-prueba',
        timeout: timeout,
      ),
    );
  }

  Map<String, Object?> sentBody(http.Request request) =>
      jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, Object?>;

  group('Rutas y métodos de lectura', () {
    for (final (label, call, url)
        in <(String, Future<Object?> Function(ApiPeopleService), String)>[
          (
            'vínculos del rancho',
            (s) => s.listMembers(_ranchId),
            '${_base}ranches/$_ranchId/members/?page=1&page_size=100',
          ),
          (
            'invitaciones del rancho, página 2',
            (s) => s.listRanchInvitations(_ranchId, page: 2),
            '${_base}ranches/$_ranchId/invitations/?page=2&page_size=100',
          ),
          (
            'invitaciones propias, página 3',
            (s) => s.listOwnInvitations(page: 3),
            '${_base}invitations/?page=3&page_size=100',
          ),
          (
            'perfiles versionados',
            (s) => s.loadPermissionProfiles(),
            '${_base}permission-profiles/',
          ),
          (
            'rancho',
            (s) => s.loadRanch(_ranchId),
            '${_base}ranches/$_ranchId/',
          ),
        ]) {
      test('$label: GET $url', () async {
        final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
        await call(service);
        final request = requests.single;
        expect(request.method, 'GET');
        expect(request.url.toString(), url);
        expect(request.headers['Authorization'], 'Bearer token-de-prueba');
      });
    }

    test('una página menor que 1 se rechaza sin enviar nada', () async {
      final service = serviceFor((_) => success([], 200));
      await expectLater(
        service.listMembers(_ranchId, page: 0),
        throwsArgumentError,
      );
      expect(requests, isEmpty);
    });

    test('un ranchId que no es UUID no produce ninguna solicitud', () async {
      final service = serviceFor((_) => success([], 200, meta: pagination()));
      for (final id in ['rancho-1', '../otra/', '$_ranchId/members']) {
        expect(await service.listMembers(id), isA<PeopleReadFailed>());
        expect(await service.listRanchInvitations(id), isA<PeopleReadFailed>());
        expect(await service.loadRanch(id), isA<PeopleReadFailed>());
      }
      expect(requests, isEmpty);
    });
  });

  group('Rutas, métodos y cuerpos de escritura', () {
    for (final (label, operation, method, url, body)
        in <(String, PeopleOperation Function(), String, String, Object)>[
          (
            'invitar',
            inviteOp,
            'POST',
            '${_base}ranches/$_ranchId/invitations/',
            {
              'operation_id': _operationId,
              'telefono': _phone,
              'profile': 'WORKER',
              'permissions': ['animals.view', 'weights.capture'],
            },
          ),
          (
            'cancelar invitación',
            cancelOp,
            'POST',
            '${_base}ranches/$_ranchId/invitations/$_invitationId/cancel/',
            {
              'operation_id': _operationId,
              'base_version': 2,
              'motivo': _reason,
            },
          ),
          (
            'reenviar invitación',
            resendOp,
            'POST',
            '${_base}ranches/$_ranchId/invitations/$_invitationId/resend/',
            {'operation_id': _operationId, 'base_version': 2},
          ),
          (
            'cambiar permisos',
            permissionsOp,
            'PATCH',
            '${_base}ranches/$_ranchId/members/$_memberId/permissions/',
            {
              'operation_id': _operationId,
              'base_version': 4,
              'permissions': ['animals.view', 'weights.capture'],
              'motivo': _reason,
            },
          ),
          (
            'retirar acceso',
            revokeOp,
            'POST',
            '${_base}ranches/$_ranchId/members/$_memberId/revoke/',
            {
              'operation_id': _operationId,
              'base_version': 4,
              'motivo': _reason,
            },
          ),
          (
            'aceptar invitación',
            acceptOp,
            'POST',
            '${_base}invitations/$_invitationId/accept/',
            {'operation_id': _operationId, 'base_version': 2},
          ),
          (
            'rechazar invitación con motivo',
            () => rejectOp(reason: _reason),
            'POST',
            '${_base}invitations/$_invitationId/reject/',
            {
              'operation_id': _operationId,
              'base_version': 2,
              'motivo': _reason,
            },
          ),
          (
            'rechazar invitación sin motivo',
            rejectOp,
            'POST',
            '${_base}invitations/$_invitationId/reject/',
            {'operation_id': _operationId, 'base_version': 2},
          ),
        ]) {
      test('$label: $method $url con cuerpo exacto', () async {
        final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
        await service.send(operation());
        final request = requests.single;
        expect(request.method, method);
        expect(request.url.toString(), url);
        expect(
          request.headers['Content-Type'],
          'application/json; charset=utf-8',
        );
        expect(request.headers['Authorization'], 'Bearer token-de-prueba');
        expect(sentBody(request), body);
      });
    }

    test('aceptar una invitación sin ranch_id usa solo la ruta de cuenta', () {
      final invitation = RanchInvitation.tryParse(
        {...invitationData()}..remove('ranch_id'),
      )!;
      expect(
        peopleOperationPath(acceptOp(invitation: invitation)),
        'invitations/$_invitationId/accept/',
      );
    });
  });

  group('Listas', () {
    test('vínculos válidos con paginación de ADR-003 y hasNext', () async {
      final service = serviceFor(
        (_) => success(
          [
            memberData(),
            memberData(
              extra: {
                'id': _otherMemberId,
                'user_id': _ownerId,
                'profile': 'OWNER',
              },
            ),
          ],
          200,
          meta: pagination(totalItems: 150),
        ),
      );
      final result =
          await service.listMembers(_ranchId) as PeopleListLoaded<RanchMember>;
      expect(result.items.map((m) => m.id), [_memberId, _otherMemberId]);
      expect(result.items.first.status, MembershipStatus.active);
      expect(result.page, 1);
      expect(result.hasNext, isTrue);
    });

    test('última página: hasNext falso', () async {
      final service = serviceFor(
        (_) => success(
          [invitationData()],
          200,
          meta: pagination(page: 2, totalItems: 101),
        ),
      );
      final result = await service.listRanchInvitations(
        _ranchId,
        page: 2,
      ) as PeopleListLoaded<RanchInvitation>;
      expect(result.items.single.id, _invitationId);
      expect(result.page, 2);
      expect(result.hasNext, isFalse);
    });

    test('invitaciones propias válidas', () async {
      final service = serviceFor(
        (_) => success(
          [
            invitationData(
              extra: {'status': 'ACCEPTED', 'ranch_name': 'Las Lomas'},
            ),
            {
              'association_id': _ranchId,
              'association_name': 'Asociación de prueba',
            },
          ],
          200,
          meta: pagination(),
        ),
      );
      final result =
          await service.listOwnInvitations()
              as PeopleListLoaded<RanchInvitation>;
      expect(result.items.single.status, InvitationStatus.accepted);
      expect(result.items.single.ranchName, 'Las Lomas');
      expect(result.hasNext, isFalse);
    });

    test('lista vacía', () async {
      final service = serviceFor(
        (_) => success([], 200, meta: pagination(totalItems: 0)),
      );
      final result =
          await service.listMembers(_ranchId) as PeopleListLoaded<RanchMember>;
      expect(result.items, isEmpty);
    });

    for (final (label, response) in <(String, http.Response Function())>[
      (
        'un elemento fuera de contrato invalida la página',
        () => success(
          [
            memberData(),
            memberData(extra: {'id': 'vinculo-2'}),
          ],
          200,
          meta: pagination(totalItems: 2),
        ),
      ),
      ('sin paginación', () => success([memberData()], 200)),
      (
        'page_size distinto del pedido',
        () => success([memberData()], 200, meta: pagination(pageSize: 25)),
      ),
      (
        'página distinta de la pedida',
        () => success(
          [memberData()],
          200,
          meta: pagination(page: 2, totalItems: 150),
        ),
      ),
      (
        'data que no es lista',
        () => success({'results': []}, 200, meta: pagination()),
      ),
      ('estado 201', () => success([memberData()], 201, meta: pagination())),
    ]) {
      test('falla: $label', () async {
        final service = serviceFor((_) => response());
        final result = await service.listMembers(_ranchId);
        expect(result, isA<PeopleReadFailed<RanchMember>>());
        final failed = result as PeopleReadFailed<RanchMember>;
        expect(failed.denied, isFalse);
        expect(failed.supportReference, _requestId);
      });
    }

    for (final (status, code) in [
      (403, 'PERMISSION_DENIED'),
      (404, 'NOT_FOUND'),
    ]) {
      test('$status $code → falla con denied', () async {
        final service = serviceFor((_) => failure(status, code));
        final result = await service.listRanchInvitations(
          _ranchId,
        ) as PeopleReadFailed<RanchInvitation>;
        expect(result.denied, isTrue);
        expect(result.supportReference, _requestId);
      });
    }

    test('500 → falla sin denied', () async {
      final service = serviceFor((_) => failure(500, 'INTERNAL_ERROR'));
      final result =
          await service.listOwnInvitations()
              as PeopleReadFailed<RanchInvitation>;
      expect(result.denied, isFalse);
    });

    test('transporte → falla sin denied', () async {
      final service = serviceFor((_) => throw http.ClientException('sin red'));
      final result =
          await service.listMembers(_ranchId) as PeopleReadFailed<RanchMember>;
      expect(result.denied, isFalse);
      expect(result.supportReference, isNull);
    });
  });

  group('loadPermissionProfiles', () {
    test('lee la forma de OviAPI', () async {
      final service = serviceFor(
        (_) => success([
          {
            'code': 'WORKER',
            'version': '1.0',
            'permissions': ['animals.view', 'weights.capture'],
            'requires_professional_accreditation': false,
          },
          {
            'code': 'PRIVATE_VETERINARIAN',
            'version': '1.0',
            'permissions': ['health.capture'],
            'requires_professional_accreditation': true,
          },
        ], 200),
      );
      final result =
          await service.loadPermissionProfiles() as PermissionProfilesLoaded;
      expect(result.profiles.limitsFor('WORKER'), {
        'animals.view',
        'weights.capture',
      });
      expect(result.profiles.limitsFor('PRIVATE_VETERINARIAN'), {
        'health.capture',
      });
      expect(result.profiles.limitsFor('OWNER'), isNull);
    });

    test('forma distinta → falla', () async {
      final service = serviceFor((_) => success({'WORKER': <String>[]}, 200));
      final result = await service.loadPermissionProfiles();
      expect(result, isA<PeopleReadFailed>());
      expect((result as PeopleReadFailed).denied, isFalse);
    });

    test('403 → falla con denied', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final result = await service.loadPermissionProfiles() as PeopleReadFailed;
      expect(result.denied, isTrue);
    });
  });

  group('loadRanch', () {
    test('entrega officialOwnerId cuando viene con forma de UUID', () async {
      final service = serviceFor(
        (_) => success(
          ranchData(extra: {'official_owner_id': _ownerId.toUpperCase()}),
          200,
        ),
      );
      final result = await service.loadRanch(_ranchId) as RanchDetailLoaded;
      expect(result.ranch.id, _ranchId);
      expect(result.officialOwnerId, _ownerId);
    });

    test('sin official_owner_id → null', () async {
      final service = serviceFor((_) => success(ranchData(), 200));
      final result = await service.loadRanch(_ranchId) as RanchDetailLoaded;
      expect(result.officialOwnerId, isNull);
    });

    for (final value in <Object?>['dueño-1', 7, null]) {
      test('official_owner_id sin forma de UUID ($value) → null', () async {
        final service = serviceFor(
          (_) => success(ranchData(extra: {'official_owner_id': value}), 200),
        );
        final result = await service.loadRanch(_ranchId) as RanchDetailLoaded;
        expect(result.officialOwnerId, isNull);
      });
    }

    test('un rancho con otro id que el pedido → falla', () async {
      final service = serviceFor(
        (_) => success(
          ranchData(
            extra: {
              'id': '1b2c3d4e-5f60-4718-8293-a4b5c6d7e8f9',
              'official_owner_id': _ownerId,
            },
          ),
          200,
        ),
      );
      final result = await service.loadRanch(_ranchId);
      expect(result, isA<PeopleReadFailed>());
    });

    test('data que no es Rancho → falla', () async {
      final service = serviceFor((_) => success({'id': _ranchId}, 200));
      expect(await service.loadRanch(_ranchId), isA<PeopleReadFailed>());
    });

    test('404 → falla con denied', () async {
      final service = serviceFor((_) => failure(404, 'NOT_FOUND'));
      final result = await service.loadRanch(_ranchId) as PeopleReadFailed;
      expect(result.denied, isTrue);
    });
  });

  group('send: aplicada', () {
    test('invitar 201 con invitación', () async {
      final service = serviceFor((_) => success(invitationData(), 201));
      final result = await service.send(inviteOp()) as PeopleWriteApplied;
      expect(result.invitation!.id, _invitationId);
      expect(result.invitation!.status, InvitationStatus.pending);
      expect(result.member, isNull);
      expect(result.confirmedByReceipt, isFalse);
    });

    test('cancelar 200 con la invitación cancelada', () async {
      final service = serviceFor(
        (_) => success(
          invitationData(extra: {'status': 'CANCELLED', 'version': 3}),
          200,
        ),
      );
      final result = await service.send(cancelOp()) as PeopleWriteApplied;
      expect(result.invitation!.status, InvitationStatus.cancelled);
      expect(result.invitation!.version, 3);
    });

    test('cambiar permisos 200 con el vínculo', () async {
      final service = serviceFor(
        (_) => success(memberData(extra: {'version': 5}), 200),
      );
      final result = await service.send(permissionsOp()) as PeopleWriteApplied;
      expect(result.member!.id, _memberId);
      expect(result.member!.version, 5);
      expect(result.invitation, isNull);
    });

    test('retirar 200 con el vínculo revocado', () async {
      final service = serviceFor(
        (_) => success(
          memberData(
            extra: {'status': 'REVOKED', 'valid_until': '2026-11-30T18:00:00Z'},
          ),
          200,
        ),
      );
      final result = await service.send(revokeOp()) as PeopleWriteApplied;
      expect(result.member!.isActive, isFalse);
    });

    test('aceptar 200 con invitation y membership', () async {
      final service = serviceFor(
        (_) => success({
          'invitation': invitationData(extra: {'status': 'ACCEPTED'}),
          'membership': memberData(),
        }, 200),
      );
      final result = await service.send(acceptOp()) as PeopleWriteApplied;
      expect(result.invitation!.status, InvitationStatus.accepted);
      expect(result.member!.id, _memberId);
    });

    test('rechazar 200 con la invitación rechazada', () async {
      final service = serviceFor(
        (_) => success(invitationData(extra: {'status': 'REJECTED'}), 200),
      );
      final result = await service.send(rejectOp()) as PeopleWriteApplied;
      expect(result.invitation!.status, InvitationStatus.rejected);
    });
  });

  group('send: respuesta exitosa no reconocida → outcomeUnknown', () {
    for (final (label, operation, response)
        in <(String, PeopleOperation Function(), http.Response Function())>[
          (
            'invitar con 200 (estado inesperado)',
            inviteOp,
            () => success(invitationData(), 200),
          ),
          (
            'invitar con data que no es invitación',
            inviteOp,
            () => success({'id': _invitationId}, 201),
          ),
          ('invitar con data null', inviteOp, () => success(null, 201)),
          ('cancelar con 201', cancelOp, () => success(invitationData(), 201)),
          (
            'cancelar con otra invitación',
            cancelOp,
            () =>
                success(invitationData(extra: {'id': _otherInvitationId}), 200),
          ),
          (
            'reenviar con otra invitación',
            resendOp,
            () =>
                success(invitationData(extra: {'id': _otherInvitationId}), 200),
          ),
          (
            'cambiar permisos con otro vínculo',
            permissionsOp,
            () => success(memberData(extra: {'id': _otherMemberId}), 200),
          ),
          (
            'retirar con otro vínculo',
            revokeOp,
            () => success(memberData(extra: {'id': _otherMemberId}), 200),
          ),
          (
            'cambiar permisos con una invitación en vez de vínculo',
            permissionsOp,
            () => success(invitationData(), 200),
          ),
          (
            'aceptar con otra invitación',
            acceptOp,
            () => success({
              'invitation': invitationData(
                extra: {'id': _otherInvitationId, 'status': 'ACCEPTED'},
              ),
              'membership': memberData(),
            }, 200),
          ),
          (
            'aceptar sin membership',
            acceptOp,
            () => success({'invitation': invitationData()}, 200),
          ),
          (
            'aceptar con la invitación sola en data',
            acceptOp,
            () => success(invitationData(), 200),
          ),
          (
            '204 sin cuerpo',
            revokeOp,
            () => http.Response('', 204, headers: {'x-request-id': _requestId}),
          ),
        ]) {
      test(label, () async {
        final service = serviceFor((_) => response());
        final result = await service.send(operation()) as PeopleWriteFailed;
        expect(result.kind, PeopleFailureKind.outcomeUnknown);
        expect(result.durable, isFalse);
        expect(requests, hasLength(1));
      });
    }
  });

  group('send: 400 VALIDATION_ERROR', () {
    test('detalles por campo y generales', () async {
      final service = serviceFor(
        (_) => failure(
          400,
          'VALIDATION_ERROR',
          details: [
            detail('telefono', 'Escribe el teléfono con código de país.'),
            detail('profile', 'Perfil no admitido.'),
            detail('permissions', 'Hay un permiso fuera del perfil.'),
            detail('permissions', 'Hay un permiso que no tienes.'),
            detail('motivo', 'El motivo es muy corto.'),
            detail('operation_id', 'Identificador inválido.'),
            detail(null, 'La solicitud no es válida.'),
          ],
        ),
      );
      final result = await service.send(inviteOp()) as PeopleWriteRejected;
      expect(result.fieldMessages, {
        'telefono': 'Escribe el teléfono con código de país.',
        'profile': 'Perfil no admitido.',
        'permissions':
            'Hay un permiso fuera del perfil.\nHay un permiso que no tienes.',
        'motivo': 'El motivo es muy corto.',
      });
      expect(result.generalMessages, [
        'Identificador inválido.',
        'La solicitud no es válida.',
      ]);
    });

    test('sin detalles usa el mensaje del error como general', () async {
      final service = serviceFor(
        (_) => failure(400, 'VALIDATION_ERROR', message: 'Revisa los datos.'),
      );
      final result = await service.send(revokeOp()) as PeopleWriteRejected;
      expect(result.fieldMessages, isEmpty);
      expect(result.generalMessages, ['Revisa los datos.']);
    });
  });

  group('send: fallos clasificados', () {
    for (final (status, code, kind) in [
      (401, 'AUTHENTICATION_REQUIRED', PeopleFailureKind.notProcessed),
      (429, 'RATE_LIMITED', PeopleFailureKind.notProcessed),
      (403, 'PERMISSION_DENIED', PeopleFailureKind.denied),
      (404, 'NOT_FOUND', PeopleFailureKind.notFound),
      (409, 'STATE_CONFLICT', PeopleFailureKind.stateConflict),
      (409, 'VERSION_CONFLICT', PeopleFailureKind.versionConflict),
      (409, 'IDEMPOTENCY_CONFLICT', PeopleFailureKind.idempotencyConflict),
      (400, 'INVALID_REQUEST', PeopleFailureKind.otherRejection),
      (409, 'CODIGO_FUTURO', PeopleFailureKind.otherRejection),
      (500, 'INTERNAL_ERROR', PeopleFailureKind.outcomeUnknown),
      (503, 'SERVICE_UNAVAILABLE', PeopleFailureKind.outcomeUnknown),
    ]) {
      test('$status $code → ${kind.name}', () async {
        final service = serviceFor((_) => failure(status, code));
        final result = await service.send(cancelOp()) as PeopleWriteFailed;
        expect(result.kind, kind);
        expect(result.durable, isFalse);
        expect(result.supportReference, _requestId);
        expect(result.message.title, isNot(contains(code)));
        expect(requests, hasLength(1));
      });
    }

    test('tiempo agotado → outcomeUnknown', () async {
      final service = serviceFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      final result = await service.send(inviteOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.outcomeUnknown);
      expect(result.supportReference, isNull);
      expect(requests, hasLength(1));
    });

    test('sin conexión → outcomeUnknown', () async {
      final service = serviceFor((_) => throw http.ClientException('sin red'));
      final result = await service.send(acceptOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.outcomeUnknown);
      expect(result.supportReference, isNull);
      expect(requests, hasLength(1));
    });

    test('HTML de un proxy → outcomeUnknown', () async {
      final service = serviceFor((_) => http.Response('<html>502</html>', 502));
      final result = await service.send(permissionsOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.outcomeUnknown);
      expect(requests, hasLength(1));
    });
  });

  group('send: acuse durable (meta.receipt)', () {
    test('403 con acuse REJECTED de esta operación → durable', () async {
      final service = serviceFor(
        (_) => failure(403, 'PERMISSION_DENIED', meta: receipt()),
      );
      final result = await service.send(revokeOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.denied);
      expect(result.durable, isTrue);
    });

    test('409 STATE_CONFLICT con acuse CONFLICT de esta operación → '
        'durable', () async {
      final service = serviceFor(
        (_) =>
            failure(409, 'STATE_CONFLICT', meta: receipt(status: 'CONFLICT')),
      );
      final result = await service.send(cancelOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.stateConflict);
      expect(result.durable, isTrue);
    });

    test('el acuse en mayúsculas de esta operación también vale', () async {
      final service = serviceFor(
        (_) => failure(
          403,
          'PERMISSION_DENIED',
          meta: receipt(operationId: _operationId.toUpperCase()),
        ),
      );
      final result = await service.send(revokeOp()) as PeopleWriteFailed;
      expect(result.durable, isTrue);
    });

    test('acuse de otra operación → no durable', () async {
      final service = serviceFor(
        (_) => failure(
          403,
          'PERMISSION_DENIED',
          meta: receipt(operationId: _otherOperationId),
        ),
      );
      final result = await service.send(revokeOp()) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.denied);
      expect(result.durable, isFalse);
    });

    test('acuse con estado que no corresponde al HTTP → no durable', () async {
      final service = serviceFor(
        (_) => failure(
          403,
          'PERMISSION_DENIED',
          meta: receipt(status: 'CONFLICT'),
        ),
      );
      final result = await service.send(revokeOp()) as PeopleWriteFailed;
      expect(result.durable, isFalse);
    });

    test('sin acuse → no durable', () async {
      final service = serviceFor((_) => failure(403, 'PERMISSION_DENIED'));
      final result = await service.send(revokeOp()) as PeopleWriteFailed;
      expect(result.durable, isFalse);
    });
  });

  group('send: sin envío', () {
    test('un recurso cuyo id no es UUID no envía nada → notSent', () async {
      final service = serviceFor((_) => success(invitationData(), 200));
      final invitation = RanchInvitation(
        id: 'invitacion-1',
        version: 2,
        profile: 'WORKER',
        permissions: const ['animals.view'],
        status: InvitationStatus.pending,
        expiresAt: DateTime.utc(2026, 12, 8, 18),
        ranchId: _ranchId,
      );
      final result = await service.send(
        PeopleOperation.resendInvitation(
          operationId: _operationId,
          ranchId: _ranchId,
          ranchName: 'Rancho Ficticio',
          invitation: invitation,
        ),
      ) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.notSent);
      expect(requests, isEmpty);
    });

    test('un rancho cuyo id no es UUID no envía nada → notSent', () async {
      final service = serviceFor((_) => success(invitationData(), 201));
      final result = await service.send(
        PeopleOperation.invite(
          operationId: _operationId,
          ranchId: '../otra/',
          ranchName: 'Rancho Ficticio',
          phone: _phone,
          profile: 'WORKER',
          permissions: const ['animals.view'],
        ),
      ) as PeopleWriteFailed;
      expect(result.kind, PeopleFailureKind.notSent);
      expect(requests, isEmpty);
    });

    test(
      'una operación cuyo operation_id no es UUID no envía nada → notSent',
      () async {
        final service = serviceFor((_) => success(invitationData(), 201));
        final result = await service.send(
          inviteOp(operationId: 'operacion-1'),
        ) as PeopleWriteFailed;
        expect(result.kind, PeopleFailureKind.notSent);
        expect(requests, isEmpty);
      },
    );
  });

  group('send: una sola solicitud', () {
    test('no reintenta por su cuenta ante 503', () async {
      final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
      await service.send(inviteOp());
      expect(requests, hasLength(1));
    });

    test('no reintenta por su cuenta ante tiempo agotado', () async {
      final service = serviceFor(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      );
      await service.send(revokeOp());
      expect(requests, hasLength(1));
    });

    test('el mismo envío dos veces manda los mismos bytes', () async {
      final service = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
      final operation = permissionsOp();
      await service.send(operation);
      final first = requests.single;
      final second = serviceFor((_) => failure(503, 'SERVICE_UNAVAILABLE'));
      await second.send(operation);
      expect(requests.single.bodyBytes, first.bodyBytes);
    });
  });

  test('lookupReceipt delega en la consulta de acuses inyectada', () async {
    final lookup = _RecordingLookup();
    requests = [];
    final service = ApiPeopleService(
      ApiClient(
        config: _config,
        httpClient: MockClient((request) async {
          requests.add(request);
          return failure(500, 'INTERNAL_ERROR');
        }),
      ),
      receipts: lookup,
    );
    final result = await service.lookupReceipt(_operationId);
    expect(result, isA<ReceiptAbsent>());
    expect((result as ReceiptAbsent).supportReference, 'req-acuse');
    expect(lookup.asked, [_operationId]);
    expect(requests, isEmpty);
  });
}
