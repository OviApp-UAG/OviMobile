// «Animales», la ficha y «Registrar animal» a 360 px lógicos con texto
// escalado y guías de accesibilidad (RNF-01 y RNF-09).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/animals/animal_record_page.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/animals_page.dart';
import 'package:ovimobile/features/animals/register_animal_page.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';
import 'layout_accessibility_test.dart'
    show
        expectAccessibilityGuidelines,
        expectReachable,
        offlineClient,
        setPhoneSurface,
        textScales;

Finder registerButton() => find.ancestor(
  of: find.text(registerAnimalLabel),
  matching: find.byWidgetPredicate((w) => w is FilledButton),
);

FakeAnimalService serviceWithAnimals() => FakeAnimalService()
  ..animals[ranchOne.id] = [
    animalRecord(
      folio: 'OV-00000000000000001',
      quality: 'EVIDENCE_PENDING',
      evidence: const [],
      missing: [missingJson('peso_actual_kg')],
      extra: {
        'madre': {
          'tipo': 'UNKNOWN',
          'certeza': 'DECLARED',
          'motivo': 'Comprada sin registro de la madre en el lugar de origen',
        },
        'padre': null,
      },
    ),
    animalRecord(
      id: animalIdTwo,
      folio: 'OV-002',
      estimate: const {
        'edad_anios': 3,
        'edad_meses': 11,
        'fecha_estimacion': '2026-11-01',
      },
    ),
  ];

Future<void> pumpAnimalsTab(
  WidgetTester tester,
  FakeAnimalService service,
) async {
  final session = animalSession();
  addTearDown(session.dispose);
  await pumpOviApp(
    tester,
    client: offlineClient(),
    session: session,
    animalService: service,
  );
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('lista con aviso de alta en duda: sin desbordes, destinos '
          'alcanzables y guías de accesibilidad', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final service = serviceWithAnimals()
          ..registerResults.add(
            const AnimalRegistrationFailed(
              message: UserMessageFixture.timeout,
              kind: AnimalRegistrationFailureKind.outcomeUnknown,
              supportReference: 'req-ficticia-360',
            ),
          );
        await pumpAnimalsTab(tester, service);
        expect(tester.takeException(), isNull);
        expect(find.text('Inicio').hitTestable(), findsOneWidget);
        expect(find.text('Animales').hitTestable(), findsOneWidget);
        expect(find.text('Cuenta y rancho').hitTestable(), findsOneWidget);
        await expectReachable(tester, find.text('Folio OV-002'));
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);

        // Alta en duda: formulario congelado sin desbordes.
        await scrollIntoView(tester, registerButton());
        await tester.tap(registerButton());
        await tester.pumpAndSettle();
        await fillCompleteForm(tester, folio: 'OV-00000000000000099');
        await expectReachable(tester, registerSubmit());
        await tester.tap(registerSubmit());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
        await expectReachable(tester, registerSubmit());
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Salir'));
        await tester.pumpAndSettle();
        expect(find.text('Salir').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Salir'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text(pendingAnimalTitle('OV-00000000000000099')),
          findsOneWidget,
        );
        await scrollIntoView(tester, find.text('Reintentar'));
        expect(find.text('Reintentar').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        expectNoFixtureUuidVisible();
        handle.dispose();
      });

      testWidgets('formulario con todos los errores sin desbordes y botón '
          'alcanzable', (tester) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        await pumpAnimalsTab(tester, FakeAnimalService());
        await expectReachable(tester, registerButton());
        await tester.tap(registerButton());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);

        await expectReachable(tester, registerSubmit());
        await tester.tap(registerSubmit());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Revisa los datos marcados.'), findsOneWidget);
        await expectReachable(tester, registerSubmit());
        expect(tester.takeException(), isNull);

        // Con secciones abiertas y sus motivos tampoco se desborda.
        await chooseAnimalOption(tester, 'Sexo', 'No determinado');
        await chooseAnimalOption(
          tester,
          '¿Qué se sabe del nacimiento?',
          'Edad aproximada en años y meses',
        );
        await chooseAnimalOption(tester, 'Madre', 'Animal de este rancho');
        await chooseAnimalOption(tester, 'Padre', 'Sin capturar por ahora');
        expect(tester.takeException(), isNull);
        await expectReachable(tester, find.text('Buscar madre'));
        await expectReachable(tester, registerSubmit());
        expect(tester.takeException(), isNull);
        final ownerConfirmation = find.widgetWithText(
          CheckboxListTile,
          'Soy el propietario de este animal',
        );
        await tester.scrollUntilVisible(
          ownerConfirmation,
          -120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(ownerConfirmation).height,
          greaterThanOrEqualTo(48),
        );
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });

      testWidgets('trabajador habilitado en un rancho de nombre largo: '
          'propietario, datos enviados y consulta fallida sin desbordes', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = animalSession(profile: 'WORKER', ranch: ranchLong);
        addTearDown(session.dispose);
        final service = FakeAnimalService()..loseNextResponse = true;
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          animalService: service,
        );
        await tester.tap(find.text('Animales'));
        await tester.pumpAndSettle();
        await scrollIntoView(tester, registerButton());
        await tester.tap(registerButton());
        await tester.pumpAndSettle();
        await fillCompleteForm(
          tester,
          ownerLabel: ownerOfRanchLabel(ranchLong.name),
        );
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        await expectReachable(tester, registerSubmit());
        await tester.tap(registerSubmit());
        await tester.pumpAndSettle();
        expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
        expect(tester.takeException(), isNull);

        // La consulta del acuse falla: aviso más largo, sin desbordes.
        service.lookupResults.add(animalLookupUnavailable);
        await expectReachable(tester, registerSubmit());
        await tester.tap(registerSubmit());
        await tester.pumpAndSettle();
        expect(service.registerCalls, hasLength(1));
        expect(
          find.textContaining(
            'No se pudo consultar si el animal ya se registró.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await expectReachable(
          tester,
          find.text('Dueño oficial de ${ranchLong.name}'),
        );
        await expectReachable(tester, registerSubmit());
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        expectNoFixtureUuidVisible();
        handle.dispose();
      });

      testWidgets('sin referencia del propietario: aviso sin desbordes', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        final session = animalSession(profile: 'WORKER', ranch: ranchLong);
        addTearDown(session.dispose);
        final service = FakeAnimalService()
          ..ownerReference = const OwnerReferenceWithheld(
            supportReference: 'req-ficticia-360',
          );
        await pumpOviApp(
          tester,
          client: offlineClient(),
          session: session,
          animalService: service,
        );
        await tester.tap(find.text('Animales'));
        await tester.pumpAndSettle();
        await scrollIntoView(tester, registerButton());
        await tester.tap(registerButton());
        await tester.pumpAndSettle();
        expect(find.text(ownerReferenceWithheldTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        handle.dispose();
      });

      testWidgets('ficha con faltantes y edad aproximada sin desbordes', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final handle = tester.ensureSemantics();
        await pumpAnimalsTab(tester, serviceWithAnimals());
        await expectReachable(tester, find.text('Folio OV-00000000000000001'));
        await tester.tap(find.text('Folio OV-00000000000000001'));
        await tester.pumpAndSettle();
        expect(find.byType(AnimalRecordPage), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectReachable(
          tester,
          find.textContaining('Madre: Desconocida'),
        );
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        expectNoFixtureUuidVisible();

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await scrollIntoView(tester, find.text('Folio OV-002'));
        await tester.tap(find.text('Folio OV-002'));
        await tester.pumpAndSettle();
        await expectReachable(
          tester,
          find.textContaining('Edad aproximada hoy'),
        );
        expect(tester.takeException(), isNull);
        handle.dispose();
      });
    });
  }

  testWidgets('el botón de alta y el principal del formulario miden al menos '
      '48 px', (tester) async {
    final session = animalSession();
    addTearDown(session.dispose);
    await pumpOviApp(
      tester,
      session: session,
      animalService: FakeAnimalService(),
    );
    await tester.tap(find.text('Animales'));
    await tester.pumpAndSettle();
    await expectReachable(tester, registerButton());
    expect(tester.getSize(registerButton()).height, greaterThanOrEqualTo(48));
    await tester.tap(registerButton());
    await tester.pumpAndSettle();
    await expectReachable(tester, registerSubmit());
    expect(tester.getSize(registerSubmit()).height, greaterThanOrEqualTo(48));
  });
}
