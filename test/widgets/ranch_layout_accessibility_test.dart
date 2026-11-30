// «Crear rancho» y «Cuenta y rancho» a 360 px lógicos con texto escalado y
// guías de accesibilidad (RNF-01 y RNF-09).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/navigation/account_only_shell.dart';
import 'package:ovimobile/pages/account_ranch_page.dart';
import 'package:ovimobile/ranches/create_ranch_page.dart';
import 'package:ovimobile/ranches/ranch_change_notices.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/fixtures.dart';
import '../support/ranch_fakes.dart';
import 'layout_accessibility_test.dart'
    show
        expectAccessibilityGuidelines,
        expectReachable,
        offlineClient,
        setPhoneSurface,
        textScales;

Finder accountCreateButton() => find.ancestor(
  of: find.text('Crear rancho'),
  matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
);

Future<void> openForm(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho'));
  await tester.pumpAndSettle();
  await expectReachable(tester, accountCreateButton());
  await tester.tap(accountCreateButton());
  await tester.pumpAndSettle();
  expect(find.byType(CreateRanchPage), findsOneWidget);
}

void main() {
  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('formulario sin desbordes y botón alcanzable', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final session = longNamesSession();
        addTearDown(session.dispose);
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          ranchService: FakeRanchService(),
        );
        await openForm(tester);
        expect(tester.takeException(), isNull);
        await expectReachable(tester, createRanchSubmit());

        // Con todos los mensajes de error a la vista tampoco se desborda.
        await tester.tap(createRanchSubmit());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Escribe el nombre del rancho.'), findsOneWidget);
        await expectReachable(tester, createRanchSubmit());
        expect(tester.takeException(), isNull);
      });

      testWidgets('cuenta y rancho con avisos del alta sin desbordes', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = longNamesSession();
        addTearDown(session.dispose);
        final service = FakeRanchService()
          ..results.add(
            createdFrom(draftNamed(newRanchName), possibleCoincidence: true),
          );
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          ranchService: service,
          sessionNavigation: ownerAuthorizedSessionNavigation(session),
        );
        await openForm(tester);
        await fillRequired(tester);
        await expectReachable(tester, createRanchSubmit());
        await tester.tap(createRanchSubmit());
        await tester.pumpAndSettle();

        // El alta bloquea la sesión; la página de bloqueo tampoco se
        // desborda.
        expect(find.text('Sesión bloqueada'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await unlockTestSession(tester);

        // Confirmación y advertencia de coincidencia en el inicio.
        expect(tester.takeException(), isNull);
        expect(
          find.text('Rancho creado. Ahora trabajas en $newRanchName.'),
          findsOneWidget,
        );
        await scrollTo(tester, find.text(coincidenceTitle));
        expect(find.text(coincidenceTitle), findsOneWidget);
        await scrollTo(tester, find.text(ranchChangeNoticeDismissLabel));
        expect(
          find.text(ranchChangeNoticeDismissLabel).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Inicio').hitTestable(), findsOneWidget);
        expect(find.text('Cuenta y rancho').hitTestable(), findsOneWidget);
        await expectAccessibilityGuidelines(tester);

        await tester.tap(find.text(ranchChangeNoticeDismissLabel));
        await tester.pumpAndSettle();
        expect(find.text(coincidenceTitle), findsNothing);
        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountRanchPage), findsOneWidget);
        await expectReachable(tester, accountCreateButton());
        expect(tester.takeException(), isNull);
        handle.dispose();
      });

      testWidgets('área de cuenta sin vínculos: sin desbordes, con las guías '
          'de accesibilidad y «Crear rancho» alcanzable', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = SessionController()
          ..establish(account: longAccount, memberships: const []);
        addTearDown(session.dispose);
        final service = FakeRanchService()
          ..results.add(
            const RanchCreationFailed(
              message: UserMessage(
                title: 'El servidor de OviApp tardó demasiado en responder.',
                action: 'Intenta de nuevo en unos minutos.',
              ),
              kind: RanchCreationFailureKind.outcomeUnknown,
            ),
          );
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          ranchService: service,
        );

        expect(find.byType(AccountOnlyShell), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectReachable(tester, accountCreateButton());
        await expectAccessibilityGuidelines(tester);

        // Con el aviso del alta en duda tampoco se desborda.
        await tester.tap(accountCreateButton());
        await tester.pumpAndSettle();
        await fillRequired(tester);
        await expectReachable(tester, createRanchSubmit());
        await tester.tap(createRanchSubmit());
        await tester.pumpAndSettle();
        expect(find.text(outcomeUnknownTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Salir'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salir'));
        await tester.pumpAndSettle();
        expect(find.byType(AccountOnlyShell), findsOneWidget);
        await scrollTo(tester, find.text(pendingCreationTitle));
        expect(find.text(pendingCreationTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectReachable(tester, find.text(pendingCreationAction));
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });

      testWidgets('alta en duda: formulario congelado y aviso de «Cuenta y '
          'rancho» sin desbordes y con las guías de accesibilidad', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = longNamesSession();
        addTearDown(session.dispose);
        final service = FakeRanchService()
          ..results.add(
            const RanchCreationFailed(
              message: UserMessage(
                title: 'El servidor de OviApp tardó demasiado en responder.',
                action: 'Intenta de nuevo en unos minutos.',
              ),
              kind: RanchCreationFailureKind.outcomeUnknown,
              supportReference: 'req-ficticia-360',
            ),
          );
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          ranchService: service,
        );
        await openForm(tester);
        await fillRequired(
          tester,
          name:
              'Rancho Ficticio con un Nombre Muy Largo que Debe Envolver '
              'sin Romper la Pantalla',
        );
        await expectReachable(tester, createRanchSubmit());
        await tester.tap(createRanchSubmit());
        await tester.pumpAndSettle();

        // Formulario congelado.
        expect(tester.takeException(), isNull);
        expect(find.text(outcomeUnknownTitle), findsOneWidget);
        await expectReachable(tester, createRanchSubmit());
        expect(find.text(retrySubmitLabel), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);

        // El diálogo de salida tampoco se desborda.
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('Salir'));
        await tester.pumpAndSettle();
        expect(find.text('Salir').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Salir'));
        await tester.pumpAndSettle();

        // Aviso persistente en «Cuenta y rancho», arriba de la lista.
        expect(find.byType(AccountRanchPage), findsOneWidget);
        expect(tester.takeException(), isNull);
        await scrollTo(tester, find.text(pendingCreationTitle));
        expect(find.text(pendingCreationTitle), findsOneWidget);
        await expectReachable(tester, find.text(pendingCreationAction));
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });

      for (final (label, results, formTitle, accountTitle) in [
        (
          'tiempo agotado y luego 403',
          [
            const RanchCreationFailed(
              message: UserMessage(
                title: 'El servidor de OviApp tardó demasiado en responder.',
                action: 'Intenta de nuevo en unos minutos.',
              ),
              kind: RanchCreationFailureKind.outcomeUnknown,
            ),
            RanchCreationFailed(
              message: describeErrorCode('PERMISSION_DENIED'),
              kind: RanchCreationFailureKind.knownRejection,
              supportReference: 'req-ficticia-403',
            ),
          ],
          outcomeUnknownTitle,
          pendingCreationTitle,
        ),
        (
          '429 en el primer envío',
          [
            RanchCreationFailed(
              message: describeErrorCode('RATE_LIMITED'),
              kind: RanchCreationFailureKind.retryLater,
              supportReference: 'req-ficticia-429',
            ),
          ],
          notProcessedTitle,
          pendingNotProcessedTitle,
        ),
      ]) {
        testWidgets('alta conservada ($label): formulario y aviso sin '
            'desbordes y con las guías de accesibilidad', (tester) async {
          setPhoneSurface(tester, scale);
          final handle = tester.ensureSemantics();
          final session = longNamesSession();
          addTearDown(session.dispose);
          final service = FakeRanchService()..results.addAll(results);
          await pumpOviApp(
            tester,
            client: offlineClient(),
            session: session,
            ranchService: service,
          );
          await openForm(tester);
          await fillRequired(tester);
          for (var i = 0; i < results.length; i++) {
            await expectReachable(tester, createRanchSubmit());
            await tester.tap(createRanchSubmit());
            await tester.pumpAndSettle();
          }

          expect(tester.takeException(), isNull);
          expect(find.text(formTitle), findsOneWidget);
          expect(find.text(retrySubmitLabel), findsOneWidget);
          await expectReachable(tester, createRanchSubmit());
          expect(tester.takeException(), isNull);
          await expectAccessibilityGuidelines(tester);

          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('Salir'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Salir'));
          await tester.pumpAndSettle();

          await scrollTo(tester, find.text(accountTitle));
          expect(find.text(accountTitle), findsOneWidget);
          await expectReachable(tester, find.text(pendingCreationAction));
          expect(tester.takeException(), isNull);
          await expectAccessibilityGuidelines(tester);
          handle.dispose();
        });
      }

      testWidgets('guías de accesibilidad en la página y el formulario', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = longNamesSession();
        addTearDown(session.dispose);
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          ranchService: FakeRanchService(),
        );
        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        await expectAccessibilityGuidelines(tester);

        await openForm(tester);
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });
    });
  }

  testWidgets('el botón principal del formulario mide al menos 48 px', (
    tester,
  ) async {
    final session = longNamesSession();
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      ranchService: FakeRanchService(),
    );
    await openForm(tester);
    await expectReachable(tester, createRanchSubmit());
    final size = tester.getSize(createRanchSubmit());
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
  });
}
