// MOB-023: consulta del valor vigente en OviAPI (respuestas simuladas).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/conflicts/conflict_current.dart';
import 'package:ovimobile/conflicts/conflict_kinds.dart';

import '../support/fixtures.dart';

const ranchId = '00000000-0000-4000-8000-0000000000a1';
const animalId = '00000000-0000-4000-8000-0000000000b2';
const otherId = '00000000-0000-4000-8000-0000000000c3';

http.Response envelope(
  int status, {
  Object? data,
  Map<String, Object?>? error,
  String requestId = 'req-ficticio-1',
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'success': error == null,
      if (error == null) 'data': data,
      'error': ?error,
      'meta': {'request_id': requestId},
    }),
  ),
  status,
  headers: {'content-type': 'application/json', 'x-request-id': requestId},
);

Map<String, Object?> animal({
  String id = animalId,
  Object? version = 5,
  String? ranch = ranchId,
}) => {
  'id': id,
  'version': version,
  'ranch_id': ?ranch,
  'folio': 'OV-FICTICIO-7',
  'estado_inventario': 'ACTIVE',
  'estado_registro': 'COMPLETE',
  'updated_at': '2026-11-19T14:30:00Z',
  // Campos que esta pantalla no debe conservar.
  'sanidad': {'retiro': 'dato clínico ficticio'},
  'precio_compra': 1234.5,
  'corral_id': otherId,
};

void main() {
  late List<http.Request> requests;

  ApiConflictCurrentReader readerWith(
    Future<http.Response> Function(http.Request) handler,
  ) {
    requests = [];
    return ApiConflictCurrentReader(
      ApiClient(
        config: testConfig,
        httpClient: MockClient((request) {
          requests.add(request);
          return handler(request);
        }),
      ),
    );
  }

  test('lee versión, fecha y solo los campos que se pueden mostrar', () async {
    final reader = readerWith((_) async => envelope(200, data: animal()));

    final result = await reader.readAnimal(
      ranchId: ranchId,
      animalId: animalId,
      fields: conflictAnimalFields,
    );

    expect(requests.single.method, 'GET');
    expect(
      requests.single.url.path,
      '/api/v1/ranches/$ranchId/animals/$animalId/',
    );
    final found = result as ConflictCurrentFound;
    expect(found.version, 5);
    expect(found.updatedAt, DateTime.utc(2026, 11, 19, 14, 30));
    expect(found.values, {
      'folio': 'OV-FICTICIO-7',
      'estado_inventario': 'ACTIVE',
      'estado_registro': 'COMPLETE',
    });
  });

  test('solo conserva los campos que pide el tipo de captura', () async {
    final reader = readerWith((_) async => envelope(200, data: animal()));

    final result = await reader.readAnimal(
      ranchId: ranchId,
      animalId: animalId,
      fields: const ['folio', 'precio_compra', 'sanidad', 'campo_ausente'],
    );

    // Texto y número se conservan; un objeto anidado, no.
    expect((result as ConflictCurrentFound).values, {
      'folio': 'OV-FICTICIO-7',
      'precio_compra': 1234.5,
    });
  });

  test('tolera que el servidor no entregue rancho ni fecha', () async {
    final data = animal(ranch: null)..remove('updated_at');
    final reader = readerWith((_) async => envelope(200, data: data));

    final result = await reader.readAnimal(
      ranchId: ranchId,
      animalId: animalId,
      fields: conflictAnimalFields,
    );

    final found = result as ConflictCurrentFound;
    expect(found.version, 5);
    expect(found.updatedAt, isNull);
  });

  test(
    '403 y 404 significan que la persona no puede ver el registro',
    () async {
      for (final (status, code) in [
        (403, 'PERMISSION_DENIED'),
        (404, 'NOT_FOUND'),
      ]) {
        final reader = readerWith(
          (_) async => envelope(
            status,
            error: {
              'code': code,
              'message': 'Mensaje ficticio.',
              'details': [],
            },
          ),
        );

        final result = await reader.readAnimal(
          ranchId: ranchId,
          animalId: animalId,
          fields: conflictAnimalFields,
        );

        expect(result, isA<ConflictCurrentNotVisible>(), reason: '$status');
      }
    },
  );

  test('acceso vencido, servidor caído o sin red: no disponible, con qué '
      'hacer', () async {
    final failures = <Future<http.Response> Function(http.Request)>[
      (_) async => envelope(
        401,
        error: {
          'code': 'AUTHENTICATION_REQUIRED',
          'message': 'Mensaje ficticio.',
          'details': [],
        },
      ),
      (_) async => envelope(
        503,
        error: {
          'code': 'SERVICE_UNAVAILABLE',
          'message': 'Mensaje ficticio.',
          'details': [],
        },
      ),
      (_) async => throw http.ClientException('sin red de prueba'),
      (_) async => http.Response('<html>proxy</html>', 502),
    ];
    for (final failure in failures) {
      final result = await readerWith(failure).readAnimal(
        ranchId: ranchId,
        animalId: animalId,
        fields: conflictAnimalFields,
      );

      final unavailable = result as ConflictCurrentUnavailable;
      expect(unavailable.message.title, isNotEmpty);
      expect(unavailable.message.action, isNotEmpty);
    }
  });

  test('una ficha de otro animal, de otro rancho o sin versión válida no se '
      'muestra', () async {
    for (final data in <Object?>[
      animal(id: otherId),
      animal(ranch: otherId),
      animal(version: 0),
      animal(version: '5'),
      animal(version: null),
      const [1, 2],
      null,
    ]) {
      final reader = readerWith((_) async => envelope(200, data: data));

      final result = await reader.readAnimal(
        ranchId: ranchId,
        animalId: animalId,
        fields: conflictAnimalFields,
      );

      expect(result, isA<ConflictCurrentUnavailable>(), reason: '$data');
    }
  });

  test('otro 2xx no es la respuesta del contrato', () async {
    final reader = readerWith((_) async => envelope(201, data: animal()));

    expect(
      await reader.readAnimal(
        ranchId: ranchId,
        animalId: animalId,
        fields: conflictAnimalFields,
      ),
      isA<ConflictCurrentUnavailable>(),
    );
  });

  test('nunca arma una ruta con algo que no sea un identificador', () async {
    final reader = readerWith((_) async => envelope(200, data: animal()));

    for (final (ranch, animalRef) in [
      ('../../auth/me', animalId),
      (ranchId, 'animal-ficticio-1'),
      (ranchId, '$animalId/../../'),
      ('', ''),
    ]) {
      final result = await reader.readAnimal(
        ranchId: ranch,
        animalId: animalRef,
        fields: conflictAnimalFields,
      );
      expect(result, isA<ConflictCurrentUnavailable>());
    }
    expect(requests, isEmpty);
  });
}
