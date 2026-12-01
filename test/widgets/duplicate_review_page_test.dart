// Revisión de un posible duplicado de parto (MOB-018; RF-19, REGLAS 3.5,
// ADR-005). Todos los datos son ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/features/pending_reviews/attach_evidence_page.dart';
import 'package:ovimobile/features/pending_reviews/duplicate_review_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_operations.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../support/fixtures.dart';
import '../support/pending_review_fakes.dart';
import 'pending_reviews_page_test.dart'
    show
        allPendingPermissions,
        buttonWithText,
        pendingHarness,
        pendingMembership,
        useTallSurface;

/// Monta solo la revisión de [review].
Future<PendingReviewOperations> pumpDuplicateReview(
  WidgetTester tester, {
  required FakePendingReviewService service,
  DuplicateReview? review,
  String profile = 'OWNER',
  Set<String> permissions = allPendingPermissions,
  EvidenceSource? evidenceSource,
  PendingReviewOperations? operations,
}) async {
  final ops = operations ?? PendingReviewOperations();
  await tester.pumpWidget(
    pendingHarness(
      DuplicateReviewPage(
        account: fakeAccount,
        membership: pendingMembership(
          profile: profile,
          permissions: permissions,
        ),
        review: review ?? duplicateReview(),
        service: service,
        operations: ops,
        evidenceSource: evidenceSource,
        imageProcessor: FakeImageProcessor(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ops;
}

Future<void> chooseDecision(WidgetTester tester, String option) async {
  await tester.tap(find.text(option));
  await tester.pump();
}

Future<void> writeReason(WidgetTester tester, String reason) async {
  await tester.enterText(find.byType(TextField), reason);
  await tester.pump();
}

Future<void> tapResolve(WidgetTester tester) async {
  await tester.tap(find.text(resolveDuplicateAction));
  await tester.pumpAndSettle();
}

/// Elige, escribe el motivo, pide registrar y confirma.
Future<void> resolveWith(
  WidgetTester tester, {
  String option = linkDuplicateOption,
  String reason = validReason,
  String confirm = 'Sí, enlazar',
}) async {
  await chooseDecision(tester, option);
  await writeReason(tester, reason);
  await tapResolve(tester);
  await tester.tap(find.text(confirm));
  await tester.pumpAndSettle();
}

DuplicateResolution sentResolution(
  FakePendingReviewService service, [
  int i = 0,
]) => service.sendCalls[i].write as DuplicateResolution;

ButtonStyleButton buttonOf(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(buttonWithText(label));

/// Revisión admitida que todavía necesita la revisión de la asociación: el
/// servidor no guardó ningún parto.
DuplicateReview institutionalAdmitted() => duplicateReview(
  duplicateReviewJson(
    version: 2,
    status: 'ADMITTED_DISTINCT',
    captureStatus: 'UNDER_REVIEW',
    reviewReason: 'INSTITUTIONAL_REVIEW',
    institutional: true,
    resolution: resolutionJson(decision: 'ADMIT_DISTINCT'),
  ),
);

ReviewWriteFailed rejectedWith(int status, String code) => ReviewWriteFailed(
  kind: ReviewFailureKind.rejected,
  statusCode: status,
  code: code,
  message: UserMessage(
    title: 'Mensaje ficticio del servidor para $code.',
    action: 'Acción ficticia para $code.',
  ),
);

const ReviewWriteFailed unauthorizedResolution = ReviewWriteFailed(
  kind: ReviewFailureKind.notProcessed,
  statusCode: 401,
  message: UserMessage(
    title: 'Mensaje ficticio: la sesión necesita confirmarse.',
    action: 'Vuelve a intentarlo.',
  ),
);

const String resolutionInDoubtTitle =
    'No sabemos si tu decisión sobre la captura del parto del 17 de '
    'noviembre de 2026 quedó registrada.';

/// Comprueba que no se puede cambiar la decisión ni el motivo.
void expectFrozen(WidgetTester tester) {
  for (final tile in tester.widgetList<RadioListTile<DuplicateDecision>>(
    find.byWidgetPredicate((w) => w is RadioListTile<DuplicateDecision>),
  )) {
    expect(tile.enabled, isFalse);
  }
  final field = tester.widget<TextField>(find.byType(TextField));
  expect(field.enabled, isFalse);
  expect(buttonOf(tester, resolveDuplicateAction).onPressed, isNull);
}

void main() {
  testWidgets('muestra los dos envíos, sus fechas, crías y quién capturó', (
    tester,
  ) async {
    useTallSurface(tester);
    final review = duplicateReview(
      duplicateReviewJson(
        captureActor: fakeAccount.id,
        captureOffspring: [
          offspringJson(folio: 'CR-101'),
          offspringJson(
            folio: null,
            sex: 'MALE',
            condition: 'STILLBORN',
            weight: null,
          ),
        ],
      ),
    );
    await pumpDuplicateReview(
      tester,
      service: FakePendingReviewService(),
      review: review,
    );

    expect(find.text('Primer envío (se conserva)'), findsOneWidget);
    expect(find.text('Segunda captura (en revisión)'), findsOneWidget);
    expect(
      find.text('Parto guardado. Sus crías ya están en el inventario.'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Es una propuesta: sus crías no están en el '
        'inventario',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Fecha del parto: 17 de noviembre de 2026'),
      findsNWidgets(2),
    );
    expect(find.text('Hora del parto: sin declarar'), findsOneWidget);
    expect(
      find.textContaining('Recibido por el servidor: 18 de noviembre de 2026'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Recibido por el servidor: 17 de noviembre de 2026'),
      findsOneWidget,
    );
    expect(find.text('Lo capturó tu cuenta.'), findsOneWidget);
    expect(find.text('Lo capturó otra persona del rancho.'), findsOneWidget);
    expect(find.text('Crías: 2 vivas y 0 mortinatas'), findsOneWidget);
    expect(find.text('Crías: 1 vivas y 1 mortinatas'), findsOneWidget);
    expect(
      find.text('1. Folio CR-001 · Hembra · nacida viva · 3.20 kg'),
      findsOneWidget,
    );
    expect(
      find.text('2. Folio CR-002 · Macho · nacida viva · 3.20 kg'),
      findsOneWidget,
    );
    expect(
      find.text('1. Folio CR-101 · Hembra · nacida viva · 3.20 kg'),
      findsOneWidget,
    );
    expect(find.text('2. Sin folio · Macho · mortinata'), findsOneWidget);
    expect(
      find.text('Las dos capturas son de la misma madre y la misma gestación.'),
      findsOneWidget,
    );
    expectNoPendingUuidVisible();
  });

  testWidgets('sin decisión pide elegir y no envía', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpDuplicateReview(tester, service: service);

    await writeReason(tester, validReason);
    await tapResolve(tester);

    expect(find.text('Elige una de las dos decisiones.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('un motivo de 9 caracteres (sin contar espacios de borde) se '
      'marca y no se envía', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpDuplicateReview(tester, service: service);

    await chooseDecision(tester, linkDuplicateOption);
    await writeReason(tester, '   Nueve car   ');
    expect('Nueve car'.length, 9);
    await tapResolve(tester);

    expect(
      find.text('Escribe el motivo con al menos 10 caracteres.'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('«Volver a revisar» no envía; «Sí, enlazar» envía una vez con '
      'las versiones vistas y el motivo recortado', (tester) async {
    useTallSurface(tester);
    final review = duplicateReview(
      duplicateReviewJson(version: 4, firstVersion: 7),
    );
    final service = FakePendingReviewService()
      ..sendResults.add(
        ResolutionApplied(review: duplicateReview(linkedReviewJson())),
      );
    await pumpDuplicateReview(tester, service: service, review: review);

    await chooseDecision(tester, linkDuplicateOption);
    await writeReason(tester, '  $validReason  ');
    await tapResolve(tester);
    expect(find.text('¿Enlazar como duplicado?'), findsOneWidget);
    await tester.tap(find.text('Volver a revisar'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.sendCalls, isEmpty);
    expect(find.byType(TextField), findsOneWidget);

    await tapResolve(tester);
    await tester.tap(find.text('Sí, enlazar'));
    await tester.pumpAndSettle();

    expect(service.sendCalls, hasLength(1));
    final sent = sentResolution(service);
    expect(sent.decision, DuplicateDecision.linkDuplicate);
    expect(sent.baseVersion, 4);
    expect(sent.firstResourceVersion, 7);
    expect(sent.reason, validReason);
    expect(sent.reviewId, reviewIdOne);
    expect(
      find.text('La captura quedó enlazada como duplicado.'),
      findsOneWidget,
    );
    expect(
      find.text('Esta revisión ya no admite otra decisión aquí.'),
      findsOneWidget,
    );
    expect(find.text(resolveDuplicateAction), findsNothing);
    expectNoPendingUuidVisible();
  });

  testWidgets('«Sí, admitir» envía la decisión de partos distintos', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(
        ResolutionApplied(
          review: duplicateReview(admittedReviewJson(evidencePending: false)),
        ),
      );
    await pumpDuplicateReview(tester, service: service);

    await chooseDecision(tester, admitDistinctOption);
    await writeReason(tester, validReason);
    await tapResolve(tester);
    expect(find.text('¿Admitir como parto distinto?'), findsOneWidget);
    expect(find.textContaining('sus 2 crías'), findsOneWidget);
    await tester.tap(find.text('Sí, admitir'));
    await tester.pumpAndSettle();

    expect(service.sendCalls, hasLength(1));
    expect(sentResolution(service).decision, DuplicateDecision.admitDistinct);
    expect(find.text('El segundo parto se admitió.'), findsOneWidget);
    expect(find.text('Adjuntar la fotografía del parto'), findsNothing);
  });

  testWidgets('admitido con evidencia pendiente ofrece la fotografía del '
      'parto y la adjunta al mismo parto', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.addAll([
        ResolutionApplied(review: duplicateReview(admittedReviewJson())),
        const EvidenceStored(),
      ]);
    await pumpDuplicateReview(
      tester,
      service: service,
      evidenceSource: FakeEvidenceSource(),
    );
    await resolveWith(
      tester,
      option: admitDistinctOption,
      confirm: 'Sí, admitir',
    );

    expect(find.text('El segundo parto se admitió.'), findsOneWidget);
    expect(
      find.textContaining('Al parto le falta la fotografía'),
      findsOneWidget,
    );
    await tester.tap(find.text('Adjuntar la fotografía del parto'));
    await tester.pumpAndSettle();
    expect(find.byType(AttachEvidencePage), findsOneWidget);
    expect(
      find.text(
        'La fotografía se adjunta a el parto del 17 de noviembre de 2026.',
      ),
      findsOneWidget,
    );

    await choosePhoto(tester);
    await tapInTopPage(tester, find.text(sendPhotoAction));

    expect(service.sendCalls, hasLength(2));
    final upload = service.sendCalls[1].write as EvidenceUpload;
    expect(upload.resourceId, admittedBirthId);
    expect(upload.purpose, EvidencePurpose.birth);
    expect(upload.sha256, service.sendCalls[1].image!.hash);
    expectNoPendingUuidVisible();
  });

  testWidgets('sin reproduction.capture no se ofrece la fotografía del parto', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(
        ResolutionApplied(review: duplicateReview(admittedReviewJson())),
      );
    await pumpDuplicateReview(
      tester,
      service: service,
      permissions: {'animals.view', 'corrections.review'},
      evidenceSource: FakeEvidenceSource(),
    );
    await resolveWith(
      tester,
      option: admitDistinctOption,
      confirm: 'Sí, admitir',
    );

    expect(find.text('El segundo parto se admitió.'), findsOneWidget);
    expect(find.text('Adjuntar la fotografía del parto'), findsNothing);
  });

  testWidgets('sin origen de fotos se explica en lugar del botón', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(
        ResolutionApplied(review: duplicateReview(admittedReviewJson())),
      );
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(
      tester,
      option: admitDistinctOption,
      confirm: 'Sí, admitir',
    );

    expect(find.text('Adjuntar la fotografía del parto'), findsNothing);
    expect(find.text(noPhotoSourceTitle), findsOneWidget);
  });

  testWidgets('admitido que sigue en revisión institucional no afirma que '
      'las crías entraron', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(ResolutionApplied(review: institutionalAdmitted()));
    await pumpDuplicateReview(
      tester,
      service: service,
      evidenceSource: FakeEvidenceSource(),
    );
    await resolveWith(
      tester,
      option: admitDistinctOption,
      confirm: 'Sí, admitir',
    );

    expect(
      find.text('Tu decisión quedó registrada: son partos distintos.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('todavía necesita la revisión de la asociación'),
      findsOneWidget,
    );
    expect(find.text('El segundo parto se admitió.'), findsNothing);
    expect(find.text('Adjuntar la fotografía del parto'), findsNothing);
  });

  testWidgets('un 400 en el motivo se muestra en el campo y el formulario '
      'sigue editable', (tester) async {
    useTallSurface(tester);
    const serverError = 'Mensaje ficticio: el motivo no cumple.';
    final service = FakePendingReviewService()
      ..sendResults.add(
        const ReviewWriteRejected(
          fieldErrors: {'motivo': serverError},
          general: [],
        ),
      );
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.errorText, serverError);
    expect(field.enabled, isTrue);
    expect(field.readOnly, isFalse);
    expect(find.text('El servidor no aceptó la decisión.'), findsOneWidget);
    expect(buttonOf(tester, resolveDuplicateAction).onPressed, isNotNull);

    // Se puede corregir y volver a enviar, como una operación nueva.
    service.sendResults.add(
      ResolutionApplied(review: duplicateReview(linkedReviewJson())),
    );
    await writeReason(tester, '$validReason Corregido.');
    await tapResolve(tester);
    await tester.tap(find.text('Sí, enlazar'));
    await tester.pumpAndSettle();
    expect(service.sendCalls, hasLength(2));
    expect(
      sentResolution(service, 1).operationId,
      isNot(sentResolution(service).operationId),
    );
  });

  for (final code in ['VERSION_CONFLICT', 'STATE_CONFLICT']) {
    testWidgets('un 409 $code se explica y ya no se ofrece decidir aquí', (
      tester,
    ) async {
      useTallSurface(tester);
      final service = FakePendingReviewService()
        ..sendResults.add(rejectedWith(409, code));
      await pumpDuplicateReview(tester, service: service);
      await resolveWith(tester);

      expect(
        find.text('Mensaje ficticio del servidor para $code.'),
        findsOneWidget,
      );
      expect(find.text('Volver a la lista'), findsOneWidget);
      expect(find.text(resolveDuplicateAction), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(service.sendCalls, hasLength(1));
    });
  }

  testWidgets('un 403 se explica sin identificadores internos', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(rejectedWith(403, 'PERMISSION_DENIED'));
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    expect(
      find.text('Mensaje ficticio del servidor para PERMISSION_DENIED.'),
      findsOneWidget,
    );
    expect(service.sendCalls, hasLength(1));
    expectNoPendingUuidVisible();
  });

  testWidgets('un resultado desconocido congela la pantalla; sin acuse se '
      'reenvía la misma operación', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    expect(
      find.text(
        'No sabemos si tu decisión sobre la captura del parto del 17 de '
        'noviembre de 2026 quedó registrada.',
      ),
      findsOneWidget,
    );
    expect(buttonWithText(consultResultAction), findsOneWidget);
    // Nada se puede cambiar ni reenviar.
    for (final tile in tester.widgetList<RadioListTile<DuplicateDecision>>(
      find.byWidgetPredicate((w) => w is RadioListTile<DuplicateDecision>),
    )) {
      expect(tile.enabled, isFalse);
    }
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
    expect(field.controller!.text, validReason);
    expect(buttonOf(tester, resolveDuplicateAction).onPressed, isNull);
    await tester.tap(find.text(admitDistinctOption), warnIfMissed: false);
    await tester.pump();
    expect(
      tester
          .widget<RadioGroup<DuplicateDecision>>(
            find.byWidgetPredicate((w) => w is RadioGroup<DuplicateDecision>),
          )
          .groupValue,
      DuplicateDecision.linkDuplicate,
    );

    service
      ..lookupResults.add(const ReceiptAbsent())
      ..sendResults.add(
        ResolutionApplied(review: duplicateReview(linkedReviewJson())),
      );
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    final first = sentResolution(service);
    expect(service.lookupCalls, [first.operationId]);
    expect(service.sendCalls, hasLength(2));
    final second = sentResolution(service, 1);
    expect(second.operationId, first.operationId);
    expect(second.toJson(), first.toJson());
    expect(
      find.text('La captura quedó enlazada como duplicado.'),
      findsOneWidget,
    );
    expect(find.text(consultResultAction), findsNothing);
  });

  testWidgets('con acuse confirmado no se reenvía', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    service.lookupResults.add(
      reviewReceipt(sentResolution(service).operationId),
    );
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    expect(service.sendCalls, hasLength(1));
    expect(
      find.textContaining('El servidor confirmó tu decisión'),
      findsOneWidget,
    );
  });

  testWidgets('si la consulta del acuse falla no se envía nada y sigue '
      'congelada', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    service.lookupResults.add(reviewLookupUnavailable);
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    expect(service.lookupCalls, hasLength(1));
    expect(service.sendCalls, hasLength(1));
    expect(find.text('No se pudo consultar el resultado.'), findsOneWidget);
    expect(buttonWithText(consultResultAction), findsOneWidget);
    expect(buttonOf(tester, resolveDuplicateAction).onPressed, isNull);
  });

  testWidgets('sin corrections.review explica y no hay formulario', (
    tester,
  ) async {
    useTallSurface(tester);
    await pumpDuplicateReview(
      tester,
      service: FakePendingReviewService(),
      permissions: {'animals.view', 'animals.create', 'reproduction.capture'},
    );

    expect(
      find.text('Tu cuenta no puede resolver este posible duplicado.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text(resolveDuplicateAction), findsNothing);
    expect(find.text(linkDuplicateOption), findsNothing);
    // La comparación sí se ve.
    expect(find.text('Primer envío (se conserva)'), findsOneWidget);
  });

  testWidgets('una revisión enlazada muestra su resolución y no ofrece '
      'decidir', (tester) async {
    useTallSurface(tester);
    await pumpDuplicateReview(
      tester,
      service: FakePendingReviewService(),
      review: duplicateReview(linkedReviewJson()),
    );

    expect(
      find.text('Ya se resolvió: se enlazó como duplicado.'),
      findsOneWidget,
    );
    expect(
      find.text('Resuelta el 19 de noviembre de 2026. Motivo: $validReason'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text(resolveDuplicateAction), findsNothing);
  });

  testWidgets('una revisión admitida muestra su resolución y no ofrece '
      'decidir', (tester) async {
    useTallSurface(tester);
    await pumpDuplicateReview(
      tester,
      service: FakePendingReviewService(),
      review: duplicateReview(admittedReviewJson()),
    );

    expect(
      find.text('Ya se resolvió: se admitió como parto distinto.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text(resolveDuplicateAction), findsNothing);
  });

  testWidgets('admitir sin revisión de la asociación: el diálogo dice que las '
      'crías entrarán al inventario', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpDuplicateReview(tester, service: service);

    await chooseDecision(tester, admitDistinctOption);
    await writeReason(tester, validReason);
    await tapResolve(tester);

    expect(find.text('¿Admitir como parto distinto?'), findsOneWidget);
    expect(
      find.text(
        'Se guardará un segundo parto con sus 2 crías, que entrarán al '
        'inventario. El primer parto no cambia. La decisión no se puede '
        'reabrir.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('revisión de la asociación'), findsNothing);
    await tester.tap(find.text('Volver a revisar'));
    await tester.pumpAndSettle();
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('admitir una captura que necesita la revisión de la asociación: '
      'el diálogo no promete que las crías entren al inventario', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpDuplicateReview(
      tester,
      service: service,
      review: duplicateReview(duplicateReviewJson(institutional: true)),
    );

    await chooseDecision(tester, admitDistinctOption);
    await writeReason(tester, validReason);
    await tapResolve(tester);

    expect(find.text('¿Admitir como parto distinto?'), findsOneWidget);
    final dialogText = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.textContaining('revisión de la asociación'),
    );
    expect(dialogText, findsOneWidget);
    final text = tester.widget<Text>(dialogText).data!;
    expect(text, contains('Tu decisión quedará registrada'));
    expect(
      text,
      contains('no se guarda el parto y sus crías no entran al inventario'),
    );
    expect(text.contains('entrarán al inventario'), isFalse);
    expect(text.contains('Se guardará un segundo parto'), isFalse);
    expect(find.textContaining('entrarán al inventario'), findsNothing);
    await tester.tap(find.text('Volver a revisar'));
    await tester.pumpAndSettle();
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('un 401 en el primer envío congela la pantalla con «Reintentar '
      'el envío», que repite la misma operación sin consultar el acuse', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(unauthorizedResolution);
    final ops = await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);

    final first = sentResolution(service);
    expect(ops.pendingOn(fakeAccount.id, first.targetKey)?.inDoubt, isFalse);
    expect(
      find.text(
        'El servidor todavía no procesó tu decisión sobre la captura del '
        'parto del 17 de noviembre de 2026.',
      ),
      findsOneWidget,
    );
    expect(buttonWithText(retrySendAction), findsOneWidget);
    expect(find.text(consultResultAction), findsNothing);
    expect(find.textContaining('No sabemos si'), findsNothing);
    expectFrozen(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      validReason,
    );

    service.sendResults.add(
      ResolutionApplied(review: duplicateReview(linkedReviewJson())),
    );
    await tester.tap(find.text(retrySendAction));
    await tester.pumpAndSettle();

    expect(service.lookupCalls, isEmpty);
    expect(service.sendCalls, hasLength(2));
    final second = sentResolution(service, 1);
    expect(second.operationId, first.operationId);
    expect(second.toJson(), first.toJson());
    expect(
      find.text('La captura quedó enlazada como duplicado.'),
      findsOneWidget,
    );
    expect(find.text(retrySendAction), findsNothing);
  });

  testWidgets('al reabrir una decisión que el servidor no procesó: aviso '
      '«todavía no procesó… esta captura» y «Reintentar el envío»', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(unauthorizedResolution);
    final ops = await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);
    final first = sentResolution(service);

    // Se sale de la pantalla y se vuelve a abrir con el mismo registro.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await pumpDuplicateReview(tester, service: service, operations: ops);

    expect(
      find.text(
        'El servidor todavía no procesó tu decisión sobre esta captura',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Tu decisión y su motivo se conservan'),
      findsOneWidget,
    );
    expect(buttonWithText(retrySendAction), findsOneWidget);
    expect(find.text(consultResultAction), findsNothing);
    expect(find.textContaining('No sabemos si'), findsNothing);
    expectFrozen(tester);

    service.sendResults.add(
      ResolutionApplied(review: duplicateReview(linkedReviewJson())),
    );
    await tester.tap(find.text(retrySendAction));
    await tester.pumpAndSettle();

    expect(service.lookupCalls, isEmpty);
    expect(service.sendCalls, hasLength(2));
    expect(sentResolution(service, 1).toJson(), first.toJson());
  });

  testWidgets('en duda, el reenvío tras un acuse ausente que recibe un 401 '
      'sigue diciendo «No sabemos si…», congelada y con «Consultar '
      'resultado»', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    final ops = await pumpDuplicateReview(tester, service: service);
    await resolveWith(tester);
    expect(find.text(resolutionInDoubtTitle), findsOneWidget);

    service
      ..lookupResults.add(const ReceiptAbsent())
      ..sendResults.add(unauthorizedResolution);
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    final first = sentResolution(service);
    expect(service.lookupCalls, [first.operationId]);
    expect(service.sendCalls, hasLength(2));
    expect(sentResolution(service, 1).toJson(), first.toJson());
    // El 401 habla del reenvío: el primer envío sigue sin saberse.
    expect(ops.pendingOn(fakeAccount.id, first.targetKey)?.inDoubt, isTrue);
    expect(find.text(resolutionInDoubtTitle), findsOneWidget);
    expect(find.textContaining('no procesó'), findsNothing);
    expect(find.textContaining('no aceptó'), findsNothing);
    expect(buttonWithText(consultResultAction), findsOneWidget);
    expect(find.text(retrySendAction), findsNothing);
    expectFrozen(tester);

    // Volver a consultar pregunta otra vez por el acuse.
    service.lookupResults.add(reviewReceipt(first.operationId));
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();
    expect(service.lookupCalls, [first.operationId, first.operationId]);
    expect(service.sendCalls, hasLength(2));
  });
}
