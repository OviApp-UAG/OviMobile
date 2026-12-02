import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/corral/animal_status.dart';
import 'package:ovimobile/features/corral/animal_status_page.dart';

const _adult = AnimalDimensions(
  inventory: InventoryState.active,
  stage: Stage.adult,
  stageEstimated: false,
  health: HealthState.inTreatment,
  gestation: Gestation.confirmed,
  lactation: Lactation.withNursing,
  corralId: 'corral-1',
  corralName: 'Corral norte',
);

const _corrals = [
  CorralOption(id: 'corral-1', name: 'Corral norte'),
  CorralOption(id: 'corral-2', name: 'Corral sur'),
  CorralOption(id: 'corral-3', name: 'Corral viejo', active: false),
];

Future<List<CorralAssignment>> pumpPage(
  WidgetTester tester, {
  AnimalDimensions dimensions = _adult,
  Set<String> permissions = const {corralPermission},
  bool online = true,
}) async {
  final saved = <CorralAssignment>[];
  await tester.binding.setSurfaceSize(const Size(420, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: AnimalStatusPage(
        animalId: 'animal-ficticio-1',
        folio: 'H-010',
        dimensions: dimensions,
        corrals: _corrals,
        permissions: permissions,
        responsibles: const [('persona-1', 'Trabajador Ficticio')],
        online: online,
        today: () => DateTime(2026, 11, 29),
        onAssign: (a) async => saved.add(a),
      ),
    ),
  );
  return saved;
}

void main() {
  testWidgets('cada dimensión se muestra por separado', (tester) async {
    await pumpPage(tester);
    expect(find.text('Activo'), findsOneWidget);
    expect(find.text('Adulto'), findsOneWidget);
    expect(find.text('En tratamiento'), findsOneWidget);
    expect(find.text('Gestación confirmada'), findsOneWidget);
    expect(find.text('No evaluada'), findsOneWidget);
    expect(find.text('Ciclo con crías lactantes'), findsOneWidget);
    expect(find.text('Corral norte'), findsOneWidget);
    expect(find.textContaining('no un diagnóstico'), findsOneWidget);
  });

  testWidgets(
    'edad estimada y comprado sin destete no se presentan como hecho',
    (tester) async {
      await pumpPage(
        tester,
        dimensions: const AnimalDimensions(
          inventory: InventoryState.active,
          stage: Stage.young,
          stageEstimated: true,
          health: HealthState.noAlert,
          lactation: Lactation.toConfirm,
        ),
      );
      expect(find.text('Joven (estimada)'), findsOneWidget);
      expect(find.text('Por confirmar'), findsOneWidget);
      expect(
        find.textContaining('comprado sin datos de destete'),
        findsOneWidget,
      );
      expect(find.text('Sin corral asignado'), findsOneWidget);
    },
  );

  testWidgets('sin permiso solo consulta', (tester) async {
    await pumpPage(tester, permissions: const {'animals.view'});
    expect(find.text('Solo consulta.'), findsOneWidget);
    expect(find.text('Cambiar corral'), findsNothing);
  });

  testWidgets('sin conexión no deja cambiar el corral', (tester) async {
    await pumpPage(tester, online: false);
    expect(find.text('Sin conexión.'), findsOneWidget);
    expect(find.text('Cambiar corral'), findsNothing);
  });

  testWidgets('cambia a otro corral activo con fecha y responsable', (
    tester,
  ) async {
    final saved = await pumpPage(tester);
    await tester.tap(find.text('Cambiar corral'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Corral norte').last);
    await tester.pumpAndSettle();
    expect(find.text('Corral viejo'), findsNothing);
    await tester.tap(find.text('Corral sur').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar corral'));
    await tester.pumpAndSettle();
    expect(saved.single.toJson(), {
      'corral_id': 'corral-2',
      'fecha_efectiva': '2026-11-29',
      'responsable_id': 'persona-1',
    });
    expect(find.text('Corral sur'), findsOneWidget);
  });

  testWidgets('puede dejarlo sin corral', (tester) async {
    final saved = await pumpPage(tester);
    await tester.tap(find.text('Cambiar corral'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Corral norte').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sin corral asignado').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar corral'));
    await tester.pumpAndSettle();
    expect(saved.single.corralId, isNull);
    expect(find.text('Sin corral asignado'), findsOneWidget);
  });

  testWidgets('aclara que no hay historial de cambios de corral', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.textContaining('No lleva un historial'), findsOneWidget);
  });
}
