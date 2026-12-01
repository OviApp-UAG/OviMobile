// «Pendientes del rancho», la revisión de un posible duplicado y «Adjuntar
// fotografía» a 360×640 dp con texto escalado (RNF-01 y RNF-09). Todos los
// datos son ficticios.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/pending_reviews/attach_evidence_page.dart';
import 'package:ovimobile/features/pending_reviews/duplicate_review_page.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_messages.dart';
import 'package:ovimobile/features/pending_reviews/pending_review_service.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';
import '../support/pending_review_fakes.dart';
import 'layout_accessibility_test.dart'
    show expectAccessibilityGuidelines, setPhoneSurface;
import 'duplicate_review_page_test.dart' show pumpDuplicateReview;
import 'pending_reviews_page_test.dart'
    show buttonWithText, goBack, pumpPendingList;

const longFolio = 'OV-00000000000000001';
const longFolioTwo = 'OV-00000000000000002';
const longOffspringFolio = 'CR-00000000000000101';

/// Motivo largo, dentro del límite de 1,000 caracteres.
final String longReason = List.filled(
  12,
  'Motivo ficticio extenso para comprobar el diseño.',
).join(' ');

FakePendingReviewService longDataService() => FakePendingReviewService()
  ..records[RecordQuality.provisional] = [
    animalRecord(
      id: animalIdOne,
      folio: longFolio,
      quality: 'PROVISIONAL',
      evidence: const [],
      missing: [
        missingJson('peso_actual_kg'),
        missingJson('madre'),
        missingJson('padre'),
        missingJson('fecha_nacimiento'),
        missingJson('dato_desconocido_con_un_nombre_publico_largo'),
        missingJson('evidence_ids'),
      ],
    ),
  ]
  ..records[RecordQuality.evidencePending] = [
    animalRecord(
      id: animalIdTwo,
      folio: longFolioTwo,
      quality: 'EVIDENCE_PENDING',
      evidence: const [],
    ),
  ]
  ..duplicates = [
    duplicateReview(
      duplicateReviewJson(
        institutional: true,
        captureOffspring: [
          offspringJson(folio: longOffspringFolio),
          offspringJson(folio: null, condition: 'STILLBORN', weight: null),
        ],
      ),
    ),
  ];

Finder allButtons() =>
    find.byWidgetPredicate((widget) => widget is ButtonStyleButton);

/// Recorre la página de encima de principio a fin. En cada paso comprueba
/// que no hubo desbordes y que los botones construidos miden al menos 48 dp
/// de alto.
Future<void> walkTopPage(WidgetTester tester) async {
  final scrollable = find
      .descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  for (var step = 0; step < 200; step++) {
    expect(tester.takeException(), isNull);
    for (final element in allButtons().evaluate()) {
      final box = element.renderObject! as RenderBox;
      expect(
        box.size.height,
        greaterThanOrEqualTo(48),
        reason: 'Botón bajo: ${element.widget}',
      );
    }
    if (position.pixels >= position.maxScrollExtent) break;
    position.jumpTo(
      math.min(
        position.pixels + position.viewportDimension * 0.5,
        position.maxScrollExtent,
      ),
    );
    await tester.pump();
  }
  position.jumpTo(0);
  await tester.pump();
  expect(tester.takeException(), isNull);
}

/// Como `showInTopPage`, con pasos más largos: a escala 2.0 la revisión
/// mide varias pantallas.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  final scrollable = find
      .descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  for (var step = 0; step < 400 && finder.evaluate().isEmpty; step++) {
    if (position.pixels >= position.maxScrollExtent) break;
    position.jumpTo(math.min(position.pixels + 300, position.maxScrollExtent));
    await tester.pump();
  }
  expect(finder, findsWidgets, reason: 'No se alcanzó: $finder');
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
}

Future<void> revealAndTap(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder liveRegionAround(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.liveRegion == true,
  ),
);

Future<void> resolveLinkWith(WidgetTester tester, String reason) async {
  await revealAndTap(tester, find.text(linkDuplicateOption));
  await reveal(tester, find.byType(TextField));
  await tester.enterText(find.byType(TextField), reason);
  await tester.pump();
  await revealAndTap(tester, find.text(resolveDuplicateAction));
  // El diálogo de confirmación tampoco desborda.
  expect(tester.takeException(), isNull);
  await tester.tap(find.text('Sí, enlazar'));
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in [1.0, 2.0]) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('la lista con nombres y folios largos y una decisión en '
          'duda no desborda', (tester) async {
        setPhoneSurface(tester, scale);
        final service = longDataService()..sendResults.add(lostReviewResponse);
        await pumpPendingList(
          tester,
          service: service,
          account: longAccount,
          ranch: ranchLong,
          evidenceSource: FakeEvidenceSource(),
        );
        await walkTopPage(tester);
        await reveal(
          tester,
          find.text('$attachPhotoAction al folio $longFolio'),
        );
        // La revisión: formulario con errores de validación.
        await revealAndTap(
          tester,
          find.text('Revisar la captura del 17 de noviembre de 2026'),
        );
        expect(find.byType(DuplicateReviewPage), findsOneWidget);
        await revealAndTap(tester, find.text(resolveDuplicateAction));
        expect(find.text('Elige una de las dos decisiones.'), findsOneWidget);
        await walkTopPage(tester);

        // Decisión en duda: pantalla congelada.
        await resolveLinkWith(tester, longReason);
        const unknownTitle =
            'No sabemos si tu decisión sobre la captura del parto del 17 de '
            'noviembre de 2026 quedó registrada.';
        expect(find.text(unknownTitle), findsOneWidget);
        expect(liveRegionAround(unknownTitle), findsOneWidget);
        await walkTopPage(tester);

        // De vuelta en la lista: aviso persistente.
        await goBack(tester);
        await reveal(
          tester,
          find.text(
            'No sabemos si tu decisión sobre la captura del parto del 17 de '
            'noviembre de 2026 quedó registrada',
          ),
        );
        await walkTopPage(tester);
        service.lookupResults.add(reviewLookupUnavailable);
        await revealAndTap(tester, find.text(consultResultAction));
        expect(service.lookupCalls, hasLength(1));
        expect(service.sendCalls, hasLength(1));
        await reveal(tester, find.text('No se pudo consultar el resultado.'));
        expect(
          liveRegionAround('No se pudo consultar el resultado.'),
          findsOneWidget,
        );
        await walkTopPage(tester);
        expectNoPendingUuidVisible();
        expectNoFixtureUuidVisible();
      });

      for (final (option, confirm) in [
        (linkDuplicateOption, 'Sí, enlazar'),
        (admitDistinctOption, 'Sí, admitir'),
      ]) {
        testWidgets('el diálogo de confirmación «$confirm» no desborda y sus '
            'dos botones se pueden tocar', (tester) async {
          setPhoneSurface(tester, scale);
          final service = FakePendingReviewService();
          await pumpDuplicateReview(tester, service: service);
          await revealAndTap(tester, find.text(option));
          await reveal(tester, find.byType(TextField));
          await tester.enterText(find.byType(TextField), validReason);
          await tester.pump();
          await revealAndTap(tester, find.text(resolveDuplicateAction));

          expect(find.byType(AlertDialog), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(find.text('Volver a revisar').hitTestable(), findsOneWidget);
          expect(find.text(confirm).hitTestable(), findsOneWidget);
          expect(service.sendCalls, isEmpty);
        });
      }

      testWidgets('la lista sin concesiones y con errores no desborda', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final service = FakePendingReviewService()
          ..duplicatesResult = const DuplicateReviewsFailed(
            message: UserMessageFixture.timeout,
            supportReference: 'req-ficticia-0000000000000000000000360',
          );
        await pumpPendingList(
          tester,
          service: service,
          account: longAccount,
          ranch: ranchLong,
          permissions: {'corrections.review'},
        );
        await reveal(tester, find.text(UserMessageFixture.timeout.title));
        await walkTopPage(tester);
      });

      testWidgets('revisión admitida con fotografía del parto pendiente y '
          '«Adjuntar fotografía» con vista previa y envío en duda no '
          'desbordan', (tester) async {
        setPhoneSurface(tester, scale);
        final service = longDataService()
          ..sendResults.addAll([
            ResolutionApplied(review: duplicateReview(admittedReviewJson())),
            lostReviewResponse,
          ]);
        await pumpPendingList(
          tester,
          service: service,
          account: longAccount,
          ranch: ranchLong,
          evidenceSource: FakeEvidenceSource(),
        );
        await revealAndTap(
          tester,
          find.text('Revisar la captura del 17 de noviembre de 2026'),
        );
        await revealAndTap(tester, find.text(admitDistinctOption));
        await reveal(tester, find.byType(TextField));
        await tester.enterText(find.byType(TextField), longReason);
        await tester.pump();
        await revealAndTap(tester, find.text(resolveDuplicateAction));
        // El diálogo de confirmación tampoco desborda.
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Sí, admitir'));
        await tester.pumpAndSettle();
        expect(find.text('El segundo parto se admitió.'), findsOneWidget);
        expect(
          liveRegionAround('El segundo parto se admitió.'),
          findsOneWidget,
        );
        await walkTopPage(tester);

        await revealAndTap(
          tester,
          find.text('Adjuntar la fotografía del parto'),
        );
        expect(find.byType(AttachEvidencePage), findsOneWidget);
        await choosePhoto(tester);
        await reveal(tester, find.text(sendPhotoAction));
        await walkTopPage(tester);
        await revealAndTap(tester, find.text(sendPhotoAction));
        const unknownPhoto =
            'No sabemos si la fotografía de el parto del 17 de noviembre de '
            '2026 llegó al servidor.';
        expect(find.text(unknownPhoto), findsOneWidget);
        expect(liveRegionAround(unknownPhoto), findsOneWidget);
        await reveal(tester, buttonWithText(consultResultAction));
        await walkTopPage(tester);
        expectNoPendingUuidVisible();
      });
    });
  }

  testWidgets('la lista cumple las guías de áreas táctiles con etiqueta', (
    tester,
  ) async {
    setPhoneSurface(tester, 1.0);
    final handle = tester.ensureSemantics();
    await pumpPendingList(
      tester,
      service: longDataService(),
      evidenceSource: FakeEvidenceSource(),
    );
    await expectAccessibilityGuidelines(tester);
    handle.dispose();
  });
}
