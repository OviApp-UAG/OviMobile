// Datos sintéticos y dobles programables de «Pendientes del rancho»
// (MOB-018), exclusivos de las pruebas. Todos los datos son ficticios.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/features/evidence/image_processor.dart';
import 'package:ovimobile/features/pending_reviews/attach_evidence_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import 'fixtures.dart';
import 'pending_intent_fakes.dart';

/// Identificadores UUID v4 ficticios. Ninguno debe aparecer en pantalla.
const reviewIdOne = '6f708192-0001-4f60-8b72-000000000101';
const reviewIdTwo = '6f708192-0002-4f60-9b72-000000000102';
const firstBirthId = '708192a3-0001-4071-8c83-000000000201';
const admittedBirthId = '708192a3-0002-4071-9c83-000000000202';
const captureActorId = '8192a3b4-0001-4182-8d94-000000000301';
const firstActorId = '8192a3b4-0002-4182-9d94-000000000302';
const captureOperationId = '92a3b4c5-0001-4293-8ea5-000000000401';
const operationIdOne = 'a3b4c5d6-0001-43a4-8fb6-000000000501';
const operationIdTwo = 'a3b4c5d6-0002-43a4-9fb6-000000000502';
const fileIdOne = 'b4c5d6e7-0001-44b5-80c7-000000000601';
const fileIdTwo = 'b4c5d6e7-0002-44b5-90c7-000000000602';

/// Todos los UUID de estas pruebas, para comprobar que no se ven.
const pendingFixtureUuids = [
  reviewIdOne,
  reviewIdTwo,
  firstBirthId,
  admittedBirthId,
  captureActorId,
  firstActorId,
  captureOperationId,
  operationIdOne,
  operationIdTwo,
  fileIdOne,
  fileIdTwo,
];

/// Motivo válido (10 a 1,000 caracteres).
const validReason = 'Motivo ficticio suficientemente largo para la prueba.';

/// Cría declarada en un envío, con la forma de API-027.
Map<String, Object?> offspringJson({
  String? folio = 'CR-001',
  String sex = 'FEMALE',
  String condition = 'LIVE',
  Object? weight = '3.20',
}) => {
  'client_ref': null,
  'folio': folio,
  'sexo': sex,
  'condicion_nacimiento': condition,
  'raza_codigo': 'PRUEBA_PELIBUEY',
  'color_codigo': 'PRUEBA_BLANCO',
  'peso_nacimiento_kg': weight,
};

/// Revisión de posible duplicado con la forma de API-027 (OviAPI #57).
///
/// Por omisión está abierta: primer envío `BIRTH` con dos crías guardadas y
/// una captura en revisión con otras dos crías declaradas.
Map<String, Object?> duplicateReviewJson({
  String id = reviewIdOne,
  int version = 1,
  String status = 'UNDER_REVIEW',
  String basis = 'PREGNANCY',
  String captureDate = '2026-11-17',
  String? captureInstant = '2026-11-17T12:30:00Z',
  String createdAt = '2026-11-18T15:00:00Z',
  String captureActor = captureActorId,
  List<Map<String, Object?>>? captureOffspring,
  String captureStatus = 'UNDER_REVIEW',
  String reviewReason = 'POSSIBLE_DUPLICATE',
  bool institutional = false,
  String receiptStatus = 'UNDER_REVIEW',
  String? admittedBirth,
  String firstKind = 'BIRTH',
  String firstId = firstBirthId,
  int firstVersion = 3,
  String firstDate = '2026-11-17',
  String firstCreatedAt = '2026-11-17T20:00:00Z',
  List<Map<String, Object?>>? firstOffspring,
  Map<String, Object?>? resolution,
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'version': version,
  'created_at': createdAt,
  'updated_at': createdAt,
  'ranch_id': '00000000-0000-4000-8000-000000000001',
  'madre_id': '00000000-0000-4000-8000-00000000000a',
  'status': status,
  'coincidencia': basis,
  'captura': {
    'receipt': {
      'operation_id': captureOperationId,
      'status': receiptStatus,
      'received_at': createdAt,
      'resource_id': admittedBirth ?? id,
      'resource_version': version,
    },
    'status': captureStatus,
    'motivo_revision': reviewReason,
    'revision_institucional': institutional,
    'actor_id': captureActor,
    'fecha_efectiva': captureDate,
    'instante_efectivo': captureInstant,
    'gestacion_id': null,
    'responsable_id': captureActor,
    'evidence_ids': <String>[],
    'parto_id': admittedBirth,
    'crias':
        captureOffspring ??
        [
          offspringJson(folio: 'CR-101'),
          offspringJson(folio: 'CR-102', sex: 'MALE'),
        ],
  },
  'primer_envio': {
    'tipo': firstKind,
    'id': firstId,
    'version': firstVersion,
    'created_at': firstCreatedAt,
    'updated_at': firstCreatedAt,
    'status': 'CONFIRMED',
    'actor_id': firstActorId,
    'fecha_efectiva': firstDate,
    'instante_efectivo': null,
    'gestacion_id': null,
    'responsable_id': firstActorId,
    'evidence_ids': <String>[],
    'crias':
        firstOffspring ??
        [
          offspringJson(folio: 'CR-001'),
          offspringJson(folio: 'CR-002', sex: 'MALE'),
        ],
  },
  'resolucion': resolution,
  ...extra,
};

/// Bloque `resolucion` de una revisión resuelta.
Map<String, Object?> resolutionJson({
  String decision = 'LINK_DUPLICATE',
  String reason = validReason,
  String resolvedAt = '2026-11-19T16:00:00Z',
}) => {
  'decision': decision,
  'motivo': reason,
  'resolved_by': firstActorId,
  'resolved_at': resolvedAt,
  'first_resource_version': 3,
};

/// Revisión resuelta como duplicado enlazado.
Map<String, Object?> linkedReviewJson({String id = reviewIdOne}) =>
    duplicateReviewJson(
      id: id,
      version: 2,
      status: 'LINKED_DUPLICATE',
      captureStatus: 'REJECTED',
      receiptStatus: 'REJECTED',
      resolution: resolutionJson(),
    );

/// Revisión resuelta como parto distinto, ya admitido. Con
/// [evidencePending], al parto admitido le falta la fotografía.
Map<String, Object?> admittedReviewJson({
  String id = reviewIdOne,
  bool evidencePending = true,
}) => duplicateReviewJson(
  id: id,
  version: 2,
  status: 'ADMITTED_DISTINCT',
  captureStatus: 'CONFIRMED',
  receiptStatus: evidencePending ? 'EVIDENCE_PENDING' : 'CONFIRMED',
  admittedBirth: admittedBirthId,
  resolution: resolutionJson(decision: 'ADMIT_DISTINCT'),
);

DuplicateReview duplicateReview([Map<String, Object?>? json]) =>
    DuplicateReview.tryParse(json ?? duplicateReviewJson())!;

/// Paginación de ADR-003 coherente para [total] elementos.
AnimalPagination pendingPagination({
  required int total,
  int page = 1,
  int pageSize = pendingPageSize,
}) {
  final pages = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  return AnimalPagination(
    page: page,
    pageSize: pageSize,
    totalItems: total,
    totalPages: pages,
    hasNext: page < pages,
    hasPrevious: page > 1,
  );
}

/// PNG válido de 24×12 píxeles.
final Uint8List testPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABgAAAAMCAYAAAB4MH11AAAAAXNSR0IArs4c6QAAAARnQU1B'
  'AACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAABASURBVDhPlcgxDcBAEASx40/6A2BH'
  'llK48b2790eU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7VgUfZSFPd+V8F2hAAAA'
  'AElFTkSuQmCC',
);

/// Fotografía ya procesada, lista para enviar.
ProcessedEvidenceImage testImage() => ProcessedEvidenceImage.png(testPngBytes);

/// Otra fotografía procesada, con una huella distinta de [testImage].
ProcessedEvidenceImage otherTestImage() =>
    ProcessedEvidenceImage.png(Uint8List.fromList([...testPngBytes, 0]));

/// Origen de fotografías que entrega [bytes] (o `null`, como si la persona
/// cancelara).
final class FakeEvidenceSource implements EvidenceSource {
  FakeEvidenceSource([Uint8List? bytes]) : bytes = bytes ?? testPngBytes;

  Uint8List? bytes;
  final List<EvidenceScope> scopes = [];

  @override
  Future<Uint8List?> select(EvidenceScope scope) async {
    scopes.add(scope);
    return bytes;
  }
}

/// Procesador que no transforma: entrega los bytes recibidos como PNG, o
/// lanza [problem].
final class FakeImageProcessor implements EvidenceImageProcessor {
  FakeImageProcessor({this.problem});

  EvidenceProblem? problem;

  @override
  Future<ProcessedEvidenceImage> process(Uint8List source) async {
    final failure = problem;
    if (failure != null) throw failure;
    return ProcessedEvidenceImage.png(source);
  }
}

typedef RecordsCall = ({String ranchId, RecordQuality quality, int page});
typedef DuplicatesCall = ({
  String ranchId,
  DuplicateReviewStatus status,
  int page,
});
typedef SendCall = ({ReviewWrite write, ProcessedEvidenceImage? image});

/// Doble programable de [PendingReviewService].
///
/// Las listas responden con lo que haya en [records] y [duplicates]; cada
/// envío toma el siguiente resultado de [sendResults] (o espera a
/// [sendGate], si existe) y cada consulta de acuse, el siguiente de
/// [lookupResults].
class FakePendingReviewService implements PendingReviewService {
  /// Fichas por calidad. Todas caben en una página salvo que se use
  /// [recordsPages].
  final Map<RecordQuality, List<AnimalRecord>> records = {};

  /// Respuesta fija por calidad; tiene prioridad sobre [records].
  final Map<RecordQuality, PendingRecordsResult> recordsResults = {};

  /// Páginas por calidad (la página 1 es el índice 0), con su total.
  final Map<RecordQuality, ({List<List<AnimalRecord>> pages, int total})>
  recordsPages = {};

  List<DuplicateReview> duplicates = [];

  /// Respuesta fija de la lista de duplicados; tiene prioridad.
  DuplicateReviewsResult? duplicatesResult;

  RanchAffiliationResult affiliation = const RanchAffiliationLoaded(
    statusCode: null,
  );

  /// Fichas que entrega `refreshRecord`, por identificador.
  final Map<String, AnimalRecord> refreshed = {};

  final List<ReviewWriteResult> sendResults = [];
  final List<ReceiptLookupResult> lookupResults = [];

  /// Si no es `null`, cada envío espera a que se complete.
  Completer<void>? sendGate;

  /// Si no es `null`, cada consulta de acuse espera a que se complete.
  Completer<void>? lookupGate;

  final List<RecordsCall> recordsCalls = [];
  final List<DuplicatesCall> duplicatesCalls = [];
  final List<SendCall> sendCalls = [];
  final List<String> lookupCalls = [];
  final List<String> refreshCalls = [];
  int affiliationCalls = 0;

  @override
  Future<PendingRecordsResult> listRecords({
    required String ranchId,
    required RecordQuality quality,
    int page = 1,
  }) async {
    recordsCalls.add((ranchId: ranchId, quality: quality, page: page));
    final fixed = recordsResults[quality];
    if (fixed != null) return fixed;
    final paged = recordsPages[quality];
    if (paged != null) {
      return PendingRecordsLoaded(
        records: paged.pages[page - 1],
        pagination: pendingPagination(total: paged.total, page: page),
      );
    }
    final items = records[quality] ?? const <AnimalRecord>[];
    return PendingRecordsLoaded(
      records: items,
      pagination: pendingPagination(total: items.length),
    );
  }

  @override
  Future<AnimalRecord?> refreshRecord({
    required String ranchId,
    required String animalId,
  }) async {
    refreshCalls.add(animalId);
    return refreshed[animalId];
  }

  @override
  Future<DuplicateReviewsResult> listDuplicateReviews({
    required String ranchId,
    required DuplicateReviewStatus status,
    int page = 1,
  }) async {
    duplicatesCalls.add((ranchId: ranchId, status: status, page: page));
    return duplicatesResult ??
        DuplicateReviewsLoaded(
          reviews: duplicates,
          pagination: pendingPagination(total: duplicates.length),
        );
  }

  @override
  Future<RanchAffiliationResult> loadAffiliation({
    required String ranchId,
  }) async {
    affiliationCalls++;
    return affiliation;
  }

  @override
  Future<ReviewWriteResult> send(
    ReviewWrite write, {
    ProcessedEvidenceImage? image,
  }) async {
    sendCalls.add((write: write, image: image));
    await sendGate?.future;
    if (sendResults.isEmpty) {
      throw StateError('La prueba no programó un resultado de envío.');
    }
    return sendResults.removeAt(0);
  }

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) async {
    lookupCalls.add(operationId);
    await lookupGate?.future;
    if (lookupResults.isEmpty) {
      throw StateError('La prueba no programó un resultado de consulta.');
    }
    return lookupResults.removeAt(0);
  }
}

/// Respuesta perdida: no se sabe si el servidor aplicó la escritura.
const ReviewWriteFailed lostReviewResponse = ReviewWriteFailed(
  kind: ReviewFailureKind.outcomeUnknown,
  message: UserMessage(
    title: 'No fue posible comunicarse con el servidor de OviApp.',
    action: 'Revisa que el teléfono tenga conexión a internet.',
  ),
);

/// Acuse encontrado para [operationId] con [status].
ReceiptFound reviewReceipt(
  String operationId, {
  ApiReceiptStatus status = ApiReceiptStatus.confirmed,
  String? resourceId = reviewIdOne,
  ReceiptError? error,
}) => ReceiptFound(
  receipt: ApiReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 19, 16),
    resourceId: resourceId,
    resourceVersion: 2,
  ),
  error: error,
);

/// La consulta del acuse no pudo completarse.
const ReceiptLookupFailed reviewLookupUnavailable = ReceiptLookupFailed(
  problem: ReceiptLookupProblem.unavailable,
  message: UserMessage(
    title: 'No fue posible comunicarse con el servidor de OviApp.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
);

/// Resolución de prueba sobre [reviewIdOne] en [ranchOne].
DuplicateResolution testResolution({
  String operationId = operationIdOne,
  String reviewId = reviewIdOne,
  String? ranchId,
  DuplicateDecision decision = DuplicateDecision.linkDuplicate,
}) => DuplicateResolution(
  operationId: operationId,
  ranchId: ranchId ?? ranchOne.id,
  label: 'la captura del parto del 17/11/2026',
  reviewId: reviewId,
  baseVersion: 1,
  firstResourceVersion: 3,
  decision: decision,
  reason: validReason,
);

/// Carga de prueba de [image] a la ficha [resourceId] en [ranchOne].
EvidenceUpload testUpload({
  String operationId = operationIdTwo,
  String fileId = fileIdOne,
  String resourceId = firstBirthId,
  EvidencePurpose purpose = EvidencePurpose.animal,
  String? ranchId,
  ProcessedEvidenceImage? image,
}) => EvidenceUpload(
  operationId: operationId,
  ranchId: ranchId ?? ranchOne.id,
  label: 'la ficha del folio OV-001',
  fileId: fileId,
  resourceId: resourceId,
  purpose: purpose,
  sha256: (image ?? testImage()).hash,
);

/// Sesión con [ranchOne] activo y las concesiones indicadas. Por omisión,
/// un dueño que consulta fichas, adjunta fotografías y revisa duplicados.
SessionController pendingSession({
  String profile = 'OWNER',
  Set<String> permissions = const {
    'animals.view',
    'animals.create',
    'reproduction.capture',
    'corrections.review',
  },
  Account account = fakeAccount,
  Ranch ranch = ranchOne,
}) => SessionController()
  ..establish(
    account: account,
    memberships: [
      membership(ranch, profile: profile, permissions: permissions),
    ],
  );

/// Monta la aplicación completa con el servicio de pendientes de prueba y
/// desbloquea la sesión. No usa `pumpOviApp` para no cambiar su firma.
Future<void> pumpPendingApp(
  WidgetTester tester, {
  required SessionController session,
  required PendingReviewService? service,
  EvidenceSource? evidenceSource,
  AnimalService? animalService,
  PendingIntentStore? pendingIntentStore,
}) async {
  await tester.pumpWidget(
    OviApp(
      requireSignIn: false,
      apiConfig: testConfig,
      httpClient: healthyClient(),
      sessionController: session,
      openLocalStore: neverOpensLocalStore,
      animalService: animalService,
      pendingReviewService: service,
      evidenceSource: evidenceSource,
      pendingIntentStore: pendingIntentStore ?? MemoryPendingIntentStore(),
      sessionNavigation: testSessionNavigation(session),
    ),
  );
  await tester.pumpAndSettle();
  await unlockTestSession(tester);
}

/// Comprueba que ningún identificador interno de estas pruebas está a la
/// vista.
void expectNoPendingUuidVisible() {
  for (final uuid in pendingFixtureUuids) {
    expect(find.textContaining(uuid), findsNothing, reason: uuid);
  }
}

/// Lleva [finder] a la vista en la página que está encima. Las listas son
/// perezosas: lo que no está cerca de la vista no existe en el árbol.
Future<void> showInTopPage(WidgetTester tester, Finder finder) async {
  final scrollable = find
      .descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(finder, 150, scrollable: scrollable);
  await tester.pump();
}

/// Lleva [finder] a la vista en la página de encima y lo toca.
Future<void> tapInTopPage(WidgetTester tester, Finder finder) async {
  await showInTopPage(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Abre «Pendientes del rancho» desde «Cuenta y rancho» en la aplicación
/// montada con [pumpPendingApp].
Future<void> openPendingReviews(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho').last);
  await tester.pumpAndSettle();
  await tapInTopPage(tester, find.text(pendingReviewsTitle));
}

/// Toca el botón con el texto [label] ejecutando su acción fuera del reloj
/// de prueba: decodificar la vista previa de una imagen ocurre en el motor
/// y no avanza con `pump`.
Future<void> tapOutsideFakeClock(WidgetTester tester, String label) async {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  await showInTopPage(tester, button);
  final callback = tester.widget<ButtonStyleButton>(button).onPressed!;
  await tester.runAsync(() => (callback as Future<void> Function())());
  await tester.pumpAndSettle();
}

/// Elige la fotografía en «Adjuntar fotografía».
Future<void> choosePhoto(WidgetTester tester) =>
    tapOutsideFakeClock(tester, choosePhotoAction);
