import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/health/isolation.dart';

Future<List<IsolationDraft>> pumpPage(
  WidgetTester tester, {
  bool isolated = false,
  Set<String> permissions = const {isolationPermission},
  List<ActiveRestriction> restrictions = const [],
  bool fail = false,
}) async {
  final saved = <IsolationDraft>[];
  await tester.binding.setSurfaceSize(const Size(420, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildOviTheme(),
      home: IsolationPage(
        animalId: 'animal-ficticio-1',
        folio: 'H-010',
        isolated: isolated,
        permissions: permissions,
        responsibles: const [('persona-1', 'Trabajador Ficticio')],
        restrictions: restrictions,
        today: () => DateTime(2026, 11, 22),
        onSave: (d) async {
          if (fail) throw StateError('sin espacio (simulado)');
          saved.add(d);
        },
      ),
    ),
  );
  return saved;
}

void main() {
  test('la operación lleva fecha, motivo y responsable, sin foto', () {
    final op = buildIsolationOperation(
      IsolationDraft(
        animalId: 'a1',
        action: IsolationAction.isolate,
        date: DateTime(2026, 11, 22),
        reason: ' Tos ',
        responsibleId: 'p1',
      ),
      ranchId: 'r1',
      deviceId: 'd1',
      operationId: 'op1',
    );
    expect(op.kind, 'ISOLATION_CREATE');
    expect(op.resourceId, 'a1');
    expect(op.baseVersion, isNull);
    expect(op.payload, {
      'fecha_efectiva': '2026-11-22',
      'motivo': 'Tos',
      'responsable_id': 'p1',
    });
    expect(op.payload.keys.any((k) => k.contains('foto')), isFalse);
  });

  test('sin motivo no se arma la operación', () {
    expect(
      () => buildIsolationOperation(
        IsolationDraft(
          animalId: 'a1',
          action: IsolationAction.reintegrate,
          date: DateTime(2026, 11, 22),
          reason: '  ',
          responsibleId: 'p1',
        ),
        ranchId: 'r1',
        deviceId: 'd1',
        operationId: 'op1',
      ),
      throwsArgumentError,
    );
  });

  test('newIsolationOperationId es UUID v4', () {
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(newIsolationOperationId()),
      isTrue,
    );
  });

  testWidgets('aislar exige motivo y responsable y no pide foto', (
    tester,
  ) async {
    final saved = await pumpPage(tester);
    expect(find.text('No necesita foto.'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Aislar');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'Tos y fiebre');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(saved.single.action, IsolationAction.isolate);
    expect(saved.single.reason, 'Tos y fiebre');
    expect(saved.single.responsibleId, 'persona-1');
    expect(find.text('Aislamiento guardado en el teléfono.'), findsOneWidget);
  });

  testWidgets('sin permiso de aislamiento solo informa', (tester) async {
    await pumpPage(tester, permissions: const {'health.capture'});
    expect(
      find.text('No tienes permiso para aislar o reintegrar.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    'reintegrar muestra lo vigente y avisa revisión del veterinario',
    (tester) async {
      final saved = await pumpPage(
        tester,
        isolated: true,
        restrictions: const [
          ActiveRestriction('Retiro de carne vigente hasta 2026-12-01'),
          ActiveRestriction('Mantener aislado 10 días', professional: true),
        ],
      );
      expect(
        find.text('Retiro de carne vigente hasta 2026-12-01'),
        findsOneWidget,
      );
      expect(find.textContaining('no borra tratamientos'), findsOneWidget);
      expect(find.text('Hay una restricción del veterinario.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Ya no tose');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Reintegrar'));
      await tester.pumpAndSettle();
      expect(saved.single.action, IsolationAction.reintegrate);
    },
  );

  testWidgets('si falla guardar, los datos siguen en pantalla', (tester) async {
    await pumpPage(tester, fail: true);
    await tester.enterText(find.byType(TextField), 'Cojera');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Aislar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tus datos siguen aquí'), findsOneWidget);
    expect(find.text('Cojera'), findsOneWidget);
  });
}
