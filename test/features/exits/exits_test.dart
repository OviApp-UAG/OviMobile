import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/exits/death_page.dart';
import 'package:ovimobile/features/exits/exit_page.dart';
import 'package:ovimobile/features/exits/exits.dart';

Widget _app(Widget home) => MaterialApp(theme: buildOviTheme(), home: home);

Future<void> _tall(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(420, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

final _death = DeathRecord(
  id: 'muerte-1',
  date: DateTime(2026, 11, 10),
  version: 1,
);

void main() {
  group('reglas', () {
    test('a26: muerte sin causa ni foto, causa pendiente', () {
      final capture = buildDeathCapture(
        DeathDraft(
          animalId: 'animal-1',
          date: DateTime(2026, 11, 10),
          responsibleId: 'persona-1',
        ),
        ranchId: 'rancho-1',
        deviceId: 'dispositivo-1',
        authorizationRef: 'auth-1',
      );
      expect(capture.kind, 'DEATH_CREATE');
      expect(capture.resourceId, 'animal-1');
      expect(capture.payload, {
        'fecha_efectiva': '2026-11-10',
        'precision': 'FECHA',
        'responsable_id': 'persona-1',
        'causa': null,
      });
      expect(capture.payload.keys.any((k) => k.contains('foto')), isFalse);
      expect(_death.causeText, 'Pendiente');
    });

    test('con hora conocida se guarda la precisión', () {
      final capture = buildDeathCapture(
        DeathDraft(
          animalId: 'animal-1',
          date: DateTime(2026, 11, 10),
          time: 6 * 60 + 30,
          responsibleId: 'persona-1',
          cause: ' Neumonía ',
        ),
        ranchId: 'r',
        deviceId: 'd',
        authorizationRef: 'a',
      );
      expect(capture.payload['precision'], 'HORA');
      expect(capture.payload['hora'], '06:30');
      expect(capture.payload['causa'], 'Neumonía');
    });

    test('la anulación sigue la afiliación y no se repite', () {
      expect(
        annulmentRoute(
          _death,
          affiliated: true,
          permissions: {correctionRequestPermission},
        ),
        AnnulmentRoute.requestToAssociation,
      );
      expect(
        annulmentRoute(
          _death,
          affiliated: true,
          permissions: {correctionReviewPermission},
        ),
        AnnulmentRoute.none,
      );
      expect(
        annulmentRoute(
          _death,
          affiliated: false,
          permissions: {correctionReviewPermission},
        ),
        AnnulmentRoute.direct,
      );
      final annulled = DeathRecord(
        id: 'muerte-1',
        date: DateTime(2026, 11, 10),
        version: 2,
        annulled: true,
      );
      expect(
        annulmentRoute(
          annulled,
          affiliated: false,
          permissions: {correctionReviewPermission},
        ),
        AnnulmentRoute.alreadyHandled,
      );
    });
  });

  group('pantallas', () {
    testWidgets('registrar muerte sin causa y sin foto', (tester) async {
      final saved = <DeathDraft>[];
      await _tall(tester);
      await tester.pumpWidget(
        _app(
          DeathPage(
            animalId: 'animal-1',
            folio: 'H-010',
            permissions: const {deathCapturePermission},
            responsibles: const [('persona-1', 'Trabajador Ficticio')],
            today: () => DateTime(2026, 11, 29),
            onSave: (d) async => saved.add(d),
          ),
        ),
      );
      expect(find.text('No necesita foto.'), findsOneWidget);
      await tester.tap(find.text('Guardar muerte'));
      await tester.pumpAndSettle();
      expect(saved.single.cause, isNull);
      expect(saved.single.date, DateTime(2026, 11, 29));
      expect(find.textContaining('genealogía se conservan'), findsOneWidget);
    });

    testWidgets('rancho afiliado pide la anulación a la asociación', (
      tester,
    ) async {
      final requests = <String>[];
      await _tall(tester);
      await tester.pumpWidget(
        _app(
          DeathDetailPage(
            folio: 'H-010',
            death: _death,
            affiliated: true,
            permissions: const {correctionRequestPermission},
            onAnnul: (_) async => fail('no debe anular directo'),
            onRequestAnnulment: (r) async => requests.add(r),
          ),
        ),
      );
      expect(find.text('Causa: Pendiente'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'Se capturó en otro animal',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Solicitar anulación a la asociación'));
      await tester.pumpAndSettle();
      expect(requests, ['Se capturó en otro animal']);
      expect(find.text('Solicitud enviada a la asociación.'), findsOneWidget);
    });

    testWidgets('una muerte anulada no muestra botón', (tester) async {
      await _tall(tester);
      await tester.pumpWidget(
        _app(
          DeathDetailPage(
            folio: 'H-010',
            death: DeathRecord(
              id: 'muerte-1',
              date: DateTime(2026, 11, 10),
              version: 2,
              annulled: true,
            ),
            affiliated: false,
            permissions: const {correctionReviewPermission},
            onAnnul: (_) async {},
            onRequestAnnulment: (_) async {},
          ),
        ),
      );
      expect(find.text('Esta muerte ya fue anulada.'), findsOneWidget);
      expect(find.text('Anular por error'), findsNothing);
    });

    testWidgets('venta externa exige destinatario y reconocer avisos', (
      tester,
    ) async {
      final saved = <ExitDraft>[];
      await _tall(tester);
      await tester.pumpWidget(
        _app(
          ExitPage(
            animalId: 'animal-1',
            animalVersion: 4,
            folio: 'H-010',
            permissions: const {movementPermission},
            responsibles: const [('persona-1', 'Dueño Ficticio')],
            healthAlerts: const ['Retiro de carne hasta 5/12/2026'],
            today: () => DateTime(2026, 11, 29),
            onSave: (d) async => saved.add(d),
          ),
        ),
      );
      await tester.tap(find.text('Tipo de salida'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Venta externa').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Quién lo recibe'),
        'Comprador QA',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Motivo'),
        'Venta en pie',
      );
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, 'Registrar salida');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.tap(find.text('Retiro de carne hasta 5/12/2026'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(saved.single.toJson(), {
        'tipo': 'EXTERNAL_SALE',
        'animal_ids': ['animal-1'],
        'versiones_origen': [4],
        'fecha_efectiva': '2026-11-29',
        'motivo': 'Venta en pie',
        'responsable_id': 'persona-1',
        'destinatario_externo': 'Comprador QA',
        'alertas_reconocidas': ['Retiro de carne hasta 5/12/2026'],
      });
      expect(find.textContaining('no es un certificado'), findsOneWidget);
    });

    testWidgets('extravío no cuenta como muerte', (tester) async {
      final saved = <ExitDraft>[];
      await _tall(tester);
      await tester.pumpWidget(
        _app(
          ExitPage(
            animalId: 'animal-1',
            animalVersion: 4,
            folio: 'H-010',
            permissions: const {movementPermission},
            responsibles: const [('persona-1', 'Dueño Ficticio')],
            today: () => DateTime(2026, 11, 29),
            onSave: (d) async => saved.add(d),
          ),
        ),
      );
      await tester.tap(find.text('Tipo de salida'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Extravío').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('no se cuenta como muerte'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Motivo'),
        'No regresó del potrero',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registrar salida'));
      await tester.pumpAndSettle();
      expect(saved.single.type, ExitType.lost);
      expect(find.textContaining('No cuenta como muerte'), findsOneWidget);
    });
  });
}
