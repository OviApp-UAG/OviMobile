// Datos sintéticos y un servicio de transferencias simulado (MOB-037),
// exclusivos de las pruebas. OviAPI todavía no publica estas rutas
// (API-046/API-047): esto no es una prueba de integración. Todos los datos
// son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/transfers/transfer_grants.dart';
import 'package:ovimobile/features/transfers/transfer_models.dart';
import 'package:ovimobile/features/transfers/transfer_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import 'animal_fakes.dart';
import 'fixtures.dart';
import 'pending_intent_fakes.dart';

export 'animal_fakes.dart'
    show animalIdOne, animalIdThree, animalIdTwo, scrollIntoView;

// ------------------------------------------------------------ identificadores

const originRanchId = '6a7b8c9d-0001-4a1b-8c2d-000000000101';
const destinationRanchId = '6a7b8c9d-0002-4a1b-9c2d-000000000102';
const thirdRanchId = '6a7b8c9d-0003-4a1b-ac2d-000000000103';
const transferIdOne = '7b8c9d0e-0001-4b2c-8d3e-000000000201';
const transferIdTwo = '7b8c9d0e-0002-4b2c-9d3e-000000000202';
const alertIdOne = '8c9d0e1f-0001-4c3d-ae4f-000000000301';

const originRanch = Ranch(id: originRanchId, name: 'Rancho Origen Ficticio');
const destinationRanch = Ranch(
  id: destinationRanchId,
  name: 'Rancho Destino Ficticio',
);
const thirdRanch = Ranch(id: thirdRanchId, name: 'Rancho Tercero Ficticio');

const transferAccount = Account(
  id: 'cuenta-transferencias-1',
  name: 'Persona Ficticia de Transferencias',
);
const otherAccount = Account(
  id: 'cuenta-transferencias-2',
  name: 'Otra Persona Ficticia',
);

/// Motivo ficticio válido (10 o más caracteres).
const transferReason = 'Venta acordada con el rancho vecino ficticio';

/// Concesiones de un trabajador que prepara movimientos.
const workerTransferPermissions = {'animals.view', movementsPreparePermission};

/// Concesiones de un dueño que prepara y confirma.
const ownerTransferPermissions = {
  'animals.view',
  movementsPreparePermission,
  movementsConfirmPermission,
};

/// Sesión con un vínculo por rancho dado y [active] como rancho activo.
SessionController transferSession({
  Account account = transferAccount,
  required List<RanchMembership> memberships,
  required String active,
}) => SessionController()
  ..establish(
    account: account,
    memberships: memberships,
    activeRanchId: active,
  );

/// Animal ficticio activo (o en [inventory]) con [version].
AnimalRecord transferAnimal(
  String id,
  String folio, {
  int version = 3,
  String inventory = 'ACTIVE',
}) => AnimalRecord.tryParse(
  animalJson(
    id: id,
    folio: folio,
    extra: {'version': version, 'estado_inventario': inventory},
  ),
)!;

/// Transferencia ficticia de [animalIds] entre los ranchos de prueba.
TransferRecord transferRecord({
  String id = transferIdOne,
  int version = 1,
  TransferStatus status = TransferStatus.draft,
  List<String> animalIds = const [animalIdOne, animalIdTwo],
  String origin = originRanchId,
  String destination = destinationRanchId,
  List<TransferAlert>? alerts = const [],
  bool alertsUnreadable = false,
  List<TransferAnimalVersion>? proposedVersions,
  DateTime? expiresAt,
  Map<String, String> labels = const {},
  CalendarDate? deliveryDate = const CalendarDate(2026, 11, 20),
}) => TransferRecord(
  id: id,
  version: version,
  kind: 'TRANSFER',
  animalIds: animalIds,
  originRanchId: origin,
  destinationRanchId: destination,
  deliveryDate: deliveryDate,
  status: status,
  destinationFolios: const [],
  expiresAt: expiresAt,
  reason: transferReason,
  proposedVersions:
      proposedVersions ??
      [
        for (final animal in animalIds)
          TransferAnimalVersion(animalId: animal, version: 3),
      ],
  alerts: alerts,
  alertsUnreadable: alertsUnreadable,
  animalLabels: labels,
);

const TransferAlert withdrawalAlert = TransferAlert(
  id: alertIdOne,
  version: 1,
  message: 'Retiro sanitario de carne vigente hasta el 25 de noviembre.',
  animalId: animalIdOne,
);

typedef SendCall = ({
  String ranchId,
  TransferWrite write,
  String operationId,
  String? supersedes,
});

/// Servicio de transferencias simulado, con registro idempotente por
/// `operation_id` (ADR-005).
class FakeTransferService implements TransferService {
  final Map<(String, TransferDirection), List<TransferRecord>> lists = {};
  final Map<(String, String), TransferRecord> details = {};

  final List<SendCall> sendCalls = [];
  final List<TransferWriteResult> sendResults = [];
  final List<String> lookupCalls = [];
  final List<ReceiptLookupResult> lookupResults = [];

  /// Llamadas en orden: `send` o `lookup`.
  final List<String> order = [];

  /// Operaciones que el «servidor» aplicó, con su transferencia.
  final Map<String, String> applied = {};

  /// El siguiente envío se aplica, pero la respuesta no llega.
  bool loseNextResponse = false;
  Completer<TransferWriteResult>? pendingSend;

  @override
  Future<TransferListResult> listTransfers({
    required String ranchId,
    required TransferDirection direction,
    int page = 1,
  }) async => TransferListLoaded(
    transfers: lists[(ranchId, direction)] ?? const [],
    hasNext: false,
  );

  @override
  Future<TransferDetailResult> fetchTransfer({
    required String ranchId,
    required String transferId,
  }) async {
    final record = details[(ranchId, transferId)];
    return record == null
        ? const TransferDetailFailed(
            message: UserMessage(
              title: 'No se encontró la información solicitada.',
              action: 'Revisa que estés en el rancho correcto.',
            ),
          )
        : TransferDetailLoaded(record);
  }

  @override
  Future<TransferWriteResult> send(
    String ranchId,
    TransferWrite write, {
    required String operationId,
    String? supersedesOperationId,
  }) {
    sendCalls.add((
      ranchId: ranchId,
      write: write,
      operationId: operationId,
      supersedes: supersedesOperationId,
    ));
    order.add('send');
    final waiting = pendingSend;
    if (waiting != null) {
      pendingSend = null;
      return waiting.future;
    }
    if (sendResults.isNotEmpty) return Future.value(sendResults.removeAt(0));
    final resource = write.transferId ?? transferIdTwo;
    applied[operationId] = resource;
    if (loseNextResponse) {
      loseNextResponse = false;
      return Future.value(
        const TransferWriteFailed(
          message: UserMessage(
            title: 'El servidor de OviApp tardó demasiado en responder.',
            action: 'Intenta de nuevo en unos minutos.',
          ),
          kind: TransferFailureKind.outcomeUnknown,
        ),
      );
    }
    return Future.value(TransferWriteDone(transferId: resource));
  }

  @override
  Future<ReceiptLookupResult> lookupOperation(String operationId) async {
    lookupCalls.add(operationId);
    order.add('lookup');
    if (lookupResults.isNotEmpty) return lookupResults.removeAt(0);
    final resource = applied[operationId];
    return resource == null
        ? const ReceiptAbsent()
        : ReceiptFound(
            receipt: ApiReceipt(
              operationId: operationId,
              status: ApiReceiptStatus.confirmed,
              receivedAt: DateTime.utc(2026, 11, 20, 18),
              resourceId: resource,
              resourceVersion: 2,
            ),
          );
  }
}

/// Monta la aplicación con el servicio de transferencias de prueba y
/// desbloquea la sesión.
Future<MemoryPendingIntentStore> pumpTransferApp(
  WidgetTester tester, {
  required SessionController session,
  required FakeTransferService service,
  FakeAnimalService? animals,
  MemoryPendingIntentStore? store,
}) async {
  final intents = store ?? MemoryPendingIntentStore();
  await tester.pumpWidget(
    OviApp(
      requireSignIn: false,
      apiConfig: testConfig,
      httpClient: healthyClient(),
      sessionController: session,
      openLocalStore: neverOpensLocalStore,
      animalService: animals ?? FakeAnimalService(),
      transferService: service,
      pendingIntentStore: intents,
      sessionNavigation: testSessionNavigation(session),
    ),
  );
  await tester.pumpAndSettle();
  await unlockTestSession(tester);
  return intents;
}

/// Abre «Animales» → «Transferencias entre ranchos».
Future<void> openTransfers(WidgetTester tester) async {
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
  final entry = find.text('Transferencias entre ranchos');
  await scrollIntoView(tester, entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

/// Desplazable de la página visible: el de su lista, no el interno de un
/// campo de texto.
Finder pageScrollable() => find
    .descendant(
      of: find.byType(ListView).last,
      matching: find.byType(Scrollable),
    )
    .first;

/// Vuelve al inicio de la página para buscar hacia abajo.
Future<void> _toTop(WidgetTester tester) async {
  tester.state<ScrollableState>(pageScrollable()).position.jumpTo(0);
  await tester.pump();
}

/// Lleva [finder] a la vista en el desplazable visible y lo toca.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await _toTop(tester);
  await tester.scrollUntilVisible(finder, 200, scrollable: pageScrollable());
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Escribe [text] en el campo con etiqueta [label] del desplazable visible.
Future<void> enterVisible(
  WidgetTester tester,
  String label,
  String text,
) async {
  final field = find.widgetWithText(TextField, label);
  await _toTop(tester);
  await tester.scrollUntilVisible(field, 200, scrollable: pageScrollable());
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
  await tester.pump();
}
