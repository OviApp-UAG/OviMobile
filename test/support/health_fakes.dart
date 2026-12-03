// Datos sintéticos, dobles programables de HealthService, un «servidor»
// ficticio con registro idempotente por `operation_id` (ADR-005) y
// utilidades del formulario de captura de sanidad (MOB-025), exclusivos de
// las pruebas. Todos los datos son ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/health/health_capture_page.dart';
import 'package:ovimobile/features/health/health_grants.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_page.dart';
import 'package:ovimobile/features/health/health_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import 'animal_fakes.dart';
import 'fixtures.dart';
import 'pending_intent_fakes.dart';

export 'animal_fakes.dart'
    show animalIdOne, animalIdThree, animalIdTwo, scrollIntoView;

// ------------------------------------------------------------ identificadores

/// Productos sanitarios ficticios (UUID con forma válida).
const productIdVaccine = 'a1b2c3d4-0101-4a1b-8c2d-000000000101';
const productIdDewormer = 'a1b2c3d4-0102-4a1b-9c2d-000000000102';
const productIdVial = 'a1b2c3d4-0103-4a1b-ac2d-000000000103';

/// Otras personas ficticias del rancho.
const applicatorIdOne = 'b2c3d4e5-0201-4b2c-8d3e-000000000201';
const applicatorIdTwo = 'b2c3d4e5-0202-4b2c-9d3e-000000000202';

/// Operaciones ficticias (UUID versión 4).
const healthOperationOne = 'c3d4e5f6-0301-4c3d-8e4f-000000000301';
const healthOperationTwo = 'c3d4e5f6-0302-4c3d-9e4f-000000000302';
const healthOperationThree = 'c3d4e5f6-0303-4c3d-ae4f-000000000303';

/// Registro ficticio que devolvería el servidor al crear la aplicación.
const treatmentIdFixture = 'd4e5f607-0401-4d4e-8f50-000000000401';

/// Cuenta ficticia con identificador UUID, para cuando la cuenta propia
/// viaja como responsable.
const healthAccount = Account(
  id: 'e5f60718-0501-4e5f-8a61-000000000501',
  name: 'Persona Transcriptora Ficticia',
);

/// Otra cuenta ficticia, para el aislamiento por cuenta.
const otherHealthAccount = Account(
  id: 'e5f60718-0502-4e5f-9a61-000000000502',
  name: 'Otra Persona Ficticia',
);

/// Todos los UUID de las fichas de sanidad, para comprobar que no se ven.
const healthFixtureUuids = [
  productIdVaccine,
  productIdDewormer,
  productIdVial,
  applicatorIdOne,
  applicatorIdTwo,
  healthOperationOne,
  healthOperationTwo,
  healthOperationThree,
  treatmentIdFixture,
  animalIdOne,
  animalIdTwo,
  animalIdThree,
];

/// Folios ficticios de los animales A, B y C.
const folioA = 'OV-101';
const folioB = 'OV-102';
const folioC = 'OV-103';

// ------------------------------------------------------------------ catálogo

const vaccineProduct = HealthProductOption(
  id: productIdVaccine,
  version: 2,
  name: 'Vacuna Ficticia Clostridial',
  typeCode: 'VACCINE',
  unit: 'mL',
  route: 'Subcutánea',
);

const dewormerProduct = HealthProductOption(
  id: productIdDewormer,
  version: 1,
  name: 'Desparasitante Ficticio',
  typeCode: 'MEDICATION',
  unit: 'mL',
);

/// Producto ficticio cuya unidad no está en la lista inicial.
const vialProduct = HealthProductOption(
  id: productIdVial,
  version: 1,
  name: 'Suplemento Oral Ficticio',
  typeCode: 'OTHER',
  unit: 'frasco',
);

/// Etiqueta con la que el formulario ofrece [product].
String productLabel(HealthProductOption product) =>
    '${product.name} (${product.typeLabel})';

const applicatorOne = Applicator(
  userId: applicatorIdOne,
  label: 'Persona Aplicadora Ficticia',
);
const applicatorTwo = Applicator(
  userId: applicatorIdTwo,
  label: 'Persona Vaqueriza Ficticia',
);

const animalA = CaptureAnimal(id: animalIdOne, folio: folioA);
const animalB = CaptureAnimal(id: animalIdTwo, folio: folioB);
const animalC = CaptureAnimal(id: animalIdThree, folio: folioC);

/// Motivo ficticio válido de la aplicación (10 a 1,000 caracteres).
const applicationReason = 'Vacunación ficticia de prueba del grupo';

/// Motivo ficticio válido de una exclusión.
const exclusionReason = 'Animal ficticio con fiebre el día de la prueba';

/// Fecha fija «hoy» de las pruebas unitarias.
const healthToday = CalendarDate(2026, 11, 23);

/// Fecha de aplicación ficticia, anterior al reloj real de las pruebas de
/// widgets (que usan el reloj del teléfono).
const applicationDateText = '2026-11-20';

// ------------------------------------------------------------------ capturas

/// Captura individual válida con datos ficticios.
HealthCapture individualCapture({
  String ranchId = 'rancho-ficticio-1',
  CaptureAnimal animal = animalA,
  CalendarDate effectiveDate = const CalendarDate(2026, 11, 20),
  Applicator responsible = applicatorOne,
  HealthProductOption product = vaccineProduct,
  String quantity = '2,5',
  String unit = 'mL',
  String route = 'Subcutánea',
  String reason = applicationReason,
  CalendarDate? nextDate,
  int? withdrawalMeatDays,
  int? withdrawalMilkDays,
}) => HealthCapture.individual(
  ranchId: ranchId,
  animal: animal,
  effectiveDate: effectiveDate,
  responsible: responsible,
  transcriberName: healthAccount.name,
  product: product,
  quantity: DoseQuantity.tryParse(quantity)!,
  unit: unit,
  route: route,
  reason: reason,
  nextDate: nextDate,
  withdrawalMeatDays: withdrawalMeatDays,
  withdrawalMilkDays: withdrawalMilkDays,
);

/// Lote válido: A y C aplicados, B excluido con su motivo.
HealthCapture batchCapture({
  String ranchId = 'rancho-ficticio-1',
  List<CaptureAnimal> included = const [animalA, animalC],
  List<CaptureExclusion> excluded = const [
    CaptureExclusion(animal: animalB, reason: exclusionReason),
  ],
  CalendarDate effectiveDate = const CalendarDate(2026, 11, 20),
  Applicator responsible = applicatorOne,
  HealthProductOption product = vaccineProduct,
  String quantity = '2',
  String unit = 'mL',
  String route = 'Subcutánea',
  String reason = applicationReason,
  CalendarDate? nextDate,
  int? withdrawalMeatDays,
  int? withdrawalMilkDays,
}) => HealthCapture.batch(
  ranchId: ranchId,
  included: included,
  excluded: excluded,
  effectiveDate: effectiveDate,
  responsible: responsible,
  transcriberName: healthAccount.name,
  product: product,
  quantity: DoseQuantity.tryParse(quantity)!,
  unit: unit,
  route: route,
  reason: reason,
  nextDate: nextDate,
  withdrawalMeatDays: withdrawalMeatDays,
  withdrawalMilkDays: withdrawalMilkDays,
);

// --------------------------------------------------------------- resultados

/// Respuesta perdida o sin conexión: no se sabe si el servidor la registró.
const HealthCaptureFailed healthLostResponse = HealthCaptureFailed(
  message: UserMessage(
    title: 'No fue posible comunicarse con el servidor de OviApp.',
    action: 'Revisa la conexión e intenta de nuevo.',
  ),
  kind: HealthFailureKind.outcomeUnknown,
  supportReference: 'req-ficticia-sanidad',
);

/// `401`/`429`: el servidor no procesó la solicitud.
const HealthCaptureFailed healthNotProcessed = HealthCaptureFailed(
  message: UserMessage(
    title: 'Se hicieron demasiadas solicitudes en poco tiempo.',
    action: 'Espera un momento e intenta de nuevo.',
  ),
  kind: HealthFailureKind.notProcessed,
);

/// `403` al capturar.
const HealthCaptureFailed healthDenied = HealthCaptureFailed(
  message: healthDeniedMessage,
  kind: HealthFailureKind.knownRejection,
  supportReference: 'req-ficticia-403',
);

/// `409 STATE_CONFLICT` al capturar.
const HealthCaptureFailed healthStateConflict = HealthCaptureFailed(
  message: healthStateConflictMessage,
  kind: HealthFailureKind.knownRejection,
);

/// Mensaje ficticio de `409 IDEMPOTENCY_CONFLICT`.
const UserMessage idempotencyConflictMessage = UserMessage(
  title: 'El servidor ya tiene otra captura con este identificador.',
  action: 'Avisa a soporte.',
);

/// Acuse de [operationId] con el estado indicado.
ReceiptFound healthReceipt(
  String operationId, {
  ApiReceiptStatus status = ApiReceiptStatus.confirmed,
  String? resourceId = treatmentIdFixture,
  ReceiptError? error,
}) => ReceiptFound(
  receipt: ApiReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 23, 18),
    resourceId: resourceId,
    resourceVersion: resourceId == null ? null : 1,
  ),
  error: error,
);

// ------------------------------------------------------- servidor ficticio

/// Lo que el servidor ficticio aplicó de verdad para una operación.
typedef AppliedTreatment = ({
  String path,
  List<String> applied,
  List<String> excluded,
});

/// Servidor en memoria con registro idempotente por `operation_id`, como el
/// de ADR-005: el mismo identificador con el mismo cuerpo devuelve el mismo
/// resultado sin aplicar otra vez; con otro cuerpo, conflicto.
class FakeHealthServer {
  final Map<String, String> _fingerprints = {};

  /// Operaciones aplicadas, por identificador.
  final Map<String, AppliedTreatment> records = {};

  /// Veces que se APLICÓ de verdad cada operación.
  final Map<String, int> applyCount = {};

  /// Aplicaciones registradas por animal.
  final Map<String, int> treatmentsPerAnimal = {};

  /// Solicitudes que llegaron al servidor.
  int received = 0;

  /// La siguiente solicitud se pierde antes de llegar.
  bool dropNextRequest = false;

  /// La siguiente solicitud se aplica, pero su respuesta se pierde.
  bool loseNextResponse = false;

  HealthSubmitResult receive(String operationId, HealthCapture capture) {
    if (dropNextRequest) {
      dropNextRequest = false;
      return healthLostResponse;
    }
    received++;
    final fingerprint = jsonEncode({
      'path': capture.requestPath,
      'body': capture.toRequestBody(operationId),
    });
    final known = _fingerprints[operationId];
    final HealthSubmitResult result;
    if (known == null) {
      _fingerprints[operationId] = fingerprint;
      _apply(operationId, capture);
      result = const HealthCaptureAccepted(supportReference: 'req-servidor');
    } else if (known != fingerprint) {
      result = const HealthCaptureConflict(message: idempotencyConflictMessage);
    } else {
      // Repetición: el resultado conservado, sin aplicar otra vez.
      result = const HealthCaptureAccepted(supportReference: 'req-servidor');
    }
    if (loseNextResponse) {
      loseNextResponse = false;
      return healthLostResponse;
    }
    return result;
  }

  void _apply(String operationId, HealthCapture capture) {
    applyCount[operationId] = (applyCount[operationId] ?? 0) + 1;
    final applied = capture.kind == HealthCaptureKind.individual
        ? [capture.animal!.id]
        : [for (final animal in capture.included) animal.id];
    records[operationId] = (
      path: capture.requestPath,
      applied: applied,
      excluded: [for (final item in capture.excluded) item.animal.id],
    );
    for (final id in applied) {
      treatmentsPerAnimal[id] = (treatmentsPerAnimal[id] ?? 0) + 1;
    }
  }

  ReceiptLookupResult lookup(String operationId) =>
      records.containsKey(operationId)
      ? healthReceipt(operationId)
      : const ReceiptAbsent(supportReference: 'req-acuse-404');
}

// ------------------------------------------------------------ doble servicio

/// Llamada registrada a [FakeHealthService.submit].
typedef HealthSubmitCall = ({
  String operationId,
  HealthCapture capture,
  Map<String, Object?> body,
  String encodedBody,
});

/// Servicio falso: registra cada llamada y responde con lo programado; sin
/// respuestas programadas usa [server] o, en su defecto, acepta.
class FakeHealthService implements HealthService {
  FakeHealthService({this.server});

  final FakeHealthServer? server;

  HealthProductsResult productsResult = const HealthProductsLoaded(
    products: [vaccineProduct, dewormerProduct, vialProduct],
    hasMore: false,
  );
  final List<String?> productQueries = [];

  HealthTreatmentsResult treatmentsResult = const HealthTreatmentsLoaded([]);
  final List<({String ranchId, String animalId})> treatmentCalls = [];

  ApplicatorsResult applicatorsResult = const ApplicatorsLoaded(
    people: [applicatorOne, applicatorTwo],
  );
  final List<({String ranchId, String accountId})> applicatorCalls = [];

  final List<HealthSubmitCall> submitCalls = [];
  final List<HealthSubmitResult> submitResults = [];

  /// Si no es `null`, el siguiente envío espera a que se complete.
  Completer<HealthSubmitResult>? pendingSubmit;

  /// Se llama al recibir cada envío, antes de responder.
  void Function(String operationId)? onSubmit;

  final List<String> lookupCalls = [];
  final List<ReceiptLookupResult> lookupResults = [];

  /// Si no es `null`, la siguiente consulta del acuse espera a que se
  /// complete.
  Completer<ReceiptLookupResult>? pendingLookup;

  /// Llamadas en orden: `submit` o `lookup`.
  final List<String> order = [];

  @override
  Future<HealthTreatmentsResult> listTreatments({
    required String ranchId,
    required String animalId,
  }) async {
    treatmentCalls.add((ranchId: ranchId, animalId: animalId));
    return treatmentsResult;
  }

  @override
  Future<HealthProductsResult> listProducts({String? name}) async {
    productQueries.add(name);
    return productsResult;
  }

  @override
  Future<ApplicatorsResult> loadApplicators({
    required String ranchId,
    required String accountId,
  }) async {
    applicatorCalls.add((ranchId: ranchId, accountId: accountId));
    return applicatorsResult;
  }

  @override
  Future<HealthSubmitResult> submit({
    required String operationId,
    required HealthCapture capture,
  }) {
    final body = capture.toRequestBody(operationId);
    submitCalls.add((
      operationId: operationId,
      capture: capture,
      body: body,
      encodedBody: jsonEncode(body),
    ));
    order.add('submit');
    onSubmit?.call(operationId);
    final waiting = pendingSubmit;
    if (waiting != null) {
      pendingSubmit = null;
      return waiting.future;
    }
    if (submitResults.isNotEmpty) {
      return Future.value(submitResults.removeAt(0));
    }
    final central = server;
    if (central != null) {
      return Future.value(central.receive(operationId, capture));
    }
    return Future.value(const HealthCaptureAccepted());
  }

  @override
  Future<ReceiptLookupResult> lookupCapture(String operationId) async {
    lookupCalls.add(operationId);
    order.add('lookup');
    final waiting = pendingLookup;
    if (waiting != null) {
      pendingLookup = null;
      return waiting.future;
    }
    if (lookupResults.isNotEmpty) return lookupResults.removeAt(0);
    return server?.lookup(operationId) ??
        const ReceiptAbsent(supportReference: 'req-acuse-404');
  }
}

// ------------------------------------------------------------------ montaje

/// Permisos de un trabajador que captura sanidad y consulta animales.
const workerHealthPermissions = {'animals.view', healthCapturePermission};

/// Permisos de quien además puede validar clínicamente (retiro).
const clinicalHealthPermissions = {
  'animals.view',
  healthCapturePermission,
  healthValidateClinicalPermission,
};

/// Sesión con un rancho activo y el perfil y permisos indicados.
SessionController healthSession({
  String profile = 'WORKER',
  Set<String> permissions = workerHealthPermissions,
  Account account = healthAccount,
  Ranch ranch = ranchOne,
}) => SessionController()
  ..establish(
    account: account,
    memberships: [
      membership(ranch, profile: profile, permissions: permissions),
    ],
  );

/// Inventario ficticio con los animales A, B y C en [ranchId].
FakeAnimalService healthAnimals({String ranchId = 'rancho-ficticio-1'}) =>
    FakeAnimalService()
      ..animals[ranchId] = [
        animalRecord(id: animalIdOne, folio: folioA),
        animalRecord(id: animalIdTwo, folio: folioB),
        animalRecord(id: animalIdThree, folio: folioC),
      ];

/// Monta la aplicación con el servicio de sanidad de prueba, como
/// `pumpOviApp`, y desbloquea la sesión.
Future<void> pumpHealthApp(
  WidgetTester tester, {
  required SessionController session,
  required HealthService healthService,
  AnimalService? animalService,
}) async {
  await tester.pumpWidget(
    OviApp(
      requireSignIn: false,
      apiConfig: testConfig,
      httpClient: healthyClient(),
      sessionController: session,
      openLocalStore: neverOpensLocalStore,
      animalService: animalService ?? healthAnimals(),
      healthService: healthService,
      pendingIntentStore: MemoryPendingIntentStore(),
      sessionNavigation: testSessionNavigation(session),
    ),
  );
  await tester.pumpAndSettle();
  final state = session.state;
  if (state is ActiveSession && state.memberships.isNotEmpty) {
    await unlockTestSession(tester);
  }
}

/// Abre «Animales» y, desde ahí, «Sanidad».
Future<void> openHealthPage(WidgetTester tester) async {
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
  final entry = find.text(healthEntryLabel);
  await scrollIntoView(tester, entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(find.byType(HealthPage), findsOneWidget);
}

/// Abre la captura de [kind] desde «Sanidad».
Future<void> openCaptureFromHealth(
  WidgetTester tester,
  HealthCaptureKind kind,
) async {
  final button = find.text(
    kind == HealthCaptureKind.batch
        ? 'Aplicación por lote'
        : 'Aplicación individual',
  );
  await scrollIntoView(tester, button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byType(HealthCapturePage), findsOneWidget);
}

/// Abre «Animales» → «Registrar sanidad» → la captura de [kind].
Future<void> openHealthCapture(
  WidgetTester tester,
  HealthCaptureKind kind,
) async {
  await openHealthPage(tester);
  await openCaptureFromHealth(tester, kind);
}

// ------------------------------------------------------------- formulario

/// Desplazable del formulario o de la revisión.
Finder healthFormScrollable() => find
    .descendant(
      of: find.byType(HealthCapturePage),
      matching: find.byType(Scrollable),
    )
    .first;

/// Lleva [finder] a la vista dentro del formulario de captura.
Future<void> scrollHealthForm(WidgetTester tester, Finder finder) async {
  // Se mueve la posición en lugar de arrastrar: un arrastre que cae sobre un
  // campo de varias líneas lo desplaza a él y no al formulario.
  final position = tester
      .state<ScrollableState>(healthFormScrollable())
      .position;
  position.jumpTo(0);
  await tester.pump();
  while (finder.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent) {
    position.jumpTo(
      (position.pixels + 150).clamp(0, position.maxScrollExtent).toDouble(),
    );
    await tester.pump();
  }
  await tester.ensureVisible(finder);
  await tester.pump();
}

/// Escribe [text] en el campo con etiqueta [label].
Future<void> enterHealthField(
  WidgetTester tester,
  String label,
  String text,
) async {
  final field = find.widgetWithText(TextField, label);
  await scrollHealthForm(tester, field);
  await tester.enterText(field, text);
  await tester.pump();
}

/// Texto actual del campo con etiqueta [label].
String healthFieldText(WidgetTester tester, String label) => tester
    .widget<TextField>(find.widgetWithText(TextField, label))
    .controller!
    .text;

/// Elige [option] en la lista con etiqueta [label].
Future<void> chooseHealthOption(
  WidgetTester tester,
  String label,
  String option,
) async {
  final field = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField),
  );
  await scrollHealthForm(tester, field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

/// Chip «Se aplicó» o «Excluir» del folio [folio].
Finder memberChip(String folio, {required bool applied}) {
  final label = applied
      ? 'Se aplicó al folio $folio'
      : 'Excluir al folio $folio';
  return find.ancestor(
    of: find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label,
    ),
    matching: find.byType(ChoiceChip),
  );
}

/// Marca a [folio] como aplicado o excluido.
Future<void> markMember(
  WidgetTester tester,
  String folio, {
  required bool applied,
}) async {
  final chip = memberChip(folio, applied: applied);
  await scrollHealthForm(tester, chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// Indica si el chip está marcado.
bool chipSelected(WidgetTester tester, Finder chip) =>
    tester.widget<ChoiceChip>(chip).selected;

/// Etiqueta del responsable propio en la lista.
String selfApplicatorLabel(Account account) => 'Yo: ${account.name}';

/// Llena los datos de la aplicación (no los animales ni el retiro).
Future<void> fillHealthData(
  WidgetTester tester, {
  String date = applicationDateText,
  HealthProductOption product = vaccineProduct,
  String quantity = '2,5',
  String unit = 'mL',
  String route = 'Subcutánea',
  String reason = applicationReason,
  String responsible = 'Persona Aplicadora Ficticia',
  String? nextDate,
}) async {
  await enterHealthField(tester, 'Fecha de la aplicación (AAAA-MM-DD)', date);
  await chooseHealthOption(tester, 'Producto aplicado', productLabel(product));
  await enterHealthField(tester, 'Cantidad aplicada', quantity);
  await chooseHealthOption(tester, 'Unidad de la cantidad', unit);
  await enterHealthField(tester, 'Vía de aplicación', route);
  await enterHealthField(tester, 'Motivo de la aplicación', reason);
  await chooseHealthOption(tester, '¿Quién aplicó el producto?', responsible);
  if (nextDate != null) {
    await enterHealthField(tester, 'Próxima aplicación (opcional)', nextDate);
  }
}

/// Busca y elige el animal de una aplicación individual.
Future<void> chooseIndividualAnimal(WidgetTester tester, String folio) async {
  await enterHealthField(tester, 'Folio del animal', folio);
  final search = find.text('Buscar animal');
  await scrollHealthForm(tester, search);
  await tester.tap(search);
  await tester.pumpAndSettle();
}

Finder _filledButton(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is FilledButton),
);

/// Botón «Revisar antes de confirmar».
Finder reviewButton() => _filledButton(reviewCaptureLabel);

/// Botón «Confirmar y enviar».
Finder confirmButton() => _filledButton(confirmCaptureLabel);

/// Pasa a «Revisa antes de confirmar».
Future<void> tapReview(WidgetTester tester) async {
  await scrollHealthForm(tester, reviewButton());
  await tester.tap(reviewButton());
  await tester.pumpAndSettle();
}

/// Confirma y envía desde la revisión.
Future<void> tapConfirm(WidgetTester tester) async {
  await scrollHealthForm(tester, confirmButton());
  await tester.tap(confirmButton());
  await tester.pumpAndSettle();
}

/// Comprueba que ningún identificador interno de las fichas se ve.
void expectNoHealthUuidVisible() {
  for (final id in healthFixtureUuids) {
    expect(find.textContaining(id), findsNothing, reason: id);
  }
  expect(find.textContaining(healthAccount.id), findsNothing);
  expectNoFixtureUuidVisible();
}
