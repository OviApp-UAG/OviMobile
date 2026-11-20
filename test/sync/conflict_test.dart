import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/sync/conflict.dart';
import 'package:ovimobile/sync/conflict_page.dart';

final original = QueuedOperation(
  operationId: 'op-original',
  ranchId: 'rancho-ficticio-1',
  deviceId: 'dispositivo-ficticio-1',
  kind: 'CORRAL_ASSIGNMENT',
  resourceId: 'animal-ficticio-1',
  baseVersion: 1,
  effectiveDate: '2026-11-18',
  payload: {'corral_id': 'c3', 'nota': 'cambio de corral'},
  state: OperationState.conflict,
);

ConflictDetails details({String route = 'OWNER'}) => ConflictDetails.fromJson(
  'animal-ficticio-1',
  {
    'version_actual': 2,
    'base_version': 1,
    'campos': [
      {'campo': 'corral_id', 'actual': 'c2', 'propuesto': 'c3', 'ruta': route},
    ],
  },
);

void main() {
  group('ConflictDetails', () {
    test('lee campos, versiones y rutas', () {
      final d = details();
      expect(d.currentVersion, 2);
      expect(d.fields.single.current, 'c2');
      expect(d.fields.single.route, ConflictRoute.owner);
      expect(d.canResolveOnPhone(ownerPermission: true), isTrue);
      expect(d.canResolveOnPhone(ownerPermission: false), isFalse);
    });

    test('ruta desconocida no se resuelve en el teléfono', () {
      final d = details(route: 'ALGO_NUEVO');
      expect(d.fields.single.route, ConflictRoute.institutional);
      expect(d.canResolveOnPhone(ownerPermission: true), isFalse);
    });
  });

  group('buildResolutionOperation', () {
    test(
      'usar mi captura crea operación nueva enlazada con versión vigente',
      () {
        final r = buildResolutionOperation(
          original: original,
          details: details(),
          choices: {'corral_id': ConflictChoice.useMine},
          newOperationId: 'op-nueva',
          reason: 'Se movió ayer',
        );
        expect(r.operationId, 'op-nueva');
        expect(r.supersedesOperationId, 'op-original');
        expect(r.baseVersion, 2);
        expect(r.payload, {
          'nota': 'cambio de corral',
          'corral_id': 'c3',
          'motivo_resolucion': 'Se movió ayer',
        });
        expect(original.payload['corral_id'], 'c3');
      },
    );

    test('conservar actual no reenvía el campo en conflicto', () {
      final r = buildResolutionOperation(
        original: original,
        details: details(),
        choices: {'corral_id': ConflictChoice.keepCurrent},
        newOperationId: 'op-nueva',
        reason: 'El corral bueno es c2',
      );
      expect(r.payload.containsKey('corral_id'), isFalse);
    });

    test('exige decidir cada campo y dar motivo', () {
      expect(
        () => buildResolutionOperation(
          original: original,
          details: details(),
          choices: const {},
          newOperationId: 'x',
          reason: 'motivo',
        ),
        throwsArgumentError,
      );
      expect(
        () => buildResolutionOperation(
          original: original,
          details: details(),
          choices: {'corral_id': ConflictChoice.useMine},
          newOperationId: 'x',
          reason: '  ',
        ),
        throwsArgumentError,
      );
    });

    test('newOperationUuid es UUID v4', () {
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(newOperationUuid()),
        isTrue,
      );
    });
  });

  group('ConflictPage', () {
    Future<List<QueuedOperation>> pumpPage(
      WidgetTester tester, {
      ConflictDetails? conflict,
      bool ownerPermission = true,
      String? rejection,
    }) async {
      final saved = <QueuedOperation>[];
      await tester.binding.setSurfaceSize(const Size(420, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildOviTheme(),
          home: ConflictPage(
            operation: original,
            details: conflict,
            rejectionMessage: rejection,
            ownerPermission: ownerPermission,
            fieldLabels: const {'corral_id': 'Corral'},
            newOperationId: () => 'op-nueva',
            onResolve: (r) async => saved.add(r),
          ),
        ),
      );
      return saved;
    }

    testWidgets('muestra actual y propuesto y resuelve con motivo', (
      tester,
    ) async {
      final saved = await pumpPage(tester, conflict: details());
      expect(find.text('Corral'), findsOneWidget);
      expect(find.text('Actual: c2'), findsOneWidget);
      expect(find.text('Tu captura: c3'), findsOneWidget);
      expect(find.textContaining('nada se sobrescribió'), findsOneWidget);

      final save = find.widgetWithText(FilledButton, 'Guardar decisión');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.tap(find.text('Usar mi captura (c3)'));
      await tester.enterText(find.byType(TextField), 'Se movió ayer');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(saved.single.supersedesOperationId, 'op-original');
      expect(saved.single.payload['corral_id'], 'c3');
    });

    testWidgets('sin permiso de dueño solo explica', (tester) async {
      await pumpPage(tester, conflict: details(), ownerPermission: false);
      expect(find.text('Lo resuelve otra persona.'), findsOneWidget);
      expect(find.text('Guardar decisión'), findsNothing);
    });

    testWidgets('campo institucional lo revisa la asociación', (tester) async {
      await pumpPage(tester, conflict: details(route: 'INSTITUTIONAL'));
      expect(find.textContaining('lo revisa la asociación'), findsOneWidget);
      expect(find.byType(RadioListTile<ConflictChoice>), findsNothing);
    });

    testWidgets('rechazo conserva la captura y no reintenta', (tester) async {
      await pumpPage(tester, rejection: 'El corral no existe en este rancho.');
      expect(find.text('El corral no existe en este rancho.'), findsOneWidget);
      expect(
        find.textContaining('sigue guardada en el teléfono'),
        findsOneWidget,
      );
    });
  });
}
