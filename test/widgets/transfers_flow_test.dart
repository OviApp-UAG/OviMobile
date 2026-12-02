// Transferencias entre ranchos desde la aplicación (MOB-037): «Animales» →
// «Transferencias entre ranchos». Cubre la preparación por un trabajador
// sin nada marcado de antemano, la confirmación del dueño del origen con
// avisos reconocidos uno por uno, la aceptación del dueño del destino con
// folio ocupado resuelto antes de aceptar (A-27), la habilitación por
// concesión y el aislamiento por cuenta y rancho. Servicio simulado: OviAPI
// todavía no publica estas rutas, así que no es una prueba de integración.
// Datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/transfers/pending_transfer_writes.dart';
import 'package:ovimobile/features/transfers/transfer_models.dart';
import 'package:ovimobile/features/transfers/transfer_service.dart';
import 'package:ovimobile/session/session_models.dart';

import '../support/animal_fakes.dart' show FakeAnimalService;
import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/transfer_fakes.dart';

RanchMembership _origin({
  String profile = 'WORKER',
  Set<String> permissions = workerTransferPermissions,
}) => membership(originRanch, profile: profile, permissions: permissions);

RanchMembership _destination({
  String profile = 'OWNER',
  Set<String> permissions = ownerTransferPermissions,
}) => membership(destinationRanch, profile: profile, permissions: permissions);

FakeAnimalService _originAnimals() =>
    FakeAnimalService()
      ..animals[originRanchId] = [
        transferAnimal(animalIdOne, 'OV-001', version: 4),
        transferAnimal(animalIdTwo, 'OV-002', version: 3),
        transferAnimal(animalIdThree, 'OV-003', inventory: 'TRANSFER_PENDING'),
      ];

Future<void> _openDetail(WidgetTester tester, String title) async {
  await tapVisible(tester, find.textContaining(title));
}

void main() {
  testWidgets('sin concesión de movimientos la entrada no aparece', (
    tester,
  ) async {
    final session = transferSession(
      memberships: [
        _origin(permissions: {'animals.view'}),
      ],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    await pumpTransferApp(
      tester,
      session: session,
      service: FakeTransferService(),
      animals: _originAnimals(),
    );
    await tester.tap(find.text('Animales'));
    await tester.pumpAndSettle();
    expect(find.text('Transferencias entre ranchos'), findsNothing);
  });

  testWidgets('el trabajador prepara un borrador sin nada marcado y la '
      'lista se congela al revisar', (tester) async {
    final session = transferSession(
      memberships: [_origin(), _destination(), membership(thirdRanch)],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: _originAnimals(),
    );
    await openTransfers(tester);
    await tapVisible(tester, find.text('Preparar transferencia'));

    // Nada viene marcado ni elegido.
    final boxes = tester.widgetList<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(boxes.every((box) => box.value == false), isTrue);
    // El animal con transferencia pendiente no se puede incluir.
    final pendingTile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Folio OV-003'),
    );
    expect(pendingTile.onChanged, isNull);
    // Destinos: solo los otros ranchos de la cuenta, ninguno elegido.
    expect(find.text('Rancho Destino Ficticio'), findsOneWidget);
    expect(find.text('Rancho Tercero Ficticio'), findsOneWidget);

    await tapVisible(tester, find.text('Revisar el borrador'));
    expect(find.textContaining('Marca al menos un animal'), findsWidgets);
    expect(find.textContaining('Elige el rancho destino.'), findsWidgets);
    expect(service.sendCalls, isEmpty);

    await tapVisible(tester, find.text('Folio OV-002'));
    await tapVisible(tester, find.text('Folio OV-001'));
    await tapVisible(tester, find.text('Rancho Destino Ficticio'));
    await enterVisible(tester, 'Fecha de entrega propuesta', '2026-12-05');
    await enterVisible(tester, 'Motivo', transferReason);
    await tapVisible(tester, find.text('Revisar el borrador'));

    expect(find.text('Revisa el borrador'), findsOneWidget);
    expect(find.text('Hacia: Rancho Destino Ficticio'), findsOneWidget);
    await tapVisible(tester, find.text('Crear el borrador'));

    final call = service.sendCalls.single;
    expect(call.ranchId, originRanchId);
    final draft = call.write as TransferDraft;
    expect(draft.animalIds, [animalIdTwo, animalIdOne]);
    expect(draft.versions.map((v) => v.version), [3, 4]);
    expect(draft.destinationRanchId, destinationRanchId);
    expect(draft.deliveryDate.toWire(), '2026-12-05');
    expect(find.text('El servidor registró la operación.'), findsOneWidget);
  });

  testWidgets('el trabajador no confirma ni cancela', (tester) async {
    final session = transferSession(
      memberships: [_origin()],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord();
    service.lists[(originRanchId, TransferDirection.outgoing)] = [record];
    service.details[(originRanchId, transferIdOne)] = record;
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: _originAnimals(),
    );
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Borrador');
    expect(find.text('Revisar y confirmar'), findsNothing);
    expect(find.text('Cancelar transferencia'), findsNothing);
    // El destino ajeno no se nombra.
    expect(find.textContaining('hacia otro rancho'), findsOneWidget);
  });

  testWidgets('el dueño del origen reconoce cada aviso y confirma con las '
      'versiones vistas', (tester) async {
    final session = transferSession(
      memberships: [
        _origin(profile: 'OWNER', permissions: ownerTransferPermissions),
      ],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(alerts: const [withdrawalAlert]);
    service.lists[(originRanchId, TransferDirection.outgoing)] = [record];
    service.details[(originRanchId, transferIdOne)] = record;
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: _originAnimals(),
    );
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Borrador');
    await tapVisible(tester, find.text('Revisar y confirmar'));

    // OV-001 cambió desde el borrador (versión 4 frente a 3).
    expect(
      find.textContaining('Su ficha cambió desde que se preparó el borrador.'),
      findsOneWidget,
    );
    final confirm = find.widgetWithText(
      FilledButton,
      'Confirmar transferencia',
    );
    await tester.scrollUntilVisible(confirm, 200, scrollable: pageScrollable());
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tapVisible(tester, find.text(withdrawalAlert.message!).last);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tapVisible(tester, confirm);
    expect(find.text('¿Confirmar la transferencia?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
    await tester.pumpAndSettle();

    final write = service.sendCalls.single.write as TransferConfirmation;
    expect(write.baseVersion, 1);
    expect(write.versions.map((v) => v.version), [4, 3]);
    expect(write.acknowledged.single.id, alertIdOne);
  });

  testWidgets('A-27: el destino resuelve el folio ocupado antes de aceptar y '
      'el cambio es una operación nueva', (tester) async {
    final session = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(
      status: TransferStatus.pendingAcceptance,
      version: 2,
      labels: const {animalIdOne: 'OV-001'},
    );
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    service.sendResults.add(
      const TransferWriteConflict(
        kind: TransferConflictKind.folio,
        message: UserMessage(title: 'Ocupado.', action: 'Elige otro.'),
        folioAnimalIndexes: {1},
        durable: true,
      ),
    );
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: FakeAnimalService(),
    );
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    expect(find.textContaining('Desde otro rancho'), findsNothing);
    await tapVisible(tester, find.text('Revisar y aceptar'));

    // Nada escrito de antemano.
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.every((f) => f.controller!.text.isEmpty), isTrue);

    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    expect(find.textContaining('2 folios necesitan corrección'), findsOne);
    expect(service.sendCalls, isEmpty);

    await enterVisible(tester, 'Animal con folio de origen OV-001', 'D-001');
    await enterVisible(tester, 'Animal 2 de 2', 'D-002');
    await tapVisible(tester, find.text('Usar la fecha propuesta'));
    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    expect(find.text('¿Aceptar la transferencia?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Aceptar'));
    await tester.pumpAndSettle();

    // El aviso queda arriba y el campo marcado, en su lugar.
    await tapVisible(tester, find.text('Ocupado.'));
    await tapVisible(
      tester,
      find.text('Este folio ya está ocupado en tu rancho.'),
    );
    final first = service.sendCalls.single;

    await enterVisible(tester, 'Animal 2 de 2', 'D-003');
    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    await tester.tap(find.widgetWithText(FilledButton, 'Aceptar'));
    await tester.pumpAndSettle();

    final second = service.sendCalls.last;
    expect(service.sendCalls, hasLength(2));
    expect(second.operationId, isNot(first.operationId));
    // La nueva operación se enlaza a la que terminó en conflicto (ADR-005).
    expect(first.supersedes, isNull);
    expect(second.supersedes, first.operationId);
    final acceptance = second.write as TransferAcceptance;
    expect(acceptance.folios.map((f) => f.folio), ['D-001', 'D-003']);
    expect(acceptance.deliveryDate.toWire(), '2026-11-20');
    expect(acceptance.versions.map((v) => v.version), [3, 3]);
  });

  testWidgets('una fecha de entrega futura no se acepta', (tester) async {
    final session = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(
      status: TransferStatus.pendingAcceptance,
      deliveryDate: null,
    );
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    await pumpTransferApp(tester, session: session, service: service);
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    await tapVisible(tester, find.text('Revisar y aceptar'));
    await enterVisible(tester, 'Animal 1 de 2', 'D-001');
    await enterVisible(tester, 'Animal 2 de 2', 'D-002');
    await enterVisible(tester, 'Fecha de entrega', '2999-01-01');
    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    expect(
      find.textContaining('La fecha no puede ser posterior a hoy.'),
      findsWidgets,
    );
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('sin dueño confirmador no se acepta ni se rechaza', (
    tester,
  ) async {
    final session = transferSession(
      memberships: [
        _destination(profile: 'WORKER', permissions: workerTransferPermissions),
      ],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(status: TransferStatus.pendingAcceptance);
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    await pumpTransferApp(tester, session: session, service: service);
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    expect(find.text('Revisar y aceptar'), findsNothing);
    expect(find.text('Rechazar transferencia'), findsNothing);
  });

  testWidgets('vencida según el plazo: no se ofrece aceptar', (tester) async {
    final session = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(
      status: TransferStatus.pendingAcceptance,
      expiresAt: DateTime.utc(2000, 1, 1),
    );
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    await pumpTransferApp(tester, session: session, service: service);
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    expect(find.textContaining('La propuesta venció'), findsOneWidget);
    expect(find.text('Revisar y aceptar'), findsNothing);
  });

  testWidgets('el destino rechaza con motivo', (tester) async {
    final session = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(
      status: TransferStatus.pendingAcceptance,
      version: 2,
    );
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    await pumpTransferApp(tester, session: session, service: service);
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    await tapVisible(tester, find.text('Rechazar transferencia'));
    await tester.enterText(find.byType(TextField).last, 'corto');
    await tester.tap(
      find.widgetWithText(FilledButton, 'Rechazar transferencia'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('al menos 10 caracteres'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).last,
      'No tenemos corral disponible',
    );
    await tester.tap(
      find.widgetWithText(FilledButton, 'Rechazar transferencia'),
    );
    await tester.pumpAndSettle();
    final write = service.sendCalls.single.write as TransferRejection;
    expect(write.baseVersion, 2);
    expect(write.reason, 'No tenemos corral disponible');
  });

  testWidgets('la operación sin resultado de una cuenta y rancho no aparece '
      'con otra cuenta ni con otro rancho', (tester) async {
    final store = MemoryPendingIntentStore();
    final lost = FakeTransferService()..loseNextResponse = true;
    final earlier = PendingTransferWrites(store: store);
    await earlier.restore(transferAccount.id, destinationRanchId);
    await earlier.start(
      lost,
      accountId: transferAccount.id,
      ranchId: destinationRanchId,
      write: TransferRejection(
        id: transferIdOne,
        baseVersion: 2,
        reason: 'No tenemos corral disponible',
      ),
    );
    earlier.dispose();

    // Otra cuenta en el mismo rancho.
    final other = transferSession(
      account: otherAccount,
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(other.dispose);
    await pumpTransferApp(
      tester,
      session: other,
      service: FakeTransferService(),
      store: store,
    );
    await openTransfers(tester);
    expect(find.textContaining('no tiene resultado confirmado'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    // La misma cuenta en otro rancho.
    final elsewhere = transferSession(
      memberships: [
        _origin(profile: 'OWNER', permissions: ownerTransferPermissions),
        _destination(),
      ],
      active: originRanchId,
    );
    addTearDown(elsewhere.dispose);
    await pumpTransferApp(
      tester,
      session: elsewhere,
      service: FakeTransferService(),
      store: store,
    );
    await openTransfers(tester);
    expect(find.textContaining('no tiene resultado confirmado'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    // La misma cuenta en ese rancho: se ve y se consulta antes de reenviar.
    final same = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(same.dispose);
    final service = FakeTransferService()
      ..applied[lost.sendCalls.single.operationId] = transferIdOne;
    await pumpTransferApp(
      tester,
      session: same,
      service: service,
      store: store,
    );
    await openTransfers(tester);
    expect(
      find.text(
        'El rechazo de la transferencia no tiene resultado confirmado.',
      ),
      findsOneWidget,
    );
    await tapVisible(tester, find.text('Consultar y reintentar'));
    expect(service.order, ['lookup']);
    expect(service.sendCalls, isEmpty);
    expect(find.text('El servidor registró la operación.'), findsOneWidget);
  });

  testWidgets('sin los avisos de la propuesta no se ofrece confirmar', (
    tester,
  ) async {
    final session = transferSession(
      memberships: [
        _origin(profile: 'OWNER', permissions: ownerTransferPermissions),
      ],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final record = transferRecord(alerts: null);
    service.lists[(originRanchId, TransferDirection.outgoing)] = [record];
    service.details[(originRanchId, transferIdOne)] = record;
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: _originAnimals(),
    );
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Borrador');
    final confirm = find.widgetWithText(FilledButton, 'Revisar y confirmar');
    await tester.scrollUntilVisible(confirm, 200, scrollable: pageScrollable());
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tapVisible(
      tester,
      find.text('No se pudieron leer los avisos sanitarios de la propuesta.'),
    );
  });

  testWidgets('al revisar el borrador se relee cada animal: uno que dejó de '
      'estar activo no se incluye y se congela la versión vigente', (
    tester,
  ) async {
    final session = transferSession(
      memberships: [_origin(), _destination()],
      active: originRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService();
    final animals = _originAnimals();
    await pumpTransferApp(
      tester,
      session: session,
      service: service,
      animals: animals,
    );
    await openTransfers(tester);
    await tapVisible(tester, find.text('Preparar transferencia'));
    await tapVisible(tester, find.text('Folio OV-001'));
    await tapVisible(tester, find.text('Folio OV-002'));
    await tapVisible(tester, find.text('Rancho Destino Ficticio'));
    await enterVisible(tester, 'Fecha de entrega propuesta', '2026-12-05');
    await enterVisible(tester, 'Motivo', transferReason);

    // Entre la lista y la revisión, OV-001 murió y OV-002 cambió.
    animals.animals[originRanchId] = [
      transferAnimal(animalIdOne, 'OV-001', version: 5, inventory: 'DEAD'),
      transferAnimal(animalIdTwo, 'OV-002', version: 9),
    ];
    await tapVisible(tester, find.text('Revisar el borrador'));
    expect(find.textContaining('OV-001 ya no se puede incluir'), findsWidgets);
    expect(find.text('Revisa el borrador'), findsNothing);

    await tapVisible(tester, find.text('Folio OV-001'));
    await tapVisible(tester, find.text('Revisar el borrador'));
    await tapVisible(tester, find.text('Crear el borrador'));
    final draft = service.sendCalls.single.write as TransferDraft;
    expect(draft.animalIds, [animalIdTwo]);
    expect(draft.versions.single.version, 9);
  });

  testWidgets('un 400 al aceptar marca el campo y conserva lo escrito', (
    tester,
  ) async {
    final session = transferSession(
      memberships: [_destination()],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    final service = FakeTransferService()
      ..sendResults.add(
        const TransferWriteRejected(
          message: UserMessage(
            title: 'El servidor no aceptó los datos.',
            action: 'Revisa lo marcado.',
          ),
          details: [
            (field: 'fecha_entrega', message: 'Cruza un evento posterior.'),
          ],
        ),
      );
    final record = transferRecord(status: TransferStatus.pendingAcceptance);
    service.lists[(destinationRanchId, TransferDirection.incoming)] = [record];
    service.details[(destinationRanchId, transferIdOne)] = record;
    await pumpTransferApp(tester, session: session, service: service);
    await openTransfers(tester);
    await _openDetail(tester, '2 animales · Pendiente de aceptación');
    await tapVisible(tester, find.text('Revisar y aceptar'));
    await enterVisible(tester, 'Animal 1 de 2', 'D-001');
    await enterVisible(tester, 'Animal 2 de 2', 'D-002');
    await tapVisible(tester, find.text('Usar la fecha propuesta'));
    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    await tester.tap(find.widgetWithText(FilledButton, 'Aceptar'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Cruza un evento posterior.'), findsWidgets);
    await tapVisible(tester, find.text('D-001'));
    final first = service.sendCalls.single;
    await tapVisible(tester, find.text('Revisar y aceptar el lote'));
    await tester.tap(find.widgetWithText(FilledButton, 'Aceptar'));
    await tester.pumpAndSettle();
    expect(service.sendCalls, hasLength(2));
    expect(service.sendCalls.last.supersedes, first.operationId);
  });

  testWidgets('tras reiniciar, una operación sin resultado conserva el acceso '
      'aunque ya no haya concesión de movimientos', (tester) async {
    final store = MemoryPendingIntentStore();
    final lost = FakeTransferService()..loseNextResponse = true;
    final earlier = PendingTransferWrites(store: store);
    await earlier.restore(transferAccount.id, destinationRanchId);
    await earlier.start(
      lost,
      accountId: transferAccount.id,
      ranchId: destinationRanchId,
      write: TransferRejection(
        id: transferIdOne,
        baseVersion: 2,
        reason: 'No tenemos corral disponible',
      ),
    );
    earlier.dispose();

    final session = transferSession(
      memberships: [
        _destination(permissions: {'animals.view'}),
      ],
      active: destinationRanchId,
    );
    addTearDown(session.dispose);
    await pumpTransferApp(
      tester,
      session: session,
      service: FakeTransferService(),
      store: store,
    );
    await openTransfers(tester);
    expect(
      find.text(
        'El rechazo de la transferencia no tiene resultado confirmado.',
      ),
      findsOneWidget,
    );
  });
}
