// MOB-023: pantallas de conflictos y rechazos. La resolución se prueba con
// una edición versionada ficticia (`fictionalEditKind`): los tipos reales de
// la cola son altas sin versión base y nunca la ofrecen. Usan una cola en
// memoria con
// el mismo contrato que la real; el comportamiento contra SQLite está en
// conflict_center_test.dart.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/conflicts/conflict_center.dart';
import 'package:ovimobile/conflicts/conflict_current.dart';
import 'package:ovimobile/conflicts/conflict_detail_page.dart';
import 'package:ovimobile/conflicts/conflict_queue_port.dart';
import 'package:ovimobile/conflicts/conflict_scope.dart';
import 'package:ovimobile/conflicts/conflicts_page.dart';
import 'package:ovimobile/storage/operation_queue.dart';

import '../support/conflict_fakes.dart';
import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';

void main() {
  late MemoryConflictQueue queue;
  late ActorSlot actor;
  late FakeCurrentReader reader;
  late MemoryPendingIntentStore intents;

  setUp(() {
    queue = MemoryConflictQueue();
    actor = ActorSlot(ownerActor());
    reader = FakeCurrentReader();
    intents = MemoryPendingIntentStore();
  });

  /// Pantalla alta: toda la página queda construida y a la vista.
  void tallSurface(WidgetTester tester, {double width = 400}) {
    tester.view.physicalSize = Size(width, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<ConflictCenter> pump(
    WidgetTester tester, {
    Widget home = const ConflictsPage(),
    bool tall = true,
    ConflictQueuePort? port,
  }) async {
    if (tall) tallSurface(tester);
    final center = ConflictCenter(
      queue: port ?? queue,
      actor: () => actor.actor,
      actorChanges: actor,
      intents: intents,
      currentReader: reader,
      kinds: pageTestKinds(),
      clock: () => DateTime.utc(2026, 11, 20, 9),
    );
    addTearDown(center.dispose);
    await tester.pumpWidget(
      ConflictScope(
        center: center,
        child: MaterialApp(theme: buildOviTheme(), home: home),
      ),
    );
    await tester.pumpAndSettle();
    return center;
  }

  Future<void> openFirst(WidgetTester tester) async {
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
  }

  List<QueuedOperation> successorsOf(String id) => [
    for (final op in queue.operations)
      if (op.supersedesOperationId == id) op,
  ];

  group('lista', () {
    testWidgets('sin capturas en conflicto lo dice y no inventa nada', (
      tester,
    ) async {
      await pump(tester);

      expect(
        find.text('No hay capturas en conflicto ni rechazadas en este rancho.'),
        findsOneWidget,
      );
      expect(find.byType(ListTile), findsNothing);
    });

    testWidgets('muestra conflictos y rechazos con su estado y la fecha del '
        'hecho', (tester) async {
      queue
        ..add()
        ..add(
          state: OperationState.rejected,
          errorCode: 'VALIDATION_ERROR',
          errorMessage: 'Revisa los datos enviados.',
        );

      await pump(tester);

      expect(find.text('Cambio de corral ficticio'), findsNWidgets(2));
      expect(
        find.text('En conflicto\nFecha del hecho: 18 de noviembre de 2026'),
        findsOneWidget,
      );
      expect(
        find.text('Rechazada\nFecha del hecho: 18 de noviembre de 2026'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Ninguna se borra ni se vuelve a enviar sola'),
        findsOneWidget,
      );
    });

    testWidgets('sin acceso no muestra ninguna captura', (tester) async {
      queue
        ..add()
        ..open = false;

      await pump(tester);

      expect(find.text('No hay capturas que mostrar.'), findsOneWidget);
      expect(find.byType(ListTile), findsNothing);
    });
  });

  group('detalle de un conflicto de versión', () {
    testWidgets('muestra motivo, fechas, lo capturado y el valor vigente', (
      tester,
    ) async {
      queue.add();
      await pump(tester);
      await openFirst(tester);

      expect(
        find.text('Alguien más cambió este registro antes.'),
        findsOneWidget,
      );
      expect(find.text('Motivo que dio el servidor'), findsOneWidget);
      expect(find.text(versionConflictMessage), findsOneWidget);
      expect(find.text('18 de noviembre de 2026'), findsOneWidget);
      expect(
        find.text('18 de noviembre de 2026, 09:00 (hora del centro de México)'),
        findsOneWidget,
      );
      expect(
        find.text('19 de noviembre de 2026, 09:05 (hora del centro de México)'),
        findsOneWidget,
      );
      // Propuesto.
      expect(find.text('Corral ficticio B'), findsOneWidget);
      // Vigente.
      expect(find.text('Valor vigente en el servidor'), findsOneWidget);
      // El mismo dato, tal como está hoy en el servidor.
      expect(find.text('Corral ficticio A'), findsOneWidget);
      expect(find.text('Corral'), findsNWidgets(2));
      expect(reader.lastFields, [
        'folio',
        'estado_inventario',
        'corral_nombre',
      ]);
      expect(find.text('OV-FICTICIO-7'), findsOneWidget);
      expect(find.text('Activo en el rancho'), findsOneWidget);
      expect(find.text('5 (tu captura se hizo sobre la 3)'), findsOneWidget);
      expect(
        find.text('19 de noviembre de 2026, 08:30 (hora del centro de México)'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsOneWidget);
      // Ni identificadores ni códigos del contrato.
      expect(find.textContaining('VERSION_CONFLICT'), findsNothing);
      expect(find.textContaining(conflictAnimal), findsNothing);
      expect(find.textContaining('operacion-ficticia'), findsNothing);
    });

    testWidgets('confirmar guarda una sola captura nueva y deja de ofrecerse', (
      tester,
    ) async {
      final id = queue.add();
      await pump(tester);
      await openFirst(tester);

      await tester.tap(find.text(conflictConfirmAction));
      await tester.pumpAndSettle();
      expect(find.text('¿Confirmar tu captura?'), findsOneWidget);
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();

      expect(
        find.text('Tu captura quedó guardada en este teléfono.'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsNothing);
      final created = successorsOf(id).single;
      expect(created.baseVersion, 5);
      expect(created.payload, editPayload);
      expect(queue.operations.first.state, OperationState.conflict);

      // Al volver a entrar, la captura aparece como ya atendida.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Resolución guardada en este teléfono\n'
          'Fecha del hecho: 18 de noviembre de 2026',
        ),
        findsOneWidget,
      );
      await openFirst(tester);
      expect(
        find.text('Ya guardaste una captura que sustituye a esta.'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(successorsOf(id), hasLength(1));
    });

    testWidgets('cancelar la confirmación no guarda nada', (tester) async {
      final id = queue.add();
      await pump(tester);
      await openFirst(tester);

      await tester.tap(find.text(conflictConfirmAction));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(successorsOf(id), isEmpty);
      expect(intents.entries, isEmpty);
      expect(find.text(conflictConfirmAction), findsOneWidget);
    });

    testWidgets('un trabajador ve el conflicto, pero no el botón: lo resuelve '
        'el dueño', (tester) async {
      final id = queue.add();
      actor.actor = ownerActor(profile: 'WORKER');
      await pump(tester);
      await openFirst(tester);

      expect(find.text('Corral ficticio B'), findsOneWidget);
      expect(find.text('OV-FICTICIO-7'), findsOneWidget);
      expect(
        find.text('Resolver este conflicto corresponde al dueño del rancho.'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(successorsOf(id), isEmpty);
    });

    testWidgets('si ya no puede leer el registro, no se muestra el valor '
        'vigente ni se ofrece resolver', (tester) async {
      queue.add();
      reader.result = const ConflictCurrentNotVisible();
      await pump(tester);
      await openFirst(tester);

      expect(
        find.text('Ya no puedes consultar este registro.'),
        findsOneWidget,
      );
      expect(find.text('OV-FICTICIO-7'), findsNothing);
      expect(find.text('Activo en el rancho'), findsNothing);
      expect(find.textContaining('tu captura se hizo sobre'), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
      // Lo capturado sigue a la vista.
      expect(find.text('Corral ficticio B'), findsOneWidget);
    });

    testWidgets('sin la concesión de consulta ni siquiera se pregunta al '
        'servidor', (tester) async {
      queue.add();
      actor.actor = ownerActor(permissions: {'animals.edit'});
      await pump(tester);
      await openFirst(tester);

      expect(reader.requests, isEmpty);
      expect(
        find.text('Ya no puedes consultar este registro.'),
        findsOneWidget,
      );
      expect(find.text('OV-FICTICIO-7'), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
    });

    testWidgets('sin conexión explica qué hacer y permite consultar de nuevo', (
      tester,
    ) async {
      queue.add();
      reader.result = unavailableCurrent;
      await pump(tester);
      await openFirst(tester);

      expect(
        find.text('No fue posible comunicarse con el servidor de OviApp.'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsNothing);

      reader.result = currentAnimal(version: 8);
      await tester.tap(find.text(conflictReloadCurrentAction));
      await tester.pumpAndSettle();

      expect(find.text('8 (tu captura se hizo sobre la 3)'), findsOneWidget);
      expect(find.text(conflictConfirmAction), findsOneWidget);
    });

    testWidgets('si la resolución queda en duda no ofrece repetirla hasta '
        'comprobarla', (tester) async {
      final id = queue.add();
      final faulty = FaultyQueue(queue)
        ..confirmAnswers = ConflictWriteStatus.inDoubt
        ..intentAnswers = ConflictIntentStatus.inDoubt;
      await pump(tester, port: faulty);
      await openFirst(tester);

      await tester.tap(find.text(conflictConfirmAction));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();

      expect(
        find.text('No se sabe si la captura nueva quedó guardada.'),
        findsOneWidget,
      );
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(successorsOf(id), isEmpty);

      // Al comprobarlo resulta que no se había guardado: vuelve a ofrecerse
      // y, al confirmar, existe una sola.
      faulty
        ..confirmAnswers = null
        ..intentAnswers = null;
      await tester.tap(find.text(conflictRecheckAction));
      await tester.pumpAndSettle();
      await tester.tap(find.text(conflictConfirmAction));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();

      expect(successorsOf(id), hasLength(1));
      expect(faulty.registeredIntents, 1);
    });
  });

  group('otros casos', () {
    testWidgets('una captura rechazada muestra el motivo y lo capturado, sin '
        'reenvío ni valor vigente', (tester) async {
      final id = queue.add(
        kind: 'WEIGHT_CREATE',
        baseVersion: null,
        payload: const {'peso_kg': 41.5, 'hito': 'CODIGO_DE_HITO'},
        state: OperationState.rejected,
        errorCode: 'VALIDATION_ERROR',
        errorMessage: 'El peso está fuera de los límites permitidos.',
      );
      await pump(tester);
      await openFirst(tester);

      expect(
        find.text('El servidor rechazó esta captura por sus datos.'),
        findsOneWidget,
      );
      expect(
        find.text('El peso está fuera de los límites permitidos.'),
        findsOneWidget,
      );
      expect(find.text('41.5 kg'), findsOneWidget);
      expect(
        find.text('Esta captura no se puede volver a enviar igual.'),
        findsOneWidget,
      );
      // Un código de catálogo no se muestra como si fuera un texto.
      expect(find.textContaining('CODIGO_DE_HITO'), findsNothing);
      expect(find.text(conflictCurrentValueTitle), findsNothing);
      expect(find.text(conflictCurrentStateTitle), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(find.text(conflictCorrectAction), findsNothing);
      expect(reader.requests, isEmpty);
      expect(successorsOf(id), isEmpty);
    });

    testWidgets('un conflicto de estado se explica y no se confirma', (
      tester,
    ) async {
      final id = queue.add(
        kind: 'WEIGHT_CREATE',
        baseVersion: null,
        payload: const {'peso_kg': 41.5},
        errorCode: 'STATE_CONFLICT',
        errorMessage: null,
      );
      reader.result = currentAnimal(
        values: const {'folio': 'OV-FICTICIO-7', 'estado_inventario': 'DEAD'},
      );
      await pump(tester);
      await openFirst(tester);

      expect(
        find.text('El estado actual del registro no admite esta captura.'),
        findsOneWidget,
      );
      expect(find.text('Peso'), findsNWidgets(2));
      expect(find.text('41.5 kg'), findsOneWidget);
      // La ficha del animal solo da contexto: no es «el valor vigente».
      expect(find.text(conflictCurrentStateTitle), findsOneWidget);
      expect(find.text(conflictCurrentValueTitle), findsNothing);
      expect(find.text('Muerto'), findsOneWidget);
      expect(successorsOf(id), isEmpty);
      expect(find.text('Revisa el estado del registro.'), findsOneWidget);
      expect(find.text('Motivo que dio el servidor'), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
    });

    testWidgets('un parto en conflicto explica su ruta institucional', (
      tester,
    ) async {
      queue.add(
        kind: 'BIRTH_CREATE',
        baseVersion: null,
        errorCode: 'STATE_CONFLICT',
        payload: const {
          'madre_id': '00000000-0000-4000-8000-000000000001',
          'crias': [
            {'sexo': 'FEMALE'},
            {'sexo': 'MALE'},
          ],
        },
      );
      await pump(tester);
      await openFirst(tester);

      expect(find.text('Parto'), findsOneWidget);
      expect(find.text('Crías capturadas'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(
        find.text('Este conflicto no se resuelve desde el teléfono.'),
        findsOneWidget,
      );
      expect(find.textContaining('fija la filiación'), findsOneWidget);
      expect(find.textContaining('00000000-0000-4000'), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
    });

    testWidgets('un tipo de captura desconocido no muestra valores ni '
        'acciones', (tester) async {
      queue.add(
        kind: 'TIPO_FICTICIO_NUEVO',
        payload: const {'dato_ficticio': 'valor que no se debe mostrar'},
      );
      await pump(tester);

      expect(find.text('Captura'), findsOneWidget);
      await openFirst(tester);

      expect(find.textContaining('valor que no se debe mostrar'), findsNothing);
      expect(find.textContaining('dato_ficticio'), findsNothing);
      expect(
        find.textContaining('no conoce este tipo de captura'),
        findsNWidgets(2),
      );
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(reader.requests, isEmpty);
    });

    testWidgets('otra pantalla puede abrir el detalle directamente, antes de '
        'que la cola termine de leerse', (tester) async {
      final id = queue.add();

      await pump(
        tester,
        home: ConflictDetailPage(
          scope: (accountId: conflictAccount, ranchId: conflictRanch),
          operationId: id,
        ),
      );

      expect(find.text('Corral ficticio B'), findsOneWidget);
      expect(find.text('OV-FICTICIO-7'), findsOneWidget);
      expect(reader.requests, hasLength(1));
      expect(find.text(conflictConfirmAction), findsOneWidget);
    });

    testWidgets('el detalle de otra cuenta u otro rancho no muestra nada', (
      tester,
    ) async {
      final id = queue.add();

      await pump(
        tester,
        home: ConflictDetailPage(
          scope: (accountId: conflictAccount, ranchId: otherRanch),
          operationId: id,
        ),
      );

      expect(find.text('Corral ficticio B'), findsNothing);
      expect(reader.requests, isEmpty);
      expect(
        find.textContaining('ya no está en la lista del rancho activo'),
        findsOneWidget,
      );
    });

    testWidgets('el segundo intento se identifica como tal', (tester) async {
      final first = queue.add();
      queue.add(supersedes: first, baseVersion: 5);
      await pump(tester);

      expect(
        find.text('Cambio de corral ficticio · intento 2'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Sustituida por otro intento\n'
          'Fecha del hecho: 18 de noviembre de 2026',
        ),
        findsOneWidget,
      );
      await openFirst(tester);
      expect(find.textContaining('Intento 2'), findsOneWidget);
      expect(find.text('5 (tu captura se hizo sobre la 5)'), findsOneWidget);
    });
  });

  group('cambio de cuenta o de rancho', () {
    testWidgets('con el detalle abierto, al cambiar de rancho deja de '
        'mostrarse la captura', (tester) async {
      queue.add();
      await pump(tester);
      await openFirst(tester);
      expect(find.text('Corral ficticio B'), findsOneWidget);

      queue.reopen(scope: (accountId: conflictAccount, ranchId: otherRanch));
      actor.actor = ownerActor(ranchId: otherRanch);
      await tester.pumpAndSettle();

      expect(find.text('Corral ficticio B'), findsNothing);
      expect(find.text('OV-FICTICIO-7'), findsNothing);
      expect(find.text(conflictConfirmAction), findsNothing);
      expect(
        find.textContaining('ya no está en la lista del rancho activo'),
        findsOneWidget,
      );
    });

    testWidgets('con la lista abierta, al bloquearse el acceso no queda '
        'ninguna captura a la vista', (tester) async {
      queue.add();
      await pump(tester);
      expect(find.byType(ListTile), findsOneWidget);

      queue
        ..open = false
        ..reopen(keepOperations: true);
      await tester.pumpAndSettle();

      expect(find.byType(ListTile), findsNothing);
      expect(find.text('No hay capturas que mostrar.'), findsOneWidget);
    });
  });

  group('entrada en «Cuenta y rancho»', () {
    Widget entry() =>
        const Scaffold(body: SingleChildScrollView(child: ConflictsEntry()));

    testWidgets('sin acceso a las capturas no aparece', (tester) async {
      queue.open = false;

      await pump(tester, home: entry());

      expect(find.text(conflictsEntryTitle), findsNothing);
      expect(find.text(conflictsEntryAction), findsNothing);
    });

    testWidgets('dice cuántas capturas piden atención y abre la lista', (
      tester,
    ) async {
      final first = queue.add();
      queue
        ..add(state: OperationState.rejected, errorCode: 'VALIDATION_ERROR')
        // Ya atendida: no cuenta.
        ..add(state: OperationState.onDevice, supersedes: first);

      await pump(tester, home: entry());

      expect(
        find.text('Una captura de este rancho pide tu atención.'),
        findsOneWidget,
      );
      await tester.tap(find.text(conflictsEntryAction));
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNWidgets(2));
    });

    testWidgets('la aplicación sin almacenamiento abierto no la muestra', (
      tester,
    ) async {
      final session = twoRanchSession()..selectRanch(ranchOne.id);
      await pumpOviApp(tester, session: session);
      await tester.tap(find.text('Cuenta y rancho').last);
      await tester.pumpAndSettle();

      expect(find.text('Tus ranchos'), findsOneWidget);
      expect(find.text(conflictsEntryTitle), findsNothing);
    });
  });

  group('360 px y texto ampliado', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('lista y detalle sin desbordes con escala $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        queue
          ..add()
          ..add(
            state: OperationState.rejected,
            errorCode: 'VALIDATION_ERROR',
            errorMessage:
                'Mensaje ficticio muy largo del servidor para comprobar que '
                'el texto envuelve sin cortar la pantalla de trescientos '
                'sesenta puntos.',
          );

        await pump(tester, tall: false);
        expect(tester.takeException(), isNull);
        final tile = find.text(
          'En conflicto\nFecha del hecho: 18 de noviembre de 2026',
        );
        await tester.scrollUntilVisible(
          tile,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final button = find.text(conflictConfirmAction);
        // La lista sigue montada debajo: se desplaza la del detalle. Con el
        // texto al doble la página mide varios miles de puntos.
        await tester.scrollUntilVisible(
          button,
          300,
          scrollable: find.byType(Scrollable).last,
          maxScrolls: 100,
        );
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }
  });
}
