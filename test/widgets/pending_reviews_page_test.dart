// «Pendientes del rancho» (MOB-018): entrada desde «Cuenta y rancho» y la
// lista que distingue fichas provisionales, fotografía pendiente y posibles
// duplicados de parto. Todos los datos son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart' show buildOviTheme, oviLocale;
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_record_page.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/features/evidence/image_processor.dart';
import 'package:ovimobile/features/pending_reviews/duplicate_review_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_operations.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';
import 'package:ovimobile/features/pending_reviews/pending_reviews_page.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import '../support/pending_review_fakes.dart';

/// Todas las concesiones que usa «Pendientes del rancho».
const Set<String> allPendingPermissions = {
  'animals.view',
  'animals.create',
  'reproduction.capture',
  'corrections.review',
};

/// Superficie alta: todo el contenido de una página cabe sin desplazar, así
/// un conteo «aparece una vez» abarca la página completa.
void useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// Envuelve [home] como lo hace la aplicación: español de México y el tema
/// de OviApp.
Widget pendingHarness(Widget home) => MaterialApp(
  locale: oviLocale,
  supportedLocales: const [oviLocale],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: buildOviTheme(),
  home: home,
);

/// Vínculo con [ranch] y las concesiones indicadas.
RanchMembership pendingMembership({
  String profile = 'OWNER',
  Set<String> permissions = allPendingPermissions,
  Ranch ranch = ranchOne,
}) => membership(ranch, profile: profile, permissions: permissions);

/// Monta solo «Pendientes del rancho». Devuelve el registro de escrituras,
/// que vive en memoria.
Future<PendingReviewOperations> pumpPendingList(
  WidgetTester tester, {
  required PendingReviewService service,
  String profile = 'OWNER',
  Set<String> permissions = allPendingPermissions,
  Ranch ranch = ranchOne,
  Account account = fakeAccount,
  EvidenceSource? evidenceSource,
  EvidenceImageProcessor? processor,
  AnimalService? animalService,
  PendingReviewOperations? operations,
  bool settle = true,
}) async {
  final ops = operations ?? PendingReviewOperations();
  await tester.pumpWidget(
    pendingHarness(
      PendingReviewsPage(
        account: account,
        membership: pendingMembership(
          profile: profile,
          permissions: permissions,
          ranch: ranch,
        ),
        service: service,
        operations: ops,
        evidenceSource: evidenceSource,
        imageProcessor: processor ?? FakeImageProcessor(),
        animalService: animalService,
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return ops;
}

/// Ficha provisional de prueba.
AnimalRecord provisionalRecord({
  String id = animalIdOne,
  String folio = 'OV-001',
  List<Map<String, Object?>>? missing,
  List<String> evidence = const [evidenceIdFixture],
}) => animalRecord(
  id: id,
  folio: folio,
  quality: 'PROVISIONAL',
  missing: missing ?? [missingJson('peso_actual_kg')],
  evidence: evidence,
);

/// Ficha con la fotografía pendiente.
AnimalRecord awaitingPhotoRecord({
  String id = animalIdTwo,
  String folio = 'OV-002',
}) => animalRecord(
  id: id,
  folio: folio,
  quality: 'EVIDENCE_PENDING',
  evidence: const [],
);

/// Botón (de cualquier estilo) que contiene el texto [label].
Finder buttonWithText(Object label) => find.ancestor(
  of: label is RegExp ? find.textContaining(label) : find.text(label as String),
  matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
);

/// Elige la decisión, escribe el motivo y confirma en el diálogo.
Future<void> decideAndConfirm(
  WidgetTester tester, {
  String option = linkDuplicateOption,
  String reason = validReason,
  String confirm = 'Sí, enlazar',
}) async {
  await tapInTopPage(tester, find.text(option));
  await showInTopPage(tester, find.byType(TextField));
  await tester.enterText(find.byType(TextField), reason);
  await tapInTopPage(tester, find.text(resolveDuplicateAction));
  await tester.tap(find.text(confirm));
  await tester.pumpAndSettle();
}

const _listFailure = PendingRecordsFailed(
  message: UserMessage(
    title: 'No fue posible consultar las fichas de prueba.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
  supportReference: 'req-ficticia-pendientes',
);

/// Doble cuya lista de fichas espera a [gate] antes de responder.
class _GatedListService extends FakePendingReviewService {
  final Completer<void> gate = Completer<void>();

  @override
  Future<PendingRecordsResult> listRecords({
    required String ranchId,
    required RecordQuality quality,
    int page = 1,
  }) async {
    await gate.future;
    return super.listRecords(ranchId: ranchId, quality: quality, page: page);
  }
}

/// Sesión con dos ranchos con concesiones de pendientes y ninguno elegido.
SessionController twoGrantedRanchesSession() => SessionController()
  ..establish(
    account: fakeAccount,
    memberships: [
      membership(ranchOne, permissions: allPendingPermissions),
      membership(ranchTwo, profile: 'WORKER', permissions: {'animals.view'}),
    ],
  );

/// Regresa como el botón «atrás» del sistema.
Future<void> goBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> goToAccountPage(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho').last);
  await tester.pumpAndSettle();
}

void main() {
  group('entrada desde «Cuenta y rancho»', () {
    testWidgets('un trabajador con animals.view la ve: decide la concesión, '
        'no el perfil', (tester) async {
      useTallSurface(tester);
      final session = pendingSession(
        profile: 'WORKER',
        permissions: {'animals.view'},
      );
      addTearDown(session.dispose);
      final service = FakePendingReviewService();
      await pumpPendingApp(tester, session: session, service: service);
      await goToAccountPage(tester);

      expect(find.text(pendingReviewsTitle), findsOneWidget);
      await tester.tap(find.text(pendingReviewsTitle));
      await tester.pumpAndSettle();
      expect(find.byType(PendingReviewsPage), findsOneWidget);
    });

    testWidgets('un técnico con solo corrections.review la ve', (tester) async {
      useTallSurface(tester);
      final session = pendingSession(
        profile: 'TECHNICIAN',
        permissions: {'corrections.review'},
      );
      addTearDown(session.dispose);
      await pumpPendingApp(
        tester,
        session: session,
        service: FakePendingReviewService(),
      );
      await goToAccountPage(tester);
      expect(find.text(pendingReviewsTitle), findsOneWidget);
    });

    testWidgets('un dueño sin animals.view ni corrections.review no la ve', (
      tester,
    ) async {
      useTallSurface(tester);
      final session = pendingSession(
        permissions: {'animals.create', 'reproduction.capture'},
      );
      addTearDown(session.dispose);
      await pumpPendingApp(
        tester,
        session: session,
        service: FakePendingReviewService(),
      );
      await goToAccountPage(tester);
      expect(find.text(ranchOne.name), findsWidgets);
      expect(find.text(pendingReviewsTitle), findsNothing);
    });

    testWidgets('sin rancho activo no aparece (sesión de dos ranchos sin '
        'elegir)', (tester) async {
      useTallSurface(tester);
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpPendingApp(
        tester,
        session: session,
        service: FakePendingReviewService(),
      );
      if (find.text('Cuenta y rancho').evaluate().isNotEmpty) {
        await goToAccountPage(tester);
      }
      expect(find.text(ranchOne.name), findsWidgets);
      expect(find.text(pendingReviewsTitle), findsNothing);
    });

    testWidgets('sin rancho activo no aparece aunque los vínculos tengan las '
        'concesiones', (tester) async {
      useTallSurface(tester);
      final session = twoGrantedRanchesSession();
      addTearDown(session.dispose);
      await pumpPendingApp(
        tester,
        session: session,
        service: FakePendingReviewService(),
      );
      if (find.text('Cuenta y rancho').evaluate().isNotEmpty) {
        await goToAccountPage(tester);
      }
      expect(find.text(ranchOne.name), findsWidgets);
      expect(find.text(pendingReviewsTitle), findsNothing);
    });
  });

  group('lista', () {
    testWidgets('las tres secciones con sus totales; el resumen no suma las '
        'crías de las capturas', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.provisional] = [
          provisionalRecord(),
          provisionalRecord(id: animalIdThree, folio: 'OV-003'),
        ]
        ..records[RecordQuality.evidencePending] = [awaitingPhotoRecord()]
        ..duplicates = [
          duplicateReview(),
          duplicateReview(
            duplicateReviewJson(id: reviewIdTwo, captureDate: '2026-11-18'),
          ),
        ];
      await pumpPendingList(tester, service: service);

      expect(find.text('Fichas provisionales (2)'), findsOneWidget);
      expect(find.text('Fotografía pendiente (1)'), findsOneWidget);
      expect(find.text('Posibles duplicados de parto (2)'), findsOneWidget);
      expect(
        find.text(
          'Fichas del inventario con pendientes: 3 (2 provisionales y 1 con '
          'fotografía pendiente). Cada ficha se cuenta una sola vez.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Capturas de parto en revisión por posible duplicado: 2. Las '
          'crías declaradas en las capturas a la vista (4) no están en el '
          'inventario y no se suman a las fichas.',
        ),
        findsOneWidget,
      );
      // Las crías declaradas de las capturas no aparecen como fichas.
      expect(find.textContaining('CR-101'), findsNothing);
      expect(
        find.text('2 crías declaradas. No están en el inventario.'),
        findsNWidgets(2),
      );
      expectNoPendingUuidVisible();
      expectNoFixtureUuidVisible();
    });

    testWidgets('con cero duplicados el resumen dice 0', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.provisional] = [provisionalRecord()];
      await pumpPendingList(tester, service: service);

      expect(
        find.text('Capturas de parto en revisión por posible duplicado: 0.'),
        findsOneWidget,
      );
      expect(find.text('Posibles duplicados de parto (0)'), findsOneWidget);
      expect(
        find.text('No hay posibles duplicados por revisar.'),
        findsOneWidget,
      );
    });

    testWidgets('con una sola cría declarada el resumen dice (1)', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [
          duplicateReview(
            duplicateReviewJson(
              captureOffspring: [offspringJson(folio: 'CR-101')],
            ),
          ),
        ];
      await pumpPendingList(tester, service: service);

      expect(
        find.text(
          'Capturas de parto en revisión por posible duplicado: 1. Las '
          'crías declaradas en las capturas a la vista (1) no están en el '
          'inventario y no se suman a las fichas.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Las 1 crías'), findsNothing);
    });

    testWidgets('una ficha provisional sin fotografía aparece una sola vez, '
        'con sus faltantes sin repetir y sin contar la fotografía', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.provisional] = [
          provisionalRecord(
            evidence: const [],
            missing: [
              missingJson('peso_actual_kg'),
              missingJson('fecha_peso'),
              missingJson('madre'),
              missingJson('evidence_ids'),
            ],
          ),
        ];
      await pumpPendingList(tester, service: service);

      expect(find.text('Folio OV-001'), findsOneWidget);
      expect(find.text('Falta: Peso actual, Madre'), findsOneWidget);
      expect(find.text('También falta la fotografía.'), findsOneWidget);
      expect(find.textContaining('Fotografía,'), findsNothing);
      expect(find.text('Fichas provisionales (1)'), findsOneWidget);
      expect(find.text('Fotografía pendiente (0)'), findsOneWidget);
      expect(
        find.textContaining('Fichas del inventario con pendientes: 1 '),
        findsOneWidget,
      );
    });

    testWidgets('sin animals.view las fichas se explican y no se consultan', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()];
      await pumpPendingList(
        tester,
        service: service,
        permissions: {'corrections.review'},
      );

      expect(service.recordsCalls, isEmpty);
      // Resumen y las dos secciones de fichas.
      expect(
        find.text('Tu vínculo con este rancho no incluye consultar animales.'),
        findsNWidgets(3),
      );
      expect(find.text('Fichas provisionales'), findsOneWidget);
      expect(find.text('Fotografía pendiente'), findsOneWidget);
      expect(
        find.text('Revisar la captura del 17 de noviembre de 2026'),
        findsOneWidget,
      );
    });

    for (final (name, affiliation, title, message) in [
      (
        'afiliado ACTIVE',
        const RanchAffiliationLoaded(statusCode: 'ACTIVE'),
        'En este rancho los posibles duplicados los resuelve la asociación.',
        'El rancho está afiliado',
      ),
      (
        'independiente',
        const RanchAffiliationLoaded(statusCode: null),
        'Tu cuenta no revisa posibles duplicados en este rancho.',
        'En un rancho independiente los resuelve un dueño',
      ),
      (
        'desconocido',
        const RanchAffiliationUnknown(),
        'Tu cuenta no revisa posibles duplicados en este rancho.',
        'En un rancho afiliado los resuelve la asociación; en uno '
            'independiente',
      ),
    ]) {
      testWidgets('sin corrections.review (rancho $name) explica quién '
          'revisa y no consulta duplicados', (tester) async {
        useTallSurface(tester);
        final service = FakePendingReviewService()
          ..affiliation = affiliation
          ..duplicates = [duplicateReview()];
        await pumpPendingList(
          tester,
          service: service,
          permissions: {'animals.view', 'animals.create'},
        );

        expect(service.duplicatesCalls, isEmpty);
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining(message), findsOneWidget);
        expect(find.textContaining('Revisar la captura'), findsNothing);
        expect(find.text('Reintentar'), findsNothing);
      });
    }

    testWidgets('con la concesión, si el servidor retiene la lista de '
        'duplicados se explica sin error', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..affiliation = const RanchAffiliationLoaded(statusCode: 'ACTIVE')
        ..duplicatesResult = const DuplicateReviewsWithheld();
      await pumpPendingList(tester, service: service);

      expect(service.duplicatesCalls, hasLength(1));
      expect(
        find.text(
          'En este rancho los posibles duplicados los resuelve la '
          'asociación.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reintentar'), findsNothing);
      expect(find.text('Posibles duplicados de parto'), findsOneWidget);
    });

    testWidgets('un dueño sin corrections.review no ve acciones de resolver', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()];
      await pumpPendingList(
        tester,
        service: service,
        profile: 'OWNER',
        permissions: {'animals.view', 'animals.create', 'reproduction.capture'},
      );

      expect(service.duplicatesCalls, isEmpty);
      expect(find.textContaining('Revisar la captura'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is RadioListTile), findsNothing);
    });

    testWidgets('un perfil que no es dueño con corrections.review ve la '
        'lista de duplicados', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()];
      await pumpPendingList(
        tester,
        service: service,
        profile: 'TECHNICIAN',
        permissions: {'corrections.review'},
      );

      expect(service.duplicatesCalls, hasLength(1));
      expect(
        find.text('Revisar la captura del 17 de noviembre de 2026'),
        findsOneWidget,
      );
    });

    testWidgets('mientras carga lo dice, y luego muestra las fichas', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = _GatedListService()
        ..records[RecordQuality.provisional] = [provisionalRecord()];
      await pumpPendingList(tester, service: service, settle: false);
      await tester.pump();

      expect(find.text('Consultando Fichas provisionales…'), findsOneWidget);
      expect(find.text('Consultando Fotografía pendiente…'), findsOneWidget);
      service.gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Consultando Fichas provisionales…'), findsNothing);
      expect(find.text('Folio OV-001'), findsOneWidget);
    });

    testWidgets('un error ofrece «Reintentar» y reintenta', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..recordsResults[RecordQuality.provisional] = _listFailure
        ..records[RecordQuality.provisional] = [provisionalRecord()];
      await pumpPendingList(tester, service: service);

      expect(
        find.text('No fue posible consultar las fichas de prueba.'),
        findsOneWidget,
      );
      expect(
        find.text('Referencia para soporte: req-ficticia-pendientes'),
        findsOneWidget,
      );
      expect(find.text('Folio OV-001'), findsNothing);

      service.recordsResults.remove(RecordQuality.provisional);
      await tapInTopPage(tester, find.text('Reintentar'));

      final provisionalCalls = service.recordsCalls.where(
        (call) => call.quality == RecordQuality.provisional,
      );
      expect(provisionalCalls, hasLength(2));
      expect(find.text('Folio OV-001'), findsOneWidget);
      expect(
        find.text('No fue posible consultar las fichas de prueba.'),
        findsNothing,
      );
    });

    testWidgets('sin pendientes muestra los tres vacíos', (tester) async {
      useTallSurface(tester);
      await pumpPendingList(tester, service: FakePendingReviewService());

      expect(find.text('No hay fichas provisionales.'), findsOneWidget);
      expect(
        find.text('No hay fichas con fotografía pendiente.'),
        findsOneWidget,
      );
      expect(
        find.text('No hay posibles duplicados por revisar.'),
        findsOneWidget,
      );
    });

    testWidgets('«Cargar más» pide la página siguiente sin repetir una ficha '
        'que ya estaba', (tester) async {
      useTallSurface(tester);
      final a = provisionalRecord(id: animalIdOne, folio: 'OV-A');
      final b = provisionalRecord(id: animalIdTwo, folio: 'OV-B');
      final c = provisionalRecord(id: animalIdThree, folio: 'OV-C');
      final service = FakePendingReviewService()
        ..recordsPages[RecordQuality.provisional] = (
          pages: [
            [a, b],
            [b, c],
          ],
          total: 30,
        );
      await pumpPendingList(tester, service: service);

      expect(find.text('Fichas provisionales (30)'), findsOneWidget);
      expect(find.text('Folio OV-C'), findsNothing);
      await tapInTopPage(tester, find.text('Cargar más'));

      expect(
        service.recordsCalls
            .where((call) => call.quality == RecordQuality.provisional)
            .map((call) => call.page),
        [1, 2],
      );
      expect(find.text('Folio OV-A'), findsOneWidget);
      expect(find.text('Folio OV-B'), findsOneWidget);
      expect(find.text('Folio OV-C'), findsOneWidget);
      expect(find.text('Cargar más'), findsNothing);
    });

    testWidgets('adjuntar se ofrece con animals.create, evidencia pendiente '
        'y origen de fotos', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.provisional] = [provisionalRecord()]
        ..records[RecordQuality.evidencePending] = [awaitingPhotoRecord()];
      await pumpPendingList(
        tester,
        service: service,
        evidenceSource: FakeEvidenceSource(),
      );

      expect(find.text('$attachPhotoAction al folio OV-002'), findsOneWidget);
      // La provisional tiene su fotografía: no se ofrece.
      expect(find.text('$attachPhotoAction al folio OV-001'), findsNothing);
      expect(find.text(noPhotoSourceTitle), findsNothing);
    });

    testWidgets('sin animals.create no se ofrece adjuntar', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.evidencePending] = [awaitingPhotoRecord()];
      await pumpPendingList(
        tester,
        service: service,
        permissions: {'animals.view', 'corrections.review'},
        evidenceSource: FakeEvidenceSource(),
      );

      expect(find.text('Folio OV-002'), findsOneWidget);
      expect(find.textContaining(attachPhotoAction), findsNothing);
    });

    testWidgets('sin origen de fotos lo explica y no hay botón de adjuntar', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..records[RecordQuality.evidencePending] = [awaitingPhotoRecord()];
      await pumpPendingList(tester, service: service);

      expect(find.text(noPhotoSourceTitle), findsOneWidget);
      expect(find.textContaining(attachPhotoAction), findsNothing);
    });

    testWidgets('tocar una ficha abre su ficha', (tester) async {
      useTallSurface(tester);
      final animals = FakeAnimalService()
        ..animals[ranchOne.id] = [awaitingPhotoRecord()];
      final service = FakePendingReviewService()
        ..records[RecordQuality.evidencePending] = [awaitingPhotoRecord()];
      await pumpPendingList(tester, service: service, animalService: animals);

      await tapInTopPage(tester, find.text('Folio OV-002'));
      expect(find.byType(AnimalRecordPage), findsOneWidget);
      expect(find.text('Folio OV-002'), findsWidgets);
      expectNoFixtureUuidVisible();
    });

    testWidgets('un doble toque en «Revisar…» abre una sola página', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()];
      await pumpPendingList(tester, service: service);

      final review = find.text(
        'Revisar la captura del 17 de noviembre de 2026',
      );
      await tester.tap(review);
      await tester.tap(review, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(DuplicateReviewPage), findsOneWidget);
      await goBack(tester);
      expect(find.byType(DuplicateReviewPage), findsNothing);
      expect(find.byType(PendingReviewsPage), findsOneWidget);
    });

    testWidgets('una decisión en duda deja un aviso persistente; al '
        'consultar con acuse confirmado no se envía de nuevo', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()]
        ..sendResults.add(lostReviewResponse);
      await pumpPendingList(tester, service: service);

      await tapInTopPage(
        tester,
        find.text('Revisar la captura del 17 de noviembre de 2026'),
      );
      await decideAndConfirm(tester);
      expect(service.sendCalls, hasLength(1));
      await goBack(tester);

      const pendingTitle =
          'No sabemos si tu decisión sobre la captura del parto del 17 de '
          'noviembre de 2026 quedó registrada';
      expect(find.text(pendingTitle), findsOneWidget);
      expect(buttonWithText(consultResultAction), findsOneWidget);

      final operationId = service.sendCalls.single.write.operationId;
      service.lookupResults.add(reviewReceipt(operationId));
      await tapInTopPage(tester, find.text(consultResultAction));

      expect(service.lookupCalls, [operationId]);
      expect(service.sendCalls, hasLength(1));
      const confirmed =
          'El servidor confirmó tu decisión sobre la captura del parto del 17 '
          'de noviembre de 2026.';
      expect(find.text(confirmed), findsOneWidget);
      expect(find.text(pendingTitle), findsNothing);
      expect(
        find.ancestor(
          of: find.text(confirmed),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expectNoPendingUuidVisible();
    });

    testWidgets('si la consulta del acuse falla, el aviso se conserva y no '
        'se envía nada', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()]
        ..sendResults.add(lostReviewResponse);
      await pumpPendingList(tester, service: service);
      await tapInTopPage(
        tester,
        find.text('Revisar la captura del 17 de noviembre de 2026'),
      );
      await decideAndConfirm(tester);
      await goBack(tester);

      service.lookupResults.add(reviewLookupUnavailable);
      await tapInTopPage(tester, find.text(consultResultAction));

      expect(service.sendCalls, hasLength(1));
      expect(find.text('No se pudo consultar el resultado.'), findsOneWidget);
      expect(buttonWithText(consultResultAction), findsOneWidget);
    });

    testWidgets('al volver con una decisión en duda guardada consulta el '
        'acuse una sola vez, sin tocar nada, y muestra el resultado', (
      tester,
    ) async {
      useTallSurface(tester);
      final store = MemoryPendingIntentStore();
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()]
        ..sendResults.add(lostReviewResponse);
      final first = pendingSession();
      addTearDown(first.dispose);
      await pumpPendingApp(
        tester,
        session: first,
        service: service,
        pendingIntentStore: store,
      );
      await openPendingReviews(tester);
      await tapInTopPage(
        tester,
        find.text('Revisar la captura del 17 de noviembre de 2026'),
      );
      await decideAndConfirm(tester);
      expect(service.sendCalls, hasLength(1));
      expect(store.entries, isNotEmpty);
      final operationId = service.sendCalls.single.write.operationId;

      // «Reinicio del proceso»: otra aplicación con el mismo teléfono.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      service.lookupResults.add(reviewReceipt(operationId));
      final second = pendingSession();
      addTearDown(second.dispose);
      await pumpPendingApp(
        tester,
        session: second,
        service: service,
        pendingIntentStore: store,
      );
      expect(service.lookupCalls, isEmpty);
      await openPendingReviews(tester);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(service.lookupCalls, [operationId]);
      expect(service.sendCalls, hasLength(1));
      expect(
        find.text(
          'El servidor confirmó tu decisión sobre la captura del parto del 17 '
          'de noviembre de 2026.',
        ),
        findsOneWidget,
      );
      expect(find.text(consultResultAction), findsNothing);
      expect(store.entries, isEmpty);
    });

    testWidgets('al volver sin acuse la decisión sigue en duda y no se '
        'reenvía', (tester) async {
      useTallSurface(tester);
      final store = MemoryPendingIntentStore();
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()]
        ..sendResults.add(lostReviewResponse);
      final first = pendingSession();
      addTearDown(first.dispose);
      await pumpPendingApp(
        tester,
        session: first,
        service: service,
        pendingIntentStore: store,
      );
      await openPendingReviews(tester);
      await tapInTopPage(
        tester,
        find.text('Revisar la captura del 17 de noviembre de 2026'),
      );
      await decideAndConfirm(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      service.lookupResults.add(const ReceiptAbsent());
      final second = pendingSession();
      addTearDown(second.dispose);
      await pumpPendingApp(
        tester,
        session: second,
        service: service,
        pendingIntentStore: store,
      );
      await openPendingReviews(tester);

      expect(service.lookupCalls, hasLength(1));
      expect(service.sendCalls, hasLength(1));
      expect(
        find.text(
          'No sabemos si tu decisión sobre la captura del parto del 17 de '
          'noviembre de 2026 quedó registrada',
        ),
        findsOneWidget,
      );
      expect(buttonWithText(consultResultAction), findsOneWidget);
    });

    testWidgets('una decisión que el servidor no procesó (401) deja un aviso '
        'persistente con «Reintentar el envío», que repite la misma '
        'operación sin consultar el acuse', (tester) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..duplicates = [duplicateReview()]
        ..sendResults.add(
          const ReviewWriteFailed(
            kind: ReviewFailureKind.notProcessed,
            statusCode: 401,
            message: UserMessage(
              title: 'Mensaje ficticio: la sesión necesita confirmarse.',
              action: 'Vuelve a intentarlo.',
            ),
          ),
        );
      final ops = await pumpPendingList(tester, service: service);

      await tapInTopPage(
        tester,
        find.text('Revisar la captura del 17 de noviembre de 2026'),
      );
      await decideAndConfirm(tester);
      expect(service.sendCalls, hasLength(1));
      final first = service.sendCalls.single.write as DuplicateResolution;
      expect(ops.pendingOn(fakeAccount.id, first.targetKey)?.inDoubt, isFalse);
      await goBack(tester);

      const pendingTitle =
          'El servidor todavía no procesó tu decisión sobre la captura del '
          'parto del 17 de noviembre de 2026';
      expect(find.text(pendingTitle), findsOneWidget);
      expect(
        find.textContaining('Tu decisión y su motivo se conservan'),
        findsOneWidget,
      );
      expect(buttonWithText(retrySendAction), findsOneWidget);
      expect(find.text(consultResultAction), findsNothing);
      expect(find.textContaining('No sabemos si'), findsNothing);

      service.sendResults.add(
        ResolutionApplied(review: duplicateReview(linkedReviewJson())),
      );
      await tapInTopPage(tester, find.text(retrySendAction));

      expect(service.lookupCalls, isEmpty);
      expect(service.sendCalls, hasLength(2));
      final second = service.sendCalls[1].write as DuplicateResolution;
      expect(second.operationId, first.operationId);
      expect(second.toJson(), first.toJson());
      expect(find.text(pendingTitle), findsNothing);
      expect(find.text(retrySendAction), findsNothing);
      expect(ops.pendingOn(fakeAccount.id, first.targetKey), isNull);
      expectNoPendingUuidVisible();
    });

    testWidgets('anular o consolidar se explica y no hay botón que lo '
        'ofrezca', (tester) async {
      useTallSurface(tester);
      await pumpPendingList(
        tester,
        service: FakePendingReviewService()
          ..records[RecordQuality.provisional] = [provisionalRecord()],
      );

      expect(
        find.text(
          'Anular o consolidar una ficha todavía no está disponible en esta '
          'versión.',
        ),
        findsOneWidget,
      );
      expect(buttonWithText(RegExp('[Aa]nular|[Cc]onsolidar')), findsNothing);
    });
  });
}
