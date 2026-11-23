import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/animals/identifiers.dart';
import 'package:ovimobile/animals/identifiers_page.dart';
import 'package:ovimobile/app.dart';

final class FakeService implements IdentifierService {
  FakeService({this.result = const RequestOffline()});

  RequestResult result;
  final List<IdentifierRequestDraft> sent = [];
  final List<IdentifierRequest> requests = [];
  final identifiers = <AnimalIdentifier>[
    const AnimalIdentifier(
      type: IdentifierType.tag,
      value: '00123',
      issuer: 'Rancho',
    ),
    const AnimalIdentifier(
      type: IdentifierType.tag,
      value: '00099',
      retired: true,
      retiredReason: 'Arete perdido',
    ),
  ];

  @override
  Future<IdentifiersSnapshot?> load() async =>
      IdentifiersSnapshot(identifiers, List.of(requests));

  @override
  Future<RequestResult> submit(IdentifierRequestDraft draft) async {
    sent.add(draft);
    final r = result;
    if (r is RequestCreated) requests.add(r.request);
    return r;
  }
}

void main() {
  group('validateRequest', () {
    test('conserva ceros y el texto exacto', () {
      const d = IdentifierRequestDraft(
        type: IdentifierType.siniiga,
        action: RequestAction.add,
        newValue: ' 0012345678 ',
        reason: 'Ya se tramitó',
        issuer: 'SINIIGA',
        evidenceIds: ['ev1'],
      );
      expect(validateRequest(d), isEmpty);
      expect(d.toJson()['valor_nuevo'], '0012345678');
      expect(d.toJson()['valor_nuevo'], isA<String>());
    });

    test('exige valor, motivo, emisor y evidencia en oficiales', () {
      const d = IdentifierRequestDraft(
        type: IdentifierType.siniiga,
        action: RequestAction.add,
        newValue: '',
        reason: '',
      );
      expect(
        validateRequest(d).keys,
        containsAll([
          'valor_nuevo',
          'emisor',
          'motivo',
          'sin_evidencia_motivo',
        ]),
      );
    });

    test('arete de manejo no exige emisor ni evidencia y limita a 32', () {
      final ok = IdentifierRequestDraft(
        type: IdentifierType.tag,
        action: RequestAction.replace,
        newValue: '007',
        reason: 'Se rompió',
      );
      expect(validateRequest(ok), isEmpty);
      final largo = IdentifierRequestDraft(
        type: IdentifierType.tag,
        action: RequestAction.add,
        newValue: 'X' * 33,
        reason: 'm',
      );
      expect(validateRequest(largo).keys, contains('valor_nuevo'));
    });

    test('sin evidencia manda el motivo de ausencia', () {
      const d = IdentifierRequestDraft(
        type: IdentifierType.pedigreeFolio,
        action: RequestAction.add,
        newValue: 'G-01',
        reason: 'Registro de asociación',
        issuer: 'Asociación Ficticia',
        noEvidenceReason: 'El documento llega la próxima semana',
      );
      expect(
        d.toJson()['sin_evidencia_motivo'],
        'El documento llega la próxima semana',
      );
    });
  });

  Future<FakeService> pumpPage(
    WidgetTester tester, {
    bool isOwner = true,
    RequestResult result = const RequestOffline(),
  }) async {
    final service = FakeService(result: result);
    await tester.binding.setSurfaceSize(const Size(420, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOviTheme(),
        home: IdentifiersPage(
          folio: 'H-010',
          service: service,
          isOwner: isOwner,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('muestra el arete con ceros, el retirado y que no expide', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.textContaining('00123 · Rancho'), findsOneWidget);
    expect(find.text('Arete de manejo: 00099'), findsOneWidget);
    expect(find.text('Retirado: Arete perdido'), findsOneWidget);
    expect(
      find.textContaining('No expide identificación oficial'),
      findsOneWidget,
    );
  });

  testWidgets('quien no es dueño no ve botones', (tester) async {
    await pumpPage(tester, isOwner: false);
    expect(find.text('Agregar'), findsNothing);
    expect(find.text('Corregir error'), findsNothing);
    expect(find.text('Solo el dueño puede solicitar cambios.'), findsOneWidget);
  });

  testWidgets('número ocupado se explica sin cambiar identidad', (
    tester,
  ) async {
    await pumpPage(tester, result: const IdentifierOccupied());
    await tester.tap(find.text('Corregir error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('queda como retirado'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Número nuevo'),
      '00124',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo'),
      'Se capturó mal',
    );
    await tester.tap(find.text('Enviar solicitud'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('La identidad de este animal no cambia'),
      findsOneWidget,
    );
  });

  testWidgets('sin número no envía la solicitud', (tester) async {
    final service = await pumpPage(
      tester,
      result: const RequestCreated(
        IdentifierRequest(
          id: 'q1',
          type: IdentifierType.chip,
          action: RequestAction.add,
          newValue: '985000001',
          reason: 'Chip nuevo',
        ),
      ),
    );
    await tester.tap(find.text('Agregar').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar solicitud'));
    await tester.pump();
    expect(find.text('Escribe el número o código.'), findsOneWidget);
    expect(service.sent, isEmpty);
  });

  testWidgets('agregar chip y verlo en trámite', (tester) async {
    await pumpPage(
      tester,
      result: const RequestCreated(
        IdentifierRequest(
          id: 'q1',
          type: IdentifierType.chip,
          action: RequestAction.add,
          newValue: '985000001',
          reason: 'Chip nuevo',
        ),
      ),
    );
    // SINIIGA (2.º) y chip (3.º) no tienen valor: el chip es el segundo «Agregar».
    await tester.tap(find.text('Agregar').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Agregar · Chip'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Número o código'),
      '985000001',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo'),
      'Chip nuevo',
    );
    await tester.tap(find.text('Enviar solicitud'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('En trámite · Agregar: 985000001'),
      findsOneWidget,
    );
  });
}
