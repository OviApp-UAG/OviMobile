// Captura de sanidad (MOB-025) a 360 × 640 px lógicos con texto escalado y
// guías de accesibilidad (RNF-01 y RNF-09): formulario de lote con errores,
// revisión antes de confirmar y «Sanidad» con una captura en duda.
// Servicio simulado; datos ficticios.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_page.dart';

import '../support/health_fakes.dart';
import 'layout_accessibility_test.dart' show setPhoneSurface, textScales;

/// Guías de tamaño y etiqueta de los objetivos táctiles.
Future<void> _expectTapTargetGuidelines(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
}

/// [finder] se alcanza desplazando el formulario y queda tocable.
Future<void> _expectReachableInForm(WidgetTester tester, Finder finder) async {
  await scrollHealthForm(tester, finder);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
}

/// Recorre el formulario o la revisión de arriba abajo comprobando que no
/// hay desbordes en ninguna parte.
Future<void> _scrollThroughForm(WidgetTester tester) async {
  final scrollable = healthFormScrollable();
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pumpAndSettle();
  while (position.pixels < position.maxScrollExtent) {
    position.jumpTo(
      (position.pixels + 300).clamp(0, position.maxScrollExtent).toDouble(),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }
  position.jumpTo(0);
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('formulario de lote con errores y revisión: sin desbordes '
          'y con guías de accesibilidad', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = healthSession();
        addTearDown(session.dispose);
        final health = FakeHealthService();
        await pumpHealthApp(tester, session: session, healthService: health);
        await openHealthCapture(tester, HealthCaptureKind.batch);
        expect(tester.takeException(), isNull);

        // Formulario de lote con los errores de obligatorios.
        await tapReview(tester);
        expect(tester.takeException(), isNull);
        await _scrollThroughForm(tester);
        await _expectReachableInForm(
          tester,
          find.text('Hay datos por corregir. No se envió nada.'),
        );
        await _expectReachableInForm(
          tester,
          find.text('Marca al menos un animal al que sí se le aplicó.'),
        );
        await _expectReachableInForm(
          tester,
          memberChip(folioC, applied: false),
        );
        await _expectReachableInForm(tester, reviewButton());
        await _expectTapTargetGuidelines(tester);
        expectNoHealthUuidVisible();

        // Exclusión sin motivo: su error junto al animal.
        await markMember(tester, folioB, applied: false);
        await markMember(tester, folioA, applied: true);
        await tapReview(tester);
        await _expectReachableInForm(
          tester,
          find.widgetWithText(
            TextField,
            'Motivo de la exclusión del folio $folioB',
          ),
        );
        expect(tester.takeException(), isNull);
        await _expectTapTargetGuidelines(tester);

        // Revisión de A-17.
        await enterHealthField(
          tester,
          'Motivo de la exclusión del folio $folioB',
          exclusionReason,
        );
        await markMember(tester, folioC, applied: true);
        await fillHealthData(tester);
        await tapReview(tester);
        expect(find.text('Revisa antes de confirmar'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _scrollThroughForm(tester);
        await _expectReachableInForm(
          tester,
          find.text('Folio $folioB. Motivo: $exclusionReason'),
        );
        await _expectReachableInForm(tester, confirmButton());
        await _expectReachableInForm(tester, find.text('Corregir'));
        await _expectTapTargetGuidelines(tester);
        expectNoHealthUuidVisible();
        expect(health.submitCalls, isEmpty);
        handle.dispose();
      });

      testWidgets('«Sanidad» con una captura de lote en duda: sin desbordes '
          'y con guías de accesibilidad', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = healthSession();
        addTearDown(session.dispose);
        final health = FakeHealthService()
          ..submitResults.add(healthLostResponse);
        await pumpHealthApp(tester, session: session, healthService: health);
        await openHealthCapture(tester, HealthCaptureKind.batch);
        await markMember(tester, folioA, applied: true);
        await markMember(tester, folioB, applied: false);
        await enterHealthField(
          tester,
          'Motivo de la exclusión del folio $folioB',
          exclusionReason,
        );
        await fillHealthData(tester);
        await tapReview(tester);
        await tapConfirm(tester);
        expect(tester.takeException(), isNull);

        final scrollable = find
            .descendant(
              of: find.byType(HealthPage),
              matching: find.byType(Scrollable),
            )
            .first;
        for (final finder in [
          find.text('Consultar y reintentar'),
          find.text('Aplicación por lote'),
        ]) {
          final position = tester.state<ScrollableState>(scrollable).position;
          position.jumpTo(0);
          await tester.pumpAndSettle();
          while (finder.evaluate().isEmpty &&
              position.pixels < position.maxScrollExtent) {
            position.jumpTo(
              (position.pixels + 100)
                  .clamp(0, position.maxScrollExtent)
                  .toDouble(),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          expect(finder.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await _expectTapTargetGuidelines(tester);
        expectNoHealthUuidVisible();
        handle.dispose();
      });
    });
  }
}
