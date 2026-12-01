// «Adjuntar fotografía» a un registro que ya existe (MOB-018; REGLAS 3.5 y
// 6.2, ADR-005 y ADR-006, A-12). Todos los datos son ficticios.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/evidence/image_processor.dart';
import 'package:ovimobile/features/pending_reviews/attach_evidence_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_operations.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';
import '../support/pending_review_fakes.dart';
import 'pending_reviews_page_test.dart'
    show awaitingPhotoRecord, buttonWithText, pendingHarness, useTallSurface;

/// Destino: la ficha del folio OV-002, con la fotografía pendiente.
EvidenceTarget recordTarget() =>
    EvidenceTarget.record(ranchId: ranchOne.id, animal: awaitingPhotoRecord());

/// Monta solo «Adjuntar fotografía».
Future<PendingReviewOperations> pumpAttach(
  WidgetTester tester, {
  required FakePendingReviewService service,
  FakeEvidenceSource? source,
  EvidenceImageProcessor? processor,
  EvidenceTarget? target,
}) async {
  final ops = PendingReviewOperations();
  await tester.pumpWidget(
    pendingHarness(
      AttachEvidencePage(
        account: fakeAccount,
        target: target ?? recordTarget(),
        service: service,
        operations: ops,
        source: source ?? FakeEvidenceSource(),
        processor: processor ?? FakeImageProcessor(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ops;
}

EvidenceUpload sentUpload(FakePendingReviewService service, [int i = 0]) =>
    service.sendCalls[i].write as EvidenceUpload;

Future<void> sendPhoto(WidgetTester tester) async {
  await tester.tap(find.text(sendPhotoAction));
  await tester.pumpAndSettle();
}

ReviewWriteFailed rejectedUpload(int status, String code) => ReviewWriteFailed(
  kind: ReviewFailureKind.rejected,
  statusCode: status,
  code: code,
  message: UserMessage(
    title: 'Mensaje ficticio: el servidor rechazó la fotografía ($status).',
    action: 'Elige otra fotografía.',
  ),
);

const ReviewWriteFailed unauthorizedUpload = ReviewWriteFailed(
  kind: ReviewFailureKind.notProcessed,
  statusCode: 401,
  message: UserMessage(
    title: 'Mensaje ficticio: la sesión necesita confirmarse.',
    action: 'Vuelve a intentarlo.',
  ),
);

const String outcomeUnknownTitle =
    'No sabemos si la fotografía de la ficha del folio OV-002 llegó al '
    'servidor.';

void main() {
  testWidgets('dice que es el mismo registro y que no se crea otro animal', (
    tester,
  ) async {
    useTallSurface(tester);
    await pumpAttach(tester, service: FakePendingReviewService());

    expect(
      find.text('La fotografía se adjunta a la ficha del folio OV-002.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Es la misma ficha que ya está guardada: no se crea otro animal y '
        'los demás datos no cambian.',
      ),
      findsOneWidget,
    );
    expect(find.text(sendPhotoAction), findsNothing);
  });

  testWidgets('a un parto dice que es el mismo parto y que no se crea otro', (
    tester,
  ) async {
    useTallSurface(tester);
    await pumpAttach(
      tester,
      service: FakePendingReviewService(),
      target: EvidenceTarget.birth(
        ranchId: ranchOne.id,
        birthId: admittedBirthId,
        label: 'el parto del 17 de noviembre de 2026',
      ),
    );

    expect(
      find.textContaining(
        'Es el mismo parto que ya está guardado: no se crea otro.',
      ),
      findsOneWidget,
    );
    expectNoPendingUuidVisible();
  });

  testWidgets('flujo feliz: se envía a la misma ficha con la huella de la '
      'imagen y se relee la ficha', (tester) async {
    useTallSurface(tester);
    final source = FakeEvidenceSource();
    final service = FakePendingReviewService()
      ..sendResults.add(const EvidenceStored())
      ..refreshed[animalIdTwo] = animalRecord(
        id: animalIdTwo,
        folio: 'OV-002',
        quality: 'COMPLETE',
      );
    await pumpAttach(tester, service: service, source: source);

    await choosePhoto(tester);
    expect(source.scopes, hasLength(1));
    expect(source.scopes.single.resourceId, animalIdTwo);
    expect(
      find.bySemanticsLabel('Vista previa de la fotografía que se enviará'),
      findsOneWidget,
    );
    await sendPhoto(tester);

    final call = service.sendCalls.single;
    final upload = call.write as EvidenceUpload;
    expect(upload.purpose, EvidencePurpose.animal);
    expect(upload.resourceId, animalIdTwo);
    expect(upload.sha256, call.image!.hash);
    expect(upload.sha256, ProcessedEvidenceImage.png(testPngBytes).hash);
    expect(service.refreshCalls, [animalIdTwo]);
    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Es el mismo registro: no se creó ningún animal'),
      findsOneWidget,
    );
    expect(
      find.text(
        'El servidor marca ahora la ficha como '
        '«${RecordQuality.complete.label}».',
      ),
      findsOneWidget,
    );
    expect(find.text(sendPhotoAction), findsNothing);
    expect(find.text('Volver'), findsOneWidget);
    expectNoPendingUuidVisible();
    expectNoFixtureUuidVisible();
  });

  testWidgets('si la ficha sigue pendiente de evidencia lo explica', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(const EvidenceStored())
      ..refreshed[animalIdTwo] = awaitingPhotoRecord();
    await pumpAttach(tester, service: service);

    await choosePhoto(tester);
    await sendPhoto(tester);

    expect(
      find.textContaining(
        'El servidor todavía marca la ficha como '
        '«${RecordQuality.evidencePending.label}».',
      ),
      findsOneWidget,
    );
  });

  testWidgets('cancelar la selección no cambia nada', (tester) async {
    useTallSurface(tester);
    final source = FakeEvidenceSource()..bytes = null;
    final service = FakePendingReviewService();
    await pumpAttach(tester, service: service, source: source);

    await choosePhoto(tester);

    expect(source.scopes, hasLength(1));
    expect(find.text(choosePhotoAction), findsOneWidget);
    expect(find.text(sendPhotoAction), findsNothing);
    expect(find.byWidgetPredicate((w) => w is RawImage), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('una imagen dañada se explica y no se ofrece enviar', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpAttach(
      tester,
      service: service,
      processor: FakeImageProcessor(problem: EvidenceProblem.damaged),
    );

    await choosePhoto(tester);

    expect(
      find.text('La imagen está dañada o no se puede leer.'),
      findsOneWidget,
    );
    expect(find.text(sendPhotoAction), findsNothing);
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('bytes basura con el procesador real: mensaje y no se ofrece '
      'enviar', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService();
    await pumpAttach(
      tester,
      service: service,
      source: FakeEvidenceSource(
        Uint8List.fromList(List<int>.generate(64, (i) => (i * 37) % 251)),
      ),
      processor: const FlutterEvidenceImageProcessor(),
    );

    await choosePhoto(tester);

    expect(
      find.ancestor(
        of: find.byType(Text),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      ),
      findsWidgets,
    );
    expect(find.text(sendPhotoAction), findsNothing);
    expect(service.sendCalls, isEmpty);
  });

  testWidgets('en duda: aviso y «Consultar resultado»; sin acuse se reenvía '
      'el mismo archivo y la misma operación', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpAttach(tester, service: service);
    await choosePhoto(tester);
    await sendPhoto(tester);

    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(buttonWithText(consultResultAction), findsOneWidget);
    expect(find.text(sendPhotoAction), findsNothing);
    expect(find.text(choosePhotoAction), findsNothing);

    service
      ..lookupResults.add(const ReceiptAbsent())
      ..sendResults.add(const EvidenceStored());
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    final first = sentUpload(service);
    expect(service.lookupCalls, [first.operationId]);
    expect(service.sendCalls, hasLength(2));
    final second = sentUpload(service, 1);
    expect(second.operationId, first.operationId);
    expect(second.fileId, first.fileId);
    expect(second.sha256, first.sha256);
    expect(service.sendCalls[1].image!.hash, first.sha256);
    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
  });

  testWidgets('en duda con acuse confirmado no se reenvía', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpAttach(tester, service: service);
    await choosePhoto(tester);
    await sendPhoto(tester);

    service.lookupResults.add(
      reviewReceipt(sentUpload(service).operationId, resourceId: animalIdTwo),
    );
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    expect(service.sendCalls, hasLength(1));
    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
  });

  testWidgets('en duda con la consulta fallida no se envía nada', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    await pumpAttach(tester, service: service);
    await choosePhoto(tester);
    await sendPhoto(tester);

    service.lookupResults.add(reviewLookupUnavailable);
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    expect(service.sendCalls, hasLength(1));
    expect(find.text('No se pudo consultar el resultado.'), findsOneWidget);
    expect(buttonWithText(consultResultAction), findsOneWidget);
  });

  for (final (status, code) in [
    (413, 'FILE_TOO_LARGE'),
    (415, 'UNSUPPORTED_MEDIA_TYPE'),
  ]) {
    testWidgets('un rechazo $status se explica y otra fotografía sale con '
        'otro archivo y otra operación', (tester) async {
      useTallSurface(tester);
      final source = FakeEvidenceSource();
      final service = FakePendingReviewService()
        ..sendResults.addAll([
          rejectedUpload(status, code),
          const EvidenceStored(),
        ]);
      await pumpAttach(tester, service: service, source: source);
      await choosePhoto(tester);
      await sendPhoto(tester);

      expect(
        find.text(
          'Mensaje ficticio: el servidor rechazó la fotografía ($status).',
        ),
        findsOneWidget,
      );
      expect(find.text(consultResultAction), findsNothing);

      source.bytes = otherTestImage().bytes;
      await tapOutsideFakeClock(tester, 'Elegir otra fotografía');
      await sendPhoto(tester);

      expect(service.sendCalls, hasLength(2));
      final first = sentUpload(service);
      final second = sentUpload(service, 1);
      expect(second.fileId, isNot(first.fileId));
      expect(second.operationId, isNot(first.operationId));
      expect(second.sha256, isNot(first.sha256));
      expect(second.sha256, otherTestImage().hash);
      expect(second.resourceId, animalIdTwo);
      expect(service.lookupCalls, isEmpty);
    });
  }

  testWidgets('un 401 conserva la fotografía y «Reintentar el envío» repite '
      'el mismo envío sin consultar el acuse', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.addAll([unauthorizedUpload, const EvidenceStored()]);
    await pumpAttach(tester, service: service);
    await choosePhoto(tester);
    await sendPhoto(tester);

    expect(
      find.text(
        'El servidor todavía no procesó la fotografía de la ficha del folio '
        'OV-002.',
      ),
      findsOneWidget,
    );
    expect(buttonWithText(retrySendAction), findsOneWidget);
    expect(find.text(consultResultAction), findsNothing);

    await tester.tap(find.text(retrySendAction));
    await tester.pumpAndSettle();

    expect(service.lookupCalls, isEmpty);
    expect(service.sendCalls, hasLength(2));
    final first = sentUpload(service);
    final second = sentUpload(service, 1);
    expect(second.operationId, first.operationId);
    expect(second.fileId, first.fileId);
    expect(service.sendCalls[1].image!.hash, first.sha256);
    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
  });

  testWidgets('en duda, el reenvío tras un acuse ausente que recibe un 401 '
      'sigue diciendo «No sabemos si…» y ofrece «Consultar resultado»', (
    tester,
  ) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(lostReviewResponse);
    final ops = await pumpAttach(tester, service: service);
    await choosePhoto(tester);
    await sendPhoto(tester);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);

    service
      ..lookupResults.add(const ReceiptAbsent())
      ..sendResults.add(unauthorizedUpload);
    await tester.tap(find.text(consultResultAction));
    await tester.pumpAndSettle();

    final first = sentUpload(service);
    expect(service.lookupCalls, [first.operationId]);
    expect(service.sendCalls, hasLength(2));
    expect(sentUpload(service, 1).operationId, first.operationId);
    // El 401 habla del reenvío: el primer envío sigue sin saberse.
    expect(ops.pendingOn(fakeAccount.id, first.targetKey)?.inDoubt, isTrue);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining('no procesó'), findsNothing);
    expect(buttonWithText(consultResultAction), findsOneWidget);
    expect(find.text(retrySendAction), findsNothing);
    // Sigue congelada: no se ofrece elegir ni enviar otra fotografía.
    expect(find.text(sendPhotoAction), findsNothing);
    expect(find.text(choosePhotoAction), findsNothing);
  });

  testWidgets('ficha «Pendiente de evidencia»: advierte antes de enviar y '
      'deja de hacerlo cuando la fotografía quedó guardada', (tester) async {
    useTallSurface(tester);
    final service = FakePendingReviewService()
      ..sendResults.add(const EvidenceStored())
      ..refreshed[animalIdTwo] = awaitingPhotoRecord();
    await pumpAttach(tester, service: service);

    expect(recordTarget().caveat, birthEvidenceCaveat);
    expect(find.text(birthEvidenceCaveat), findsOneWidget);
    await choosePhoto(tester);
    expect(find.text(birthEvidenceCaveat), findsOneWidget);

    await sendPhoto(tester);

    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
    expect(find.text(birthEvidenceCaveat), findsNothing);
  });

  testWidgets('ficha provisional y parto: no muestran la advertencia', (
    tester,
  ) async {
    useTallSurface(tester);
    await pumpAttach(
      tester,
      service: FakePendingReviewService(),
      target: EvidenceTarget.record(
        ranchId: ranchOne.id,
        animal: animalRecord(
          id: animalIdTwo,
          folio: 'OV-002',
          quality: 'PROVISIONAL',
        ),
      ),
    );
    expect(find.text(birthEvidenceCaveat), findsNothing);

    await pumpAttach(
      tester,
      service: FakePendingReviewService(),
      target: EvidenceTarget.birth(
        ranchId: ranchOne.id,
        birthId: admittedBirthId,
        label: 'el parto del 17 de noviembre de 2026',
      ),
    );
    expect(find.text(birthEvidenceCaveat), findsNothing);
  });
}
