import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/connection_status.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/commercial/commercial_models.dart';
import 'package:ovimobile/features/commercial/commercial_page.dart';
import 'package:ovimobile/features/commercial/commercial_scope.dart';
import 'package:ovimobile/features/commercial/commercial_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

const _offerId = 'offer-fixture-1';
const _animalId = 'animal-fixture-1';
const _ranchId = 'ranch-fixture-1';
const _photoIds = ['photo-fixture-1'];

CommercialOffer _offer(OfferStatus status) => CommercialOffer(
  id: _offerId,
  animalId: _animalId,
  status: status,
  visibility: OfferVisibility.external,
  photoIds: _photoIds,
  priceMxn: null,
  priceOnRequest: true,
);

class _CommercialFake implements CommercialService {
  CommercialOfferDraft? created;
  Iterable<PublicOfferField>? fields;
  OfferVisibility? audience;
  bool? ownerConfirmed;
  bool? online;
  OfferStatus status = OfferStatus.draft;
  CommercialOffer? listedOffer;
  int createCalls = 0;
  int publishCalls = 0;
  int reserveCalls = 0;

  @override
  Future<CommercialResult> listOffers({required String ranchId}) async =>
      CommercialListLoaded(listedOffer == null ? const [] : [listedOffer!]);

  @override
  Future<CommercialResult> createDraft({
    required String ranchId,
    required CommercialOfferDraft draft,
    required bool online,
  }) async {
    createCalls++;
    created = draft;
    this.online = online;
    return CommercialSucceeded(_offer(OfferStatus.draft));
  }

  @override
  Future<CommercialResult> publish({
    required String ranchId,
    required String offerId,
    required Iterable<PublicOfferField> confirmedFields,
    required OfferVisibility confirmedAudience,
    required bool ownerConfirmed,
    required bool online,
  }) async {
    publishCalls++;
    fields = confirmedFields;
    audience = confirmedAudience;
    this.ownerConfirmed = ownerConfirmed;
    this.online = online;
    status = OfferStatus.published;
    return CommercialSucceeded(_offer(status));
  }

  @override
  Future<CommercialResult> pause({
    required String ranchId,
    required String offerId,
    required String reason,
    required bool online,
  }) async => CommercialSucceeded(_offer(OfferStatus.paused));

  @override
  Future<CommercialResult> reserve({
    required String ranchId,
    required String offerId,
    String? note,
    required bool online,
  }) async {
    reserveCalls++;
    status = OfferStatus.reserved;
    return CommercialSucceeded(_offer(status));
  }

  @override
  Future<CommercialResult> close({
    required String ranchId,
    required String offerId,
    required String reason,
    String? movementId,
    required bool online,
  }) async => CommercialSucceeded(_offer(OfferStatus.closed));
}

SessionController _ownerSession() => SessionController()
  ..establish(
    account: const Account(id: 'owner-fixture', name: 'Dueña ficticia'),
    memberships: [
      RanchMembership(
        ranch: const Ranch(id: _ranchId, name: 'Rancho de prueba'),
        profile: 'OWNER',
        permissions: const {'commercial.prepare', 'commercial.publish'},
        status: MembershipStatus.active,
      ),
    ],
  );

http.Response _healthResponse() => http.Response(
  jsonEncode({
    'success': true,
    'data': {'status': 'ok'},
    'meta': {'request_id': 'req-health'},
  }),
  200,
  headers: {'content-type': 'application/json', 'x-request-id': 'req-health'},
);

Future<ConnectionController> _connection({required bool online}) async {
  final config = ApiConfig.parse('https://api-test.example') as ApiConfigured;
  final controller = ConnectionController(
    client: ApiClient(
      config: config,
      httpClient: MockClient((_) async => _healthResponse()),
    ),
  );
  if (online) await controller.check();
  return controller;
}

Widget _subject(
  _CommercialFake service,
  SessionController session,
  ConnectionController connection,
) => SessionScope(
  controller: session,
  child: ConnectionScope(
    controller: connection,
    child: CommercialServiceScope(
      service: service,
      child: const MaterialApp(home: CommercialPage()),
    ),
  ),
);

void _setTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets(
    'dueño en línea confirma fotos, campos, visibilidad externa y A consultar',
    (tester) async {
      final service = _CommercialFake();
      final session = _ownerSession();
      final connection = await _connection(online: true);
      _setTallViewport(tester);
      await tester.pumpWidget(_subject(service, session, connection));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('animal-id')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('animal-id')),
        _animalId,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('description')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('description')),
        'Descripción pública autorizada',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('photo-ids')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('photo-ids')),
        _photoIds.join(','),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('municipality')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('municipality')),
        'Municipio aproximado',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('contact-value')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('contact-value')),
        '5551234567',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Autorizo publicar'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Autorizo publicar'));
      await tester.ensureVisible(find.text('Sexo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sexo'));
      await tester.ensureVisible(
        find.byType(DropdownButtonFormField<OfferVisibility>),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<OfferVisibility>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fuera de la asociación'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(
          'Confirmo expresamente, como dueño, la publicación fuera de la asociación y los campos anteriores.',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crear borrador y publicar'));
      await tester.pumpAndSettle();

      expect(service.createCalls, 1);
      expect(service.publishCalls, 1);
      expect(service.created?.photoIds, _photoIds);
      expect(service.created?.askingPrice, isTrue);
      expect(service.created?.priceMxn, isNull);
      expect(service.created?.publicFields, contains(PublicOfferField.sex));
      expect(service.audience, OfferVisibility.external);
      expect(service.ownerConfirmed, isTrue);
      expect(service.online, isTrue);
      expect(find.textContaining('Oferta publicada.'), findsOneWidget);
      session.dispose();
      connection.dispose();
    },
  );

  testWidgets('bloquea publicación sin conexión activa', (tester) async {
    final service = _CommercialFake();
    final session = _ownerSession();
    final connection = await _connection(online: false);
    _setTallViewport(tester);
    await tester.pumpWidget(_subject(service, session, connection));
    await tester.pumpAndSettle();

    expect(find.text('Sin conexión activa.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );
    expect(service.createCalls, 0);
    session.dispose();
    connection.dispose();
  });

  testWidgets('reserva comercial indica que no hay transferencia ni cobro', (
    tester,
  ) async {
    final service = _CommercialFake()..status = OfferStatus.published;
    final session = _ownerSession();
    final connection = await _connection(online: true);
    // El catálogo de prueba se entrega después de cargar para habilitar acción.
    service.listedOffer = _offer(OfferStatus.published);
    _setTallViewport(tester);
    await tester.pumpWidget(_subject(service, session, connection));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reservar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reservar'));
    await tester.pumpAndSettle();
    expect(service.reserveCalls, 1);
    expect(
      find.text(
        'Reserva comercial registrada. No cambió la propiedad ni se creó un cobro.',
      ),
      findsOneWidget,
    );
    session.dispose();
    connection.dispose();
  });
}
