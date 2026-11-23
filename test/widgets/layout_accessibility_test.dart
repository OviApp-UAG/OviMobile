// Comprobación de pantalla de 360 px lógicos, escalado de texto y guías de
// accesibilidad de flutter_test (RNF-01 y RNF-09).

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/navigation/context_bar.dart';
import 'package:ovimobile/pages/home_page.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/fixtures.dart';

const Size phoneSize = Size(360, 640);
const List<double> textScales = [1.0, 1.3, 2.0];

void setPhoneSurface(WidgetTester tester, double textScale) {
  tester.view.physicalSize = phoneSize;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Cliente que falla por red, para que «Reintentar» esté presente.
MockClient offlineClient() =>
    MockClient((_) async => throw http.ClientException('sin red de prueba'));

/// Comprueba que un elemento esencial existe, se puede desplazar hasta él y
/// queda dentro de la pantalla para tocarlo.
Future<void> expectReachable(WidgetTester tester, Finder finder) async {
  final scrollable = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(finder, 80, scrollable: scrollable);
  await tester.pumpAndSettle();
  expect(finder.hitTestable(), findsOneWidget);
}

/// Comprueba que un texto largo puede leerse completo desplazando la vista:
/// al final del desplazamiento, su borde inferior queda dentro de la vista.
Future<void> expectFullyReadable(WidgetTester tester, Finder finder) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pumpAndSettle();
  final viewport = tester.getRect(scrollable);
  final text = tester.getRect(finder);
  expect(text.bottom, lessThanOrEqualTo(viewport.bottom));
  expect(text.top, lessThan(viewport.bottom));
}

Future<void> expectAccessibilityGuidelines(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(textContrastGuideline));
}

void main() {
  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('sin sesión: ambos destinos sin desbordes', (tester) async {
        setPhoneSurface(tester, scale);
        await pumpOviApp(tester, client: offlineClient());

        expect(tester.takeException(), isNull);
        expect(find.text(noSessionText), findsOneWidget);
        expect(find.text(noActiveRanchText), findsOneWidget);
        expect(find.text('Inicio').hitTestable(), findsOneWidget);
        expect(find.text('Cuenta y rancho').hitTestable(), findsOneWidget);
        await expectReachable(
          tester,
          find.text(ConnectionStatusView.retryLabel),
        );

        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(noSessionText), findsOneWidget);
        await expectFullyReadable(
          tester,
          find.textContaining('El inicio de sesión aún no está disponible'),
        );
        expect(find.text('Inicio').hitTestable(), findsOneWidget);
      });

      testWidgets('con sesión y nombres largos: sin desbordes', (tester) async {
        setPhoneSurface(tester, scale);
        final session = longNamesSession();
        addTearDown(session.dispose);
        await pumpOviApp(tester, client: offlineClient(), session: session);

        expect(tester.takeException(), isNull);
        expect(find.textContaining('Cuenta: Persona Ficticia'), findsOneWidget);
        expect(
          find.textContaining('Rancho activo: Rancho Ficticio Tres'),
          findsOneWidget,
        );
        await expectReachable(
          tester,
          find.text(ConnectionStatusView.retryLabel),
        );

        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // La última opción de rancho sigue alcanzable y seleccionable.
        final lastRanch = find.text('Rancho Ficticio Dos');
        await expectReachable(tester, lastRanch);
        await tester.tap(lastRanch);
        await tester.pumpAndSettle();
        await unlockTestSession(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Rancho activo: Rancho Ficticio Dos'), findsOneWidget);
        expect((session.state as ActiveSession).activeRanch, ranchTwo);
        expect(find.text('Inicio').hitTestable(), findsOneWidget);
      });

      testWidgets('guías de accesibilidad en ambos destinos', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = longNamesSession();
        addTearDown(session.dispose);
        await pumpOviApp(tester, client: offlineClient(), session: session);

        await expectAccessibilityGuidelines(tester);

        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        await expectAccessibilityGuidelines(tester);

        handle.dispose();
      });
    });
  }

  testWidgets('guías de accesibilidad sin sesión', (tester) async {
    setPhoneSurface(tester, 1.0);
    final handle = tester.ensureSemantics();
    await pumpOviApp(tester, client: offlineClient());
    await expectAccessibilityGuidelines(tester);

    await tester.tap(find.text('Cuenta y rancho'));
    await tester.pumpAndSettle();
    await expectAccessibilityGuidelines(tester);
    handle.dispose();
  });

  testWidgets('la barra de contexto expone su texto a lectores de pantalla', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final session = twoRanchSession()..selectRanch(ranchOne.id);
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);

    expect(find.bySemanticsLabel('Cuenta: Persona Ficticia'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Rancho activo: Rancho Ficticio Uno')),
      matchesSemantics(
        label: 'Rancho activo: Rancho Ficticio Uno',
        isLiveRegion: true,
      ),
    );
    expect(
      tester.getSemantics(find.text('Conexión con el servidor')),
      matchesSemantics(isHeader: true, label: 'Conexión con el servidor'),
    );
    handle.dispose();
  });

  testWidgets('el botón Reintentar mide al menos 48 px lógicos', (
    tester,
  ) async {
    await pumpOviApp(tester, client: offlineClient());
    final size = tester.getSize(
      find.ancestor(
        of: find.text(ConnectionStatusView.retryLabel),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
  });
}
