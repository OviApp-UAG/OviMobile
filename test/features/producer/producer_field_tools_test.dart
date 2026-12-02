import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/producer/producer_field_tools.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

const _account = Account(id: 'productor-prueba', name: 'Productor de prueba');
const _ranch = Ranch(id: 'rancho-prueba', name: 'Rancho de prueba');
const _animal = AnimalRecord(
  id: 'animal-prueba',
  version: 1,
  folio: 'QA-001',
  sex: AnimalSex.female,
  breedCode: 'PELIBUEY',
  colorCode: 'BLANCO',
  entryDate: CalendarDate(2026, 1, 1),
  inventoryCode: 'ACTIVE',
  conditionCode: 'NO_DIAGNOSIS',
  qualityCode: 'COMPLETE',
);

SessionController _session(Set<String> permissions) =>
    SessionController()..establish(
      account: _account,
      memberships: [
        RanchMembership(
          ranch: _ranch,
          profile: 'OWNER',
          permissions: permissions,
          status: MembershipStatus.active,
        ),
      ],
    );

ApiClient _api(MockClient transport) => ApiClient(
  config: ApiConfig.parse('https://pruebas.example') as ApiConfigured,
  httpClient: transport,
  accessTokenProvider: () async => 'token-sintetico',
);

http.Response _ok(Object data, {int status = 200, bool paginated = false}) =>
    http.Response(
      jsonEncode({
        'success': true,
        'data': data,
        'meta': {
          'request_id': 'prueba',
          if (paginated) 'pagination': {'total_pages': 1},
        },
      }),
      status,
      headers: {'content-type': 'application/json', 'x-request-id': 'prueba'},
    );

Future<void> _openHome(
  WidgetTester tester,
  SessionController session,
  ApiClient api,
  Widget body,
) async {
  await tester.pumpWidget(
    ProducerFieldToolsScope(
      api: api,
      child: SessionScope(
        controller: session,
        child: MaterialApp(home: Scaffold(body: body)),
      ),
    ),
  );
}

void main() {
  testWidgets('inventario usa el corte y los folios del rancho activo', (
    tester,
  ) async {
    final session = _session({'animal.read'});
    addTearDown(session.dispose);
    final api = _api(
      MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token-sintetico');
        final path = request.url.path;
        expect(path, startsWith('/api/v1/ranches/rancho-prueba/'));
        if (path.endsWith('/inventory/')) {
          return _ok({
            'corte': '2026-12-02',
            'animales': ['animal-prueba'],
            'provisionales': [],
            'transferencia_pendiente': [],
            'salidos': [],
            'extraviados': [],
            'muertos': [],
            'no_cuentan': {'posibles_duplicados': []},
          });
        }
        if (path.endsWith('/corrals/')) return _ok([], paginated: true);
        expect(path, endsWith('/animals/'));
        expect(request.url.queryParameters['fecha_corte'], '2026-12-02');
        return _ok([
          {'id': 'animal-prueba', 'folio': 'QA-001'},
        ], paginated: true);
      }),
    );
    await _openHome(tester, session, api, const ProducerRanchTools());
    await tester.tap(find.text('Inventario por corte'));
    await tester.pumpAndSettle();
    expect(find.text('Inventario · Rancho de prueba'), findsOneWidget);
    await tester.tap(find.text('Vivos al corte'));
    await tester.pumpAndSettle();
    expect(find.text('QA-001'), findsOneWidget);
    expect(find.text('Gestación'), findsNothing);
  });

  testWidgets('muerte usa el contrato HTTP y conserva el id al reintentar', (
    tester,
  ) async {
    final session = _session({'animal.read', 'mortality.capture'});
    addTearDown(session.dispose);
    final operations = <String>[];
    final api = _api(
      MockClient((request) async {
        if (request.method == 'GET') {
          expect(request.url.path, endsWith('/inventory/'));
          return _ok({'corte': '2026-12-02'});
        }
        expect(
          request.url.path,
          '/api/v1/ranches/rancho-prueba/animals/animal-prueba/deaths/',
        );
        final body = jsonDecode(request.body) as Map<String, Object?>;
        operations.add(body.remove('operation_id')! as String);
        expect(body, {
          'fecha_efectiva': '2026-12-02',
          'responsable_id': 'productor-prueba',
          'causa': null,
        });
        if (operations.length == 1) throw http.ClientException('sin red');
        return _ok({'id': 'registro-muerte'}, status: 201);
      }),
    );
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openHome(
      tester,
      session,
      api,
      const ProducerAnimalTools(animal: _animal),
    );
    await tester.tap(find.text('Registrar muerte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar muerte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar muerte'));
    await tester.pumpAndSettle();
    expect(operations, hasLength(2));
    expect(operations.first, operations.last);
    expect(find.text('Muerte registrada.'), findsOneWidget);
  });
}
