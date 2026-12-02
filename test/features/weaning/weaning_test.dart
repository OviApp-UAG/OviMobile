import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/weaning/weaning.dart';
import 'package:ovimobile/features/weaning/weaning_page.dart';
import 'package:ovimobile/features/weaning/weaning_settings_page.dart';

final _born = DateTime(2026, 9, 1);
final _calves = [
  WeaningCandidate(
    animalId: 'cria-1',
    folio: 'C-001',
    version: 3,
    birth: _born,
  ),
  WeaningCandidate(
    animalId: 'cria-2',
    folio: 'C-002',
    version: 1,
    birth: _born,
  ),
];

Widget _app(Widget home) => MaterialApp(theme: buildOviTheme(), home: home);

void main() {
  group('reglas', () {
    test('referencia inicial de 75 días', () {
      expect(_calves.first.expectedDate, DateTime(2026, 11, 15));
    });

    test('la vista previa solo incluye crías lactantes', () {
      final calves = [
        ..._calves,
        WeaningCandidate(
          animalId: 'cria-3',
          folio: 'C-003',
          version: 1,
          birth: _born,
          weaned: true,
        ),
      ];
      final rows = previewReference(calves, 90);
      expect(rows.map((r) => r.folio), ['C-001', 'C-002']);
      expect(rows.first.after, DateTime(2026, 11, 30));
    });

    test('a16: destetar una de dos deja a la madre con crías lactantes', () {
      final one = [
        WeaningCandidate(
          animalId: 'cria-1',
          folio: 'C-001',
          version: 3,
          birth: _born,
          weaned: true,
        ),
        _calves[1],
      ];
      expect(motherCycle(one), MotherCycle.nursing);
      final both = [
        for (final c in one)
          WeaningCandidate(
            animalId: c.animalId,
            folio: c.folio,
            version: c.version,
            birth: c.birth,
            weaned: true,
          ),
      ];
      expect(motherCycle(both), MotherCycle.endedByWeaning);
      final dead = [
        WeaningCandidate(
          animalId: 'cria-1',
          folio: 'C-001',
          version: 1,
          birth: _born,
          alive: false,
        ),
      ];
      expect(motherCycle(dead), MotherCycle.noActiveReview);
      expect(motherCycle(const []), MotherCycle.needsReview);
    });

    test('la captura lleva solo las crías elegidas con peso o motivo', () {
      final capture = buildWeaningCapture(
        ranchId: 'rancho-1',
        deviceId: 'dispositivo-1',
        authorizationRef: 'auth-1',
        date: DateTime(2026, 11, 20),
        responsibleId: 'persona-1',
        choices: const [
          WeaningChoice(animalId: 'cria-1', version: 3, weightKg: 18.456),
        ],
      );
      expect(capture.kind, 'WEANING_CREATE');
      expect(capture.payload, {
        'fecha_efectiva': '2026-11-20',
        'responsable_id': 'persona-1',
        'crias': [
          {
            'animal_id': 'cria-1',
            'version': 3,
            'peso_kg': 18.46,
            'corral_id': null,
          },
        ],
      });
      expect(
        () => buildWeaningCapture(
          ranchId: 'r',
          deviceId: 'd',
          authorizationRef: 'a',
          date: DateTime(2026, 11, 20),
          responsibleId: 'p',
          choices: const [WeaningChoice(animalId: 'cria-1', version: 3)],
        ),
        throwsArgumentError,
      );
    });
  });

  group('pantalla de destete', () {
    Future<List<List<WeaningChoice>>> pump(
      WidgetTester tester, {
      List<WeaningAlert> alerts = const [],
      List<String>? silenced,
    }) async {
      final saved = <List<WeaningChoice>>[];
      await tester.binding.setSurfaceSize(const Size(420, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          WeaningPage(
            motherFolio: 'M-010',
            calves: _calves,
            corrals: const [('corral-1', 'Corral norte')],
            responsibles: const [('persona-1', 'Trabajador Ficticio')],
            permissions: const {weaningCapturePermission},
            today: () => DateTime(2026, 11, 20),
            alerts: alerts,
            onSilence: (a) async => silenced?.add(a.id),
            onSave: (choices, date, responsible) async => saved.add(choices),
          ),
        ),
      );
      return saved;
    }

    testWidgets('destetar una cría sin peso exige motivo', (tester) async {
      final saved = await pump(tester);
      expect(find.text('Ciclo con crías lactantes'), findsOneWidget);
      await tester.tap(find.text('C-001'));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(FilledButton, 'Guardar destete');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.tap(find.text('No se pesó'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('motivo-cria-1')),
        'Báscula descompuesta',
      );
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(saved.single.single.toJson(), {
        'animal_id': 'cria-1',
        'version': 3,
        'sin_peso_motivo': 'Báscula descompuesta',
        'corral_id': null,
      });
      expect(find.text('Ciclo con crías lactantes'), findsOneWidget);
    });

    testWidgets('destetar las dos termina el ciclo de la madre', (
      tester,
    ) async {
      await pump(tester);
      for (final id in ['cria-1', 'cria-2']) {
        await tester.tap(find.text(id == 'cria-1' ? 'C-001' : 'C-002'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(ValueKey('peso-$id')), '18,5');
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Guardar destete'));
      await tester.pumpAndSettle();
      expect(find.text('Ciclo finalizado por destete'), findsOneWidget);
    });

    testWidgets('silenciar un aviso no registra destete', (tester) async {
      final silenced = <String>[];
      final saved = await pump(
        tester,
        silenced: silenced,
        alerts: [
          WeaningAlert(
            id: 'aviso-1',
            folio: 'C-001',
            expectedDate: DateTime(2026, 11, 15),
            moment: AlertMoment.overdue,
          ),
        ],
      );
      expect(find.text('C-001: Pendiente'), findsOneWidget);
      await tester.tap(find.text('Silenciar'));
      await tester.pumpAndSettle();
      expect(silenced, ['aviso-1']);
      expect(saved, isEmpty);
      expect(find.text('C-001: Pendiente'), findsNothing);
      expect(find.text('Ciclo con crías lactantes'), findsOneWidget);
    });
  });

  group('referencia', () {
    testWidgets('muestra 75 iniciales y vista previa para existentes', (
      tester,
    ) async {
      final applied = <(int, bool, String)>[];
      await tester.binding.setSurfaceSize(const Size(420, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _app(
          WeaningSettingsPage(
            currentDays: 75,
            calves: _calves,
            permissions: const {weaningConfigurePermission},
            onApply: (d, e, r) async => applied.add((d, e, r)),
          ),
        ),
      );
      expect(find.text('Hoy: 75 días desde el nacimiento'), findsOneWidget);
      expect(find.text('Es la referencia inicial de OviApp.'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Días nuevos'),
        '90',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Motivo'),
        'Pasto escaso',
      );
      await tester.pumpAndSettle();
      expect(find.text('Vista previa'), findsNothing);
      await tester.tap(find.text('Aplicar también a las crías que ya tengo'));
      await tester.pumpAndSettle();
      expect(find.text('Vista previa'), findsOneWidget);
      expect(find.text('15/11/2026 → 30/11/2026'), findsNWidgets(2));
      await tester.tap(find.text('Confirmar para nuevas y existentes'));
      await tester.pumpAndSettle();
      expect(applied.single, (90, true, 'Pasto escaso'));
      expect(find.text('Los destetes ya hechos no cambiaron.'), findsOneWidget);
    });

    testWidgets('sin permiso solo consulta', (tester) async {
      await tester.pumpWidget(
        _app(
          WeaningSettingsPage(
            currentDays: 75,
            calves: _calves,
            permissions: const {},
            onApply: (d, e, r) async {},
          ),
        ),
      );
      expect(find.text('Solo consulta.'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });
  });
}
