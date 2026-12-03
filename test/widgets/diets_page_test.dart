// «Perfiles y dietas» (MOB-033) dentro de la aplicación, con un servicio de
// nutrición simulado. Comprueba concesiones, que nada viene marcado, la
// validación profesional con fuente y vigencia visibles, la asignación solo
// de versiones autorizadas y el aviso de condiciones que compiten. Datos
// ficticios; no es una prueba contra OviAPI.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/diets/assign_diet_page.dart';
import 'package:ovimobile/features/diets/diet_models.dart';
import 'package:ovimobile/features/diets/diet_service.dart';
import 'package:ovimobile/features/diets/diets_page.dart';
import 'package:ovimobile/features/diets/profile_review_page.dart';

import '../support/diet_fakes.dart';
import '../support/fixtures.dart';

const viewOnly = {'animals.view', 'nutrition.view'};
const validator = {'animals.view', 'nutrition.view', 'nutrition.validate'};
const manager = {'animals.view', 'nutrition.view', 'nutrition.manage'};

Future<void> openDiets(WidgetTester tester) async {
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
  final entry = find.text(dietsEntryLabel);
  await scrollIntoView(tester, entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(find.byType(DietsPage), findsOneWidget);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await scrollIntoView(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

void main() {
  testWidgets('sin concesiones de nutrición no aparece el acceso', (
    tester,
  ) async {
    await pumpDietApp(
      tester,
      session: dietSession(permissions: const {'animals.view'}),
      service: FakeDietService(),
    );
    await tester.tap(find.text('Animales'));
    await tester.pumpAndSettle();
    expect(find.text(dietsEntryLabel), findsNothing);
  });

  testWidgets('con consulta: ve fuente y vigencia, pero no se le ofrece '
      'validar ni asignar', (tester) async {
    final service = FakeDietService()
      ..profiles = DietListLoaded([profile()])
      ..formulas = DietListLoaded([formula()]);
    await pumpDietApp(
      tester,
      session: dietSession(permissions: viewOnly),
      service: service,
    );
    await openDiets(tester);
    expect(find.text('Asignar por condición'), findsNothing);
    await tapVisible(tester, find.text('Perfil QA aritmético, versión 1'));
    expect(find.byType(ProfileReviewPage), findsOneWidget);
    expect(find.text('Ejemplo sintético del SRS §6.3'), findsOneWidget);
    expect(find.text('Desde 2026-11-01, sin fecha de fin'), findsOneWidget);
    expect(find.text('Validación profesional'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('validar un perfil: nada marcado, motivo y confirmación; '
      'envía versión, motivo y operation_id', (tester) async {
    final service = FakeDietService()..profiles = DietListLoaded([profile()]);
    await pumpDietApp(
      tester,
      session: dietSession(permissions: validator),
      service: service,
    );
    await openDiets(tester);
    await tapVisible(tester, find.text('Perfil QA aritmético, versión 1'));

    final checkbox = find.byType(Checkbox);
    await scrollIntoView(tester, checkbox);
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);

    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Validar esta versión'),
    );
    expect(
      find.text('Marca la casilla para confirmar tu revisión.'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.sendCalls, isEmpty);

    await tapVisible(tester, checkbox);
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo de la validación'),
      'Revisé la fuente sintética del ensayo',
    );
    await tapVisible(tester, find.text('Adjuntar informe PDF'));
    expect(service.reviewPdfs, isEmpty);
    await tapVisible(tester, find.text('Enviar informe PDF'));
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Validar esta versión'),
    );
    expect(inDialog('Fuente: Ejemplo sintético del SRS §6.3'), findsOneWidget);
    await tester.tap(inDialog('Validar esta versión'));
    await tester.pumpAndSettle();

    final call = service.sendCalls.single;
    expect(
      call.path,
      'ranches/${ranchOne.id}/nutrition-profiles/$profileIdQa/validate/',
    );
    expect(call.body['base_version'], 1);
    expect(call.body['motivo'], 'Revisé la fuente sintética del ensayo');
    expect(call.body['evidence_ids'], [service.reviewPdfs.single.fileId]);
    expect(call.body['operation_id'], call.operationId);
    expect(find.text('El servidor registró la validación.'), findsOneWidget);
  });

  testWidgets('sin fuente entregada no se ofrece validar', (tester) async {
    final service = FakeDietService()
      ..profiles = DietListLoaded([profile(profileJson(source: null))]);
    await pumpDietApp(
      tester,
      session: dietSession(permissions: validator),
      service: service,
    );
    await openDiets(tester);
    await tapVisible(tester, find.text('Perfil QA aritmético, versión 1'));
    expect(find.text('No entregada por el servidor'), findsOneWidget);
    await scrollIntoView(tester, find.text('No se puede validar desde aquí.'));
    expect(find.text('No se puede validar desde aquí.'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('una validación en duda queda en «Pendientes de nutrición» y '
      'no se ve con otra cuenta', (tester) async {
    final service = FakeDietService()
      ..profiles = DietListLoaded([profile()])
      ..sendResults.add(unknownSend);
    final session = dietSession(permissions: validator);
    final store = await pumpDietApp(tester, session: session, service: service);
    await openDiets(tester);
    await tapVisible(tester, find.text('Perfil QA aritmético, versión 1'));
    await tapVisible(tester, find.byType(Checkbox));
    await tester.enterText(
      find.widgetWithText(TextField, 'Motivo de la validación'),
      'Motivo ficticio suficiente',
    );
    await tapVisible(tester, find.text('Adjuntar informe PDF'));
    await tapVisible(tester, find.text('Enviar informe PDF'));
    await tapVisible(
      tester,
      find.widgetWithText(FilledButton, 'Validar esta versión'),
    );
    await tester.tap(inDialog('Validar esta versión'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No se sabe si el servidor aplicó la acción.'),
      findsOneWidget,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Pendientes de nutrición'), findsOneWidget);
    expect(find.text('Reintentar'), findsWidgets);
    expect(store.entries, isNotEmpty);

    session.establish(
      account: otherDietAccount,
      memberships: [membership(ranchOne, permissions: validator)],
    );
    await tester.pumpAndSettle();
    await unlockTestSession(tester);
    await openDiets(tester);
    expect(find.text('Pendientes de nutrición'), findsNothing);
  });

  group('asignación', () {
    FakeDietService assignService() {
      final validatedQa = profile(profileJson(status: 'VALIDATED'));
      final other = profile(
        profileJson(
          id: profileIdOther,
          status: 'VALIDATED',
          name: 'Perfil ficticio de otra condición',
          category: 'Otra condición ficticia',
        ),
      );
      return FakeDietService()
        ..profiles = DietListLoaded([validatedQa, other])
        ..formulas = DietListLoaded([
          formula(),
          formula(
            formulaJson(
              id: formulaIdOther,
              name: 'Fórmula ficticia de otra condición',
              profileId: profileIdOther,
            ),
          ),
          formula(
            formulaJson(
              id: formulaIdDraft,
              name: 'Fórmula ficticia en borrador',
              status: 'DRAFT',
            ),
          ),
        ]);
    }

    Future<void> openAssign(
      WidgetTester tester,
      FakeDietService service,
    ) async {
      await pumpDietApp(
        tester,
        session: dietSession(permissions: manager),
        service: service,
      );
      await openDiets(tester);
      await tapVisible(tester, find.text('Asignar por condición'));
      expect(find.byType(AssignDietPage), findsOneWidget);
    }

    Future<void> fill(WidgetTester tester) async {
      for (final (label, text) in [
        ('Cantidad diaria por animal (kg tal como se ofrece)', '1,1'),
        ('Fecha de inicio (AAAA-MM-DD)', '2026-12-02'),
        ('Motivo de la asignación', 'Asignación ficticia de prueba'),
      ]) {
        final field = find.widgetWithText(TextField, label);
        await scrollIntoView(tester, field);
        await tester.enterText(field, text);
        await tester.pump();
      }
    }

    testWidgets('solo versiones autorizadas, nada elegido y la cantidad '
        'vacía', (tester) async {
      await openAssign(tester, assignService());
      expect(find.text('Fórmula ficticia AB, versión 1'), findsOneWidget);
      expect(
        find.text('Fórmula ficticia en borrador, versión 1'),
        findsNothing,
      );
      for (final tile in tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      )) {
        expect(tile.value, isFalse);
      }
      final quantity = find.widgetWithText(
        TextField,
        'Cantidad diaria por animal (kg tal como se ofrece)',
      );
      await scrollIntoView(tester, quantity);
      final kg = tester.widget<TextField>(quantity);
      expect(kg.controller!.text, isEmpty);
    });

    testWidgets('otra condición vigente: advierte que compiten y no envía', (
      tester,
    ) async {
      final service = assignService()
        ..assignments[animalIdOne] = DietListLoaded([assignment()]);
      await openAssign(tester, service);
      await tapVisible(tester, find.text('Fórmula ficticia AB, versión 1'));
      await fill(tester);
      await tapVisible(tester, find.text('Folio OV-001'));
      expect(find.text('Requiere revisión antes de asignar.'), findsOneWidget);
      expect(find.textContaining('compiten'), findsOneWidget);
      await tapVisible(tester, find.text('Revisar y confirmar'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.sendCalls, isEmpty);
    });

    testWidgets('por condición con dos animales: una asignación y un '
        'operation_id por animal; la fila muestra sexo e inventario', (
      tester,
    ) async {
      final service = assignService();
      await openAssign(tester, service);
      await tapVisible(tester, find.text('Fórmula ficticia AB, versión 1'));
      await fill(tester);
      await scrollIntoView(tester, find.text('Folio OV-001'));
      expect(find.textContaining('Hembra'), findsWidgets);
      await tapVisible(tester, find.text('Folio OV-001'));
      await tapVisible(tester, find.text('Folio OV-002'));
      await tapVisible(tester, find.text('Revisar y confirmar'));
      expect(
        inDialog('2 animales, cada uno con su propia asignación:'),
        findsOneWidget,
      );
      await tester.tap(inDialog('Asignar'));
      await tester.pumpAndSettle();
      expect(service.sendCalls, hasLength(2));
      expect(service.sendCalls.map((c) => c.operationId).toSet(), hasLength(2));
      expect(service.sendCalls.map((c) => c.path).toSet(), {
        'ranches/${ranchOne.id}/animals/$animalIdOne/diet-assignments/',
        'ranches/${ranchOne.id}/animals/$animalIdTwo/diet-assignments/',
      });
    });

    testWidgets('dieta de una fórmula fuera de la lista: se consulta esa '
        'versión antes de decir si compite', (tester) async {
      final service = assignService()
        ..assignments[animalIdOne] = DietListLoaded([
          assignment(
            assignmentJson(formulaId: formulaIdDraft, formulaVersion: 7),
          ),
        ])
        ..formulaVersions[versionKey(formulaIdDraft, 7)] = formula(
          formulaJson(
            id: formulaIdDraft,
            version: 7,
            profileId: profileIdOther,
          ),
        );
      await openAssign(tester, service);
      await tapVisible(tester, find.text('Fórmula ficticia AB, versión 1'));
      await fill(tester);
      await tapVisible(tester, find.text('Folio OV-001'));
      expect(service.fetchCalls, [versionKey(formulaIdDraft, 7)]);
      expect(find.textContaining('compiten'), findsOneWidget);
    });

    testWidgets('pendiente de reevaluación: se ve con su cantidad y la nueva '
        'asignación conserva la versión elegida', (tester) async {
      final service = assignService()
        ..assignments[animalIdTwo] = DietListLoaded([
          assignment(
            assignmentJson(
              animalId: animalIdTwo,
              formulaId: formulaIdAb,
              status: 'PENDING_REEVALUATION',
            ),
          ),
        ]);
      await openAssign(tester, service);
      await tapVisible(tester, find.text('Fórmula ficticia AB, versión 1'));
      await fill(tester);
      await tapVisible(tester, find.text('Folio OV-002'));
      expect(find.text('Pendiente de reevaluación'), findsWidgets);
      expect(
        find.text('Cantidad diaria registrada: 0.9 kg tal como se ofrece'),
        findsOneWidget,
      );
      await tapVisible(tester, find.text('Revisar y confirmar'));
      expect(inDialog('Animal: folio OV-002'), findsOneWidget);
      await tester.tap(inDialog('Asignar'));
      await tester.pumpAndSettle();

      final call = service.sendCalls.single;
      expect(
        call.path,
        'ranches/${ranchOne.id}/animals/$animalIdTwo/diet-assignments/',
      );
      expect(call.body, {
        'operation_id': call.operationId,
        'formula_id': formulaIdAb,
        'formula_version': 1,
        'cantidad_diaria_kg': 1.1,
        'fecha_inicio': '2026-12-02',
        'motivo': 'Asignación ficticia de prueba',
      });
      expect(find.text('Folio OV-002: asignación registrada.'), findsOneWidget);
    });
  });
}
