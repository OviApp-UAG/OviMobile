// Recorrido mínimo de «Pendientes del rancho» dentro de la aplicación
// completa: entrada desde «Cuenta y rancho», lista, resolución de un
// posible duplicado y fotografía de una ficha.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/pending_reviews/attach_evidence_page.dart';
import 'package:ovimobile/features/pending_reviews/duplicate_review_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_models.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../support/animal_fakes.dart';
import '../support/pending_review_fakes.dart';

void main() {
  testWidgets('la lista distingue provisional, foto pendiente y duplicado', (
    tester,
  ) async {
    final service = FakePendingReviewService()
      ..records[RecordQuality.provisional] = [
        animalRecord(
          id: animalIdOne,
          folio: 'OV-001',
          quality: 'PROVISIONAL',
          missing: [missingJson('peso_actual_kg')],
        ),
      ]
      ..records[RecordQuality.evidencePending] = [
        animalRecord(
          id: animalIdTwo,
          folio: 'OV-002',
          quality: 'EVIDENCE_PENDING',
          evidence: const [],
        ),
      ]
      ..duplicates = [duplicateReview()];
    await pumpPendingApp(tester, session: pendingSession(), service: service);
    await openPendingReviews(tester);

    expect(
      find.textContaining('Fichas del inventario con pendientes: 2'),
      findsOneWidget,
    );
    expect(
      find.textContaining('no están en el inventario y no se suman'),
      findsOneWidget,
    );
    await showInTopPage(tester, find.text('Fichas provisionales (1)'));
    await showInTopPage(tester, find.text('Fotografía pendiente (1)'));
    await showInTopPage(tester, find.text('Posibles duplicados de parto (1)'));
    expectNoPendingUuidVisible();
    expectNoFixtureUuidVisible();
  });

  testWidgets('un dueño enlaza un posible duplicado con motivo', (
    tester,
  ) async {
    final service = FakePendingReviewService()
      ..duplicates = [duplicateReview()]
      ..sendResults.add(
        ResolutionApplied(review: duplicateReview(linkedReviewJson())),
      );
    await pumpPendingApp(tester, session: pendingSession(), service: service);
    await openPendingReviews(tester);

    await tapInTopPage(
      tester,
      find.text('Revisar la captura del 17 de noviembre de 2026'),
    );
    await tapInTopPage(tester, find.text(linkDuplicateOption));
    await showInTopPage(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), validReason);
    await tapInTopPage(tester, find.text(resolveDuplicateAction));
    await tester.tap(find.text('Sí, enlazar'));
    await tester.pumpAndSettle();

    final sent = service.sendCalls.single.write as DuplicateResolution;
    expect(sent.decision, DuplicateDecision.linkDuplicate);
    expect(sent.baseVersion, 1);
    expect(sent.firstResourceVersion, 3);
    expect(sent.reason, validReason);
    expect(
      find.text('La captura quedó enlazada como duplicado.'),
      findsOneWidget,
    );
  });

  testWidgets('la fotografía se adjunta a la misma ficha', (tester) async {
    final service = FakePendingReviewService()
      ..records[RecordQuality.evidencePending] = [
        animalRecord(
          id: animalIdTwo,
          folio: 'OV-002',
          quality: 'EVIDENCE_PENDING',
          evidence: const [],
        ),
      ]
      ..sendResults.add(const EvidenceStored());
    await pumpPendingApp(
      tester,
      session: pendingSession(),
      service: service,
      evidenceSource: FakeEvidenceSource(),
    );
    await openPendingReviews(tester);

    await tapInTopPage(tester, find.text('$attachPhotoAction al folio OV-002'));
    await choosePhoto(tester);
    await tapInTopPage(tester, find.text(sendPhotoAction));

    final call = service.sendCalls.single;
    final upload = call.write as EvidenceUpload;
    expect(upload.resourceId, animalIdTwo);
    expect(upload.purpose, EvidencePurpose.animal);
    expect(upload.sha256, call.image!.hash);
    expect(
      find.text('La fotografía quedó guardada en la ficha del folio OV-002.'),
      findsOneWidget,
    );
  });
}
