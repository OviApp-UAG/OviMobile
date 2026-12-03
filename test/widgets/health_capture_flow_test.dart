// Captura de sanidad desde la aplicación (MOB-025): «Animales» →
// «Registrar sanidad». Cubre A-17 (lote con exclusión y sin próxima fecha),
// la parte sanitaria de A-18 (el trabajador captura, el retiro lo registra
// el veterinario), la habilitación por concesión, el rechazo completo del
// lote, la captura sin conexión con consulta del acuse antes de reenviar
// (ADR-005) y el aislamiento por cuenta y rancho. Servicio simulado: no es
// una prueba de integración con OviAPI. Datos ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/health/health_capture_page.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_page.dart';
import 'package:ovimobile/features/health/health_service.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/health/health_grants.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/ui/status_views.dart';

import '../support/fixtures.dart';
import '../support/health_fakes.dart';

Future<FakeHealthService> _pump(
  WidgetTester tester, {
  String profile = 'WORKER',
  Set<String> permissions = workerHealthPermissions,
  FakeHealthService? service,
  AnimalService? animalService,
}) async {
  final health = service ?? FakeHealthService();
  final session = healthSession(profile: profile, permissions: permissions);
  addTearDown(session.dispose);
  await pumpHealthApp(
    tester,
    session: session,
    healthService: health,
    animalService: animalService,
  );
  return health;
}

/// Llena el lote de A-17: A y C aplicados, B excluido con su motivo.
Future<void> _fillA17Batch(WidgetTester tester) async {
  await markMember(tester, folioA, applied: true);
  await markMember(tester, folioB, applied: false);
  await enterHealthField(
    tester,
    'Motivo de la exclusión del folio $folioB',
    exclusionReason,
  );
  await markMember(tester, folioC, applied: true);
  await fillHealthData(tester);
}

/// Comprueba que [finder] existe en la vista actual del formulario o de la
/// revisión (que se construye de forma diferida al desplazarse).
Future<void> _expectInForm(WidgetTester tester, Finder finder) async {
  await scrollHealthForm(tester, finder);
  expect(finder, findsOneWidget);
}

/// Deja la pantalla de captura (confirmando la salida si hay datos).
Future<void> _leaveCapture(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
  if (find.text('Salir').evaluate().isNotEmpty) {
    await tester.tap(find.text('Salir'));
    await tester.pumpAndSettle();
  }
  expect(find.byType(HealthCapturePage), findsNothing);
}

/// Primer aviso de estado de la pantalla de captura.
StatusPanel _formPanel(WidgetTester tester) => tester.widget<StatusPanel>(
  find
      .descendant(
        of: find.byType(HealthCapturePage),
        matching: find.byType(StatusPanel),
      )
      .first,
);

void main() {
  group('A-17: lote con exclusión y sin próxima fecha', () {
    testWidgets('nada viene preseleccionado y revisar sin datos muestra los '
        'obligatorios sin enviar', (tester) async {
      final health = await _pump(tester);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      expect(find.text('Aplicación por lote'), findsOneWidget);
      expect(find.text('Aplicados: 0. Excluidos: 0.'), findsOneWidget);
      for (final folio in [folioA, folioB, folioC]) {
        for (final applied in [true, false]) {
          final chip = memberChip(folio, applied: applied);
          await scrollHealthForm(tester, chip);
          expect(chipSelected(tester, chip), isFalse, reason: folio);
        }
      }
      final product = find.byType(DropdownButtonFormField<HealthProductOption>);
      await scrollHealthForm(tester, product);
      expect(
        tester.state<FormFieldState<HealthProductOption>>(product).value,
        isNull,
      );
      for (final label in [
        'Unidad de la cantidad',
        '¿Quién aplicó el producto?',
      ]) {
        final dropdown = find.ancestor(
          of: find.text(label),
          matching: find.byType(DropdownButtonFormField<String>),
        );
        await scrollHealthForm(tester, dropdown);
        expect(
          tester.state<FormFieldState<String>>(dropdown).value,
          isNull,
          reason: label,
        );
      }
      for (final label in [
        'Fecha de la aplicación (AAAA-MM-DD)',
        'Cantidad aplicada',
        'Vía de aplicación',
        'Motivo de la aplicación',
        'Próxima aplicación (opcional)',
      ]) {
        await scrollHealthForm(tester, find.widgetWithText(TextField, label));
        expect(healthFieldText(tester, label), isEmpty, reason: label);
      }

      await tapReview(tester);
      expect(find.text('Revisa antes de confirmar'), findsNothing);
      await _expectInForm(
        tester,
        find.text('Hay datos por corregir. No se envió nada.'),
      );
      for (final message in [
        'Marca al menos un animal al que sí se le aplicó.',
        'Escribe la fecha.',
        'Elige el producto que se aplicó.',
        'Escribe la cantidad aplicada.',
        'Elige la unidad de la cantidad.',
        'Escribe la vía de aplicación.',
        'Escribe el motivo.',
        'Indica quién aplicó el producto.',
      ]) {
        await _expectInForm(tester, find.text(message));
      }
      expect(health.submitCalls, isEmpty);
      expectNoHealthUuidVisible();
    });

    testWidgets('A y C aplicados, B excluido con motivo: la revisión muestra '
        'todo y lo enviado es exactamente eso, sin próxima fecha', (
      tester,
    ) async {
      final health = await _pump(tester);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await _expectInForm(tester, find.text('Aplicados: 2. Excluidos: 1.'));
      expectNoHealthUuidVisible();

      await tapReview(tester);
      expect(find.text('Revisa antes de confirmar'), findsOneWidget);
      expect(health.submitCalls, isEmpty);
      for (final finder in [
        find.text('Se aplicó a 2 animales'),
        find.text('Folio $folioA'),
        find.text('Folio $folioC'),
        find.text('Excluidos: 1 animal'),
        find.text('Folio $folioB. Motivo: $exclusionReason'),
        find.text('A los excluidos no se les registra la aplicación.'),
        find.text(applicationDateText),
        find.text(productLabel(vaccineProduct)),
        find.text('2.5 mL'),
        find.text('Subcutánea'),
        find.text(applicationReason),
        find.text('Persona Aplicadora Ficticia'),
        find.text('${healthAccount.name} (tu cuenta)'),
        find.text('No corresponde otra aplicación.'),
        find.text('Carne: no verificado. Leche: no verificado.'),
        find.text('Es una captura: no queda validada por un profesional.'),
      ]) {
        await _expectInForm(tester, finder);
      }
      expect(find.text('Folio $folioB'), findsNothing);
      expectNoHealthUuidVisible();

      await tapConfirm(tester);
      expect(find.byType(HealthCapturePage), findsNothing);
      final call = health.submitCalls.single;
      expect(call.capture.kind, HealthCaptureKind.batch);
      expect(call.body['animal_ids'], [animalIdOne, animalIdThree]);
      expect(call.body['excluded_animal_ids'], [
        {'animal_id': animalIdTwo, 'motivo': exclusionReason},
      ]);
      expect(call.body.containsKey('proxima_fecha'), isFalse);
      expect(call.body['cantidad'], 2.5);
      expect(call.body['unidad'], 'mL');
      expect(call.body['responsable_id'], applicatorIdOne);
      expect(call.body['producto_id'], productIdVaccine);
      expect(call.body['producto_version'], 2);
      expect(call.body['fecha_efectiva'], applicationDateText);
      expect(call.body.containsKey('retiro_carne_dias'), isFalse);
      expect(call.body.containsKey('retiro_leche_dias'), isFalse);
      expect(call.body['operation_id'], call.operationId);

      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (lote de 2 animales).',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Al animal excluido no se le registró nada.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('no queda validada por un profesional'),
        findsOneWidget,
      );
      expect(find.text('Consultar y reintentar'), findsNothing);
      expectNoHealthUuidVisible();
    });
  });

  group('lista congelada', () {
    testWidgets('lo enviado es lo mostrado; «Corregir» vuelve con lo '
        'capturado y la nueva revisión es lo que viaja', (tester) async {
      final health = await _pump(tester);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await tapReview(tester);
      await _expectInForm(tester, find.text('Se aplicó a 2 animales'));

      final corregir = find.text('Corregir');
      await scrollHealthForm(tester, corregir);
      await tester.tap(corregir);
      await tester.pumpAndSettle();
      expect(find.text('Revisa antes de confirmar'), findsNothing);
      expect(health.submitCalls, isEmpty);
      // Lo capturado sigue ahí.
      for (final (folio, applied) in [
        (folioA, true),
        (folioB, false),
        (folioC, true),
      ]) {
        final chip = memberChip(folio, applied: applied);
        await scrollHealthForm(tester, chip);
        expect(chipSelected(tester, chip), isTrue, reason: folio);
      }
      await scrollHealthForm(
        tester,
        find.widgetWithText(
          TextField,
          'Motivo de la exclusión del folio $folioB',
        ),
      );
      expect(
        healthFieldText(tester, 'Motivo de la exclusión del folio $folioB'),
        exclusionReason,
      );
      await scrollHealthForm(
        tester,
        find.widgetWithText(TextField, 'Cantidad aplicada'),
      );
      expect(healthFieldText(tester, 'Cantidad aplicada'), '2,5');
      await _expectInForm(tester, find.text(productLabel(vaccineProduct)));

      // Se quita C y se cambia la cantidad: la nueva revisión es lo que viaja.
      await markMember(tester, folioC, applied: true);
      await enterHealthField(tester, 'Cantidad aplicada', '3');
      await tapReview(tester);
      await _expectInForm(tester, find.text('Se aplicó a 1 animal'));
      expect(find.text('Folio $folioC'), findsNothing);
      await _expectInForm(tester, find.text('3 mL'));
      await tapConfirm(tester);
      final body = health.submitCalls.single.body;
      expect(body['animal_ids'], [animalIdOne]);
      expect(body['excluded_animal_ids'], [
        {'animal_id': animalIdTwo, 'motivo': exclusionReason},
      ]);
      expect(body['cantidad'], 3);
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (lote de 1 animal).',
        ),
        findsOneWidget,
      );
    });
  });

  group('A-18 (parte sanitaria): retiro y validación profesional', () {
    testWidgets('trabajador con health.capture sin validate_clinical: '
        'captura individual sin campos de retiro y sin afirmar validación', (
      tester,
    ) async {
      final health = await _pump(tester);
      await openHealthPage(tester);
      expect(
        find.text(
          'Captura lo que se aplicó. El periodo de retiro y la validación '
          'clínica los registra el veterinario.',
        ),
        findsOneWidget,
      );
      await openCaptureFromHealth(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await _expectInForm(tester, find.text('Folio $folioA'));
      await _expectInForm(
        tester,
        find.text(
          'Lo registra el veterinario. Esta captura se guarda con retiro no '
          'verificado, que no significa cero días.',
        ),
      );
      expect(
        find.widgetWithText(TextField, 'Retiro para carne (días)'),
        findsNothing,
      );
      expect(
        find.widgetWithText(TextField, 'Retiro para leche (días)'),
        findsNothing,
      );
      await fillHealthData(
        tester,
        responsible: selfApplicatorLabel(healthAccount),
      );
      await tapReview(tester);
      await _expectInForm(tester, find.text('Folio $folioA'));
      await _expectInForm(
        tester,
        find.text('Carne: no verificado. Leche: no verificado.'),
      );
      await _expectInForm(
        tester,
        find.text('Es una captura: no queda validada por un profesional.'),
      );
      await tapConfirm(tester);

      final call = health.submitCalls.single;
      expect(call.capture.kind, HealthCaptureKind.individual);
      expect(
        call.capture.requestPath,
        contains('/animals/$animalIdOne/treatments/'),
      );
      expect(call.body.containsKey('retiro_carne_dias'), isFalse);
      expect(call.body.containsKey('retiro_leche_dias'), isFalse);
      expect(call.body.containsKey('animal_ids'), isFalse);
      expect(call.body['responsable_id'], healthAccount.id);
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (folio $folioA).',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('no queda validada por un profesional'),
        findsOneWidget,
      );
      expectNoHealthUuidVisible();
    });

    for (final profile in ['WORKER', 'PRIVATE_VETERINARIAN', 'OWNER']) {
      testWidgets('con health.validate_clinical ($profile): aparecen los '
          'campos; vacíos no viajan, con valor sí', (tester) async {
        final health = await _pump(
          tester,
          profile: profile,
          permissions: clinicalHealthPermissions,
        );
        await openHealthPage(tester);
        expect(
          find.text(
            'Captura lo que se aplicó. Puedes registrar el periodo de retiro.',
          ),
          findsOneWidget,
        );
        await openCaptureFromHealth(tester, HealthCaptureKind.individual);
        await chooseIndividualAnimal(tester, folioA);
        await fillHealthData(tester);
        await _expectInForm(
          tester,
          find.widgetWithText(TextField, 'Retiro para carne (días)'),
        );
        await _expectInForm(
          tester,
          find.widgetWithText(TextField, 'Retiro para leche (días)'),
        );
        // Vacíos: no viajan.
        await tapReview(tester);
        await _expectInForm(
          tester,
          find.text('Carne: no verificado. Leche: no verificado.'),
        );
        await tapConfirm(tester);
        final empty = health.submitCalls.single.body;
        expect(empty.containsKey('retiro_carne_dias'), isFalse);
        expect(empty.containsKey('retiro_leche_dias'), isFalse);

        // Con valor (incluido el cero explícito): sí viajan.
        await openCaptureFromHealth(tester, HealthCaptureKind.individual);
        await chooseIndividualAnimal(tester, folioA);
        await fillHealthData(tester);
        await enterHealthField(tester, 'Retiro para carne (días)', '0');
        await enterHealthField(tester, 'Retiro para leche (días)', '5');
        await tapReview(tester);
        await _expectInForm(tester, find.text('Carne: 0 días. Leche: 5 días.'));
        await tapConfirm(tester);
        final withValues = health.submitCalls.last.body;
        expect(withValues['retiro_carne_dias'], 0);
        expect(withValues['retiro_leche_dias'], 5);
      });
    }

    testWidgets('el servidor responde 403 al retiro: se muestra el mensaje y '
        'no se afirma que se registró', (tester) async {
      final health = FakeHealthService()..submitResults.add(healthDenied);
      await _pump(
        tester,
        permissions: clinicalHealthPermissions,
        service: health,
      );
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await enterHealthField(tester, 'Retiro para carne (días)', '7');
      await tapReview(tester);
      await tapConfirm(tester);

      expect(health.submitCalls.single.body['retiro_carne_dias'], 7);
      expect(find.byType(HealthCapturePage), findsOneWidget);
      expect(find.text('Revisa antes de confirmar'), findsNothing);
      await _expectInForm(tester, find.text(healthDeniedMessage.title));
      final panel = _formPanel(tester);
      expect(panel.title, healthDeniedMessage.title);
      expect(panel.message, healthDeniedMessage.action);
      expect(find.textContaining('El servidor registró'), findsNothing);

      await _leaveCapture(tester);
      expect(find.textContaining('El servidor registró'), findsNothing);
      expect(find.text('Consultar y reintentar'), findsNothing);
      expect(find.text('Reintentar el envío'), findsNothing);
    });
  });

  group('habilitación por concesión, no por perfil', () {
    testWidgets('desde la ficha conserva folio, consulta cartilla real y '
        'prefiere el animal validado al iniciar la captura', (tester) async {
      final health = FakeHealthService()
        ..treatmentsResult = const HealthTreatmentsLoaded([
          HealthTreatmentRecord(
            effectiveDate: CalendarDate(2026, 11, 20),
            productName: 'Vacuna Ficticia',
            quantity: '2.5',
            unit: 'mL',
            route: 'Subcutánea',
            reason: 'Prevención de campaña anual',
          ),
        ]);
      final animals = healthAnimals();
      final session = healthSession(
        profile: 'WORKER',
        permissions: {
          'animals.view',
          healthCapturePermission,
          healthReadPermission,
        },
      );
      addTearDown(session.dispose);
      await pumpHealthApp(
        tester,
        session: session,
        healthService: health,
        animalService: animals,
      );

      await tester.tap(find.text('Animales'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Folio $folioA'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(healthEntryLabel));
      await tester.pumpAndSettle();

      expect(find.text('Sanidad · $folioA'), findsOneWidget);
      expect(find.text('Vacuna Ficticia · 2.5 mL'), findsOneWidget);
      expect(health.treatmentCalls.single.animalId, animalIdOne);
      expect(health.treatmentCalls.single.ranchId, ranchOne.id);

      await tester.tap(find.text('Aplicación individual'));
      await tester.pumpAndSettle();
      expect(find.text('Folio $folioA'), findsOneWidget);
      expect(animals.listCalls.last.folio, folioA);
      expect(animals.listCalls.last.ranchId, ranchOne.id);
      expectNoHealthUuidVisible();

      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);
      expect(health.submitCalls.single.capture.animal?.id, animalIdOne);
      expect(health.treatmentCalls, hasLength(2));
    });

    testWidgets('health.read permite cartilla desde ficha sin conceder '
        'captura', (tester) async {
      final health = FakeHealthService();
      final session = healthSession(
        profile: 'WORKER',
        permissions: {'animals.view', healthReadPermission},
      );
      addTearDown(session.dispose);
      await pumpHealthApp(tester, session: session, healthService: health);

      await tester.tap(find.text('Animales'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Folio $folioA'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver historial sanitario'));
      await tester.pumpAndSettle();

      expect(find.text('Sin aplicaciones registradas.'), findsOneWidget);
      expect(find.text('Aplicación individual'), findsNothing);
      expect(health.treatmentCalls.single.animalId, animalIdOne);
    });

    testWidgets('un dueño sin health.capture no ve «Registrar sanidad»', (
      tester,
    ) async {
      await _pump(
        tester,
        profile: 'OWNER',
        permissions: const {'animals.view', 'animals.create'},
      );
      await tester.tap(find.text('Animales'));
      await tester.pumpAndSettle();
      expect(find.text('Animales de ${ranchOne.name}'), findsOneWidget);
      expect(find.text(healthEntryLabel), findsNothing);
    });

    testWidgets('un trabajador con health.capture sí lo ve', (tester) async {
      await _pump(tester);
      await openHealthPage(tester);
      expect(find.text('Sanidad de ${ranchOne.name}'), findsOneWidget);
      expect(find.text('Aplicación individual'), findsOneWidget);
      expect(find.text('Aplicación por lote'), findsOneWidget);
    });
  });

  group('rechazo completo del lote', () {
    testWidgets('400 con animal_ids[1]: vuelve al formulario con el error, '
        'no queda pendiente y dice que no se registró nada', (tester) async {
      final health = FakeHealthService()
        ..submitResults.add(
          healthRejectedFrom(
            message: 'Captura no válida.',
            details: const [
              ApiErrorDetail(
                field: 'animal_ids[1]',
                code: 'INVALID',
                message: 'Un animal ficticio del lote ya no está activo.',
              ),
            ],
          ),
        );
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      expect(find.byType(HealthCapturePage), findsOneWidget);
      expect(find.text('Revisa antes de confirmar'), findsNothing);
      await _expectInForm(
        tester,
        find.text('El servidor rechazó la captura. No se registró nada.'),
      );
      await _expectInForm(
        tester,
        find.text('Un animal ficticio del lote ya no está activo.'),
      );
      // Lo capturado se conserva para corregirlo.
      final chip = memberChip(folioC, applied: true);
      await scrollHealthForm(tester, chip);
      expect(chipSelected(tester, chip), isTrue);
      expectNoHealthUuidVisible();

      await _leaveCapture(tester);
      expect(find.text('Consultar y reintentar'), findsNothing);
      expect(find.text('Reintentar el envío'), findsNothing);
      expect(find.textContaining('El servidor registró'), findsNothing);
      expect(health.submitCalls, hasLength(1));
    });

    testWidgets('409 STATE_CONFLICT: mensaje sin decir cuál animal', (
      tester,
    ) async {
      final health = FakeHealthService()
        ..submitResults.add(healthStateConflict);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      expect(find.byType(HealthCapturePage), findsOneWidget);
      await _expectInForm(tester, find.text(healthStateConflictMessage.title));
      final panel = _formPanel(tester);
      expect(panel.title, healthStateConflictMessage.title);
      expect(panel.message, healthStateConflictMessage.action);
      for (final folio in [folioA, folioB, folioC]) {
        expect(panel.title, isNot(contains(folio)));
        expect(panel.message, isNot(contains(folio)));
      }
      expect(find.textContaining('El servidor registró'), findsNothing);
      await _leaveCapture(tester);
      expect(find.text('Consultar y reintentar'), findsNothing);
    });
  });

  group('sin conexión', () {
    testWidgets('el envío falla por transporte: queda pendiente con su '
        'resumen; «Consultar y reintentar» consulta el acuse antes de '
        'reenviar la misma operación', (tester) async {
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      expect(find.byType(HealthCapturePage), findsNothing);
      expect(find.byType(HealthPage), findsOneWidget);
      expect(
        find.text(
          'En dispositivo. No sabemos si el servidor registró la captura (folio $folioA).',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Vacuna Ficticia Clostridial, 2.5 mL, vía Subcutánea, el '
          '$applicationDateText. Aplicó: Persona Aplicadora Ficticia.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('al reintentar se consulta primero'),
        findsOneWidget,
      );
      expect(
        find.textContaining('El servidor registró la aplicación'),
        findsNothing,
      );
      expectNoHealthUuidVisible();

      health.lookupResults.add(const ReceiptAbsent());
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(health.order, ['submit', 'lookup', 'submit']);
      expect(health.lookupCalls, [health.submitCalls[0].operationId]);
      expect(
        health.submitCalls[1].operationId,
        health.submitCalls[0].operationId,
      );
      expect(
        health.submitCalls[1].encodedBody,
        health.submitCalls[0].encodedBody,
      );
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (folio $folioA).',
        ),
        findsOneWidget,
      );
      expect(find.text('Consultar y reintentar'), findsNothing);
      expectNoHealthUuidVisible();
    });

    testWidgets('acuse confirmado al consultar: termina sin reenviar', (
      tester,
    ) async {
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await tapReview(tester);
      await tapConfirm(tester);
      expect(
        find.text(
          'En dispositivo. No sabemos si el servidor registró la captura (lote de 2 animales).',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Se aplicó a: $folioA, $folioC.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Excluidos: $folioB ($exclusionReason).'),
        findsOneWidget,
      );

      health.lookupResults.add(
        healthReceipt(health.submitCalls.single.operationId),
      );
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(health.order, ['submit', 'lookup']);
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (lote de 2 animales).',
        ),
        findsOneWidget,
      );
    });

    testWidgets('consulta fallida: la captura se conserva y no se reenvía', (
      tester,
    ) async {
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      health.lookupResults.add(
        ReceiptLookupFailed(
          problem: ReceiptLookupProblem.unavailable,
          message: healthLostResponse.message,
        ),
      );
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(health.order, ['submit', 'lookup']);
      expect(
        find.text(
          'En dispositivo. No sabemos si el servidor registró la captura (folio $folioA).',
        ),
        findsOneWidget,
      );
      expect(find.text('Consultar y reintentar'), findsOneWidget);
    });
  });

  group('aislamiento por cuenta y rancho en pantalla', () {
    testWidgets('una pendiente del rancho uno no se ve con el rancho dos ni '
        'con otra cuenta; al volver reaparece', (tester) async {
      final session = SessionController()
        ..establish(
          account: healthAccount,
          memberships: [
            membership(
              ranchOne,
              profile: 'WORKER',
              permissions: workerHealthPermissions,
            ),
            membership(
              ranchTwo,
              profile: 'WORKER',
              permissions: workerHealthPermissions,
            ),
          ],
          activeRanchId: ranchOne.id,
        );
      addTearDown(session.dispose);
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await pumpHealthApp(tester, session: session, healthService: health);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);
      final pendingTitle = find.text(
        'En dispositivo. No sabemos si el servidor registró la captura (folio $folioA).',
      );
      expect(pendingTitle, findsOneWidget);

      session.selectRanch(ranchTwo.id);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.byType(HealthPage), findsNothing);
      await unlockTestSession(tester);
      await openHealthPage(tester);
      expect(find.text('Sanidad de ${ranchTwo.name}'), findsOneWidget);
      expect(pendingTitle, findsNothing);
      expect(find.textContaining(folioA), findsNothing);
      expect(find.text('Consultar y reintentar'), findsNothing);

      session.selectRanch(ranchOne.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openHealthPage(tester);
      expect(pendingTitle, findsOneWidget);

      session.establish(
        account: otherHealthAccount,
        memberships: [
          membership(
            ranchOne,
            profile: 'WORKER',
            permissions: workerHealthPermissions,
          ),
        ],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      await openHealthPage(tester);
      expect(find.text('Sanidad de ${ranchOne.name}'), findsOneWidget);
      expect(pendingTitle, findsNothing);
      expect(find.textContaining(folioA), findsNothing);

      session.establish(
        account: healthAccount,
        memberships: [
          membership(
            ranchOne,
            profile: 'WORKER',
            permissions: workerHealthPermissions,
          ),
        ],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openHealthPage(tester);
      expect(pendingTitle, findsOneWidget);
      expect(health.submitCalls, hasLength(1));
      expect(health.lookupCalls, isEmpty);
    });
  });

  group('unidad y vía del producto', () {
    testWidgets('al cambiar de producto, una unidad que ya no se ofrece '
        'queda sin elegir y nunca se elige otra sola', (tester) async {
      final health = await _pump(tester);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseHealthOption(
        tester,
        'Producto aplicado',
        productLabel(vialProduct),
      );
      await _expectInForm(
        tester,
        find.textContaining('La aplicación debe capturarse con esa unidad'),
      );
      // La unidad del producto, fuera de la lista inicial, se ofrece.
      await chooseHealthOption(tester, 'Unidad de la cantidad', 'frasco');
      final unit = find.ancestor(
        of: find.text('Unidad de la cantidad'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await scrollHealthForm(tester, unit);
      expect(tester.state<FormFieldState<String>>(unit).value, 'frasco');

      await chooseHealthOption(
        tester,
        'Producto aplicado',
        productLabel(vaccineProduct),
      );
      await scrollHealthForm(tester, unit);
      expect(tester.state<FormFieldState<String>>(unit).value, isNull);

      // Una unidad que sí se ofrece se conserva al cambiar de producto.
      await chooseHealthOption(tester, 'Unidad de la cantidad', 'mL');
      await chooseHealthOption(
        tester,
        'Producto aplicado',
        productLabel(dewormerProduct),
      );
      await scrollHealthForm(tester, unit);
      expect(tester.state<FormFieldState<String>>(unit).value, 'mL');
      expect(health.submitCalls, isEmpty);
    });

    testWidgets('unidad o vía distintas de las del producto: error en su '
        'campo y no pasa a la revisión', (tester) async {
      final health = await _pump(tester);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester, unit: 'mg', route: 'Intramuscular');
      await tapReview(tester);
      expect(find.text('Revisa antes de confirmar'), findsNothing);
      await _expectInForm(
        tester,
        find.textContaining('La unidad no corresponde a la del producto (mL).'),
      );
      await _expectInForm(
        tester,
        find.textContaining(
          'La vía no corresponde a la registrada para el producto '
          '(Subcutánea).',
        ),
      );
      expect(health.submitCalls, isEmpty);
    });
  });

  group('capturas que terminan sin aplicarse tras estar pendientes', () {
    testWidgets('acuse REJECTED tras la duda: queda en «Sanidad» con lo '
        'confirmado hasta descartarlo, aun al salir y volver', (tester) async {
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.batch);
      await _fillA17Batch(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      health.lookupResults.add(
        healthReceipt(
          health.submitCalls.single.operationId,
          status: ApiReceiptStatus.rejected,
          resourceId: null,
          error: const ReceiptError(
            code: 'STATE_CONFLICT',
            message: 'Mensaje ficticio conservado en el acuse.',
            details: [],
          ),
        ),
      );
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(health.order, ['submit', 'lookup']);

      Future<void> expectClosedVisible() async {
        expect(
          find.text('Rechazado. ${healthStateConflictMessage.title}'),
          findsOneWidget,
        );
        for (final text in [
          'Lo que confirmaste:',
          'Vacuna Ficticia Clostridial, 2.5 mL, vía Subcutánea',
          'Aplicó: Persona Aplicadora Ficticia.',
          'Se aplicó a: $folioA, $folioC.',
          'Excluidos: $folioB ($exclusionReason).',
        ]) {
          expect(find.textContaining(text), findsOneWidget, reason: text);
        }
        expect(find.text('Descartar este aviso'), findsOneWidget);
        expect(find.textContaining('Confirmado.'), findsNothing);
        expect(find.text('Consultar y reintentar'), findsNothing);
        expectNoHealthUuidVisible();
      }

      await expectClosedVisible();
      // Sale de «Sanidad» y vuelve: sigue ahí.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(HealthPage), findsNothing);
      final entry = find.text(healthEntryLabel);
      await scrollIntoView(tester, entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await expectClosedVisible();

      await tester.tap(find.text('Descartar este aviso'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Rechazado.'), findsNothing);
      expect(find.text('Descartar este aviso'), findsNothing);
      expect(health.submitCalls, hasLength(1));
    });
  });

  group('concesión retirada con capturas sin resolver', () {
    testWidgets('sin health.capture sigue viendo el acceso y la pendiente, '
        'pero no puede capturar otra', (tester) async {
      final session = healthSession();
      addTearDown(session.dispose);
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await pumpHealthApp(tester, session: session, healthService: health);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);
      final pendingTitle = find.text(
        'En dispositivo. No sabemos si el servidor registró la captura '
        '(folio $folioA).',
      );
      expect(pendingTitle, findsOneWidget);

      session.establish(
        account: healthAccount,
        memberships: [
          membership(
            ranchOne,
            profile: 'WORKER',
            permissions: const {'animals.view'},
          ),
        ],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await tester.tap(find.text('Animales'));
      await tester.pumpAndSettle();
      expect(find.text(healthEntryLabel), findsNothing);
      final entry = find.text(healthPendingEntryLabel);
      await scrollIntoView(tester, entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(pendingTitle, findsOneWidget);
      expect(find.text('Consultar y reintentar'), findsOneWidget);
      expect(
        find.text('Tu vínculo con este rancho no incluye capturar sanidad.'),
        findsOneWidget,
      );
      expect(find.text('Aplicación individual'), findsNothing);
      expect(find.text('Aplicación por lote'), findsNothing);

      // Aun sin la concesión, se resuelve la que ya confirmó.
      health.lookupResults.add(
        healthReceipt(health.submitCalls.single.operationId),
      );
      await tester.tap(find.text('Consultar y reintentar'));
      await tester.pumpAndSettle();
      expect(health.order, ['submit', 'lookup']);
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (folio $folioA).',
        ),
        findsOneWidget,
      );
    });

    testWidgets('sin health.capture y sin capturas sin resolver: no hay '
        'acceso', (tester) async {
      await _pump(tester, permissions: const {'animals.view'});
      await tester.tap(find.text('Animales'));
      await tester.pumpAndSettle();
      expect(find.text(healthEntryLabel), findsNothing);
      expect(find.text(healthPendingEntryLabel), findsNothing);
    });
  });

  group('doble toque', () {
    testWidgets('dos toques seguidos en «Consultar y reintentar» no lanzan ni '
        'hacen dos consultas', (tester) async {
      final health = FakeHealthService()..submitResults.add(healthLostResponse);
      await _pump(tester, service: health);
      await openHealthCapture(tester, HealthCaptureKind.individual);
      await chooseIndividualAnimal(tester, folioA);
      await fillHealthData(tester);
      await tapReview(tester);
      await tapConfirm(tester);

      final lookup = Completer<ReceiptLookupResult>();
      health.pendingLookup = lookup;
      final button = find.text('Consultar y reintentar');
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(health.lookupCalls, hasLength(1));
      expect(
        find.textContaining('Consultando si la captura (folio $folioA)'),
        findsOneWidget,
      );

      lookup.complete(healthReceipt(health.submitCalls.single.operationId));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(health.order, ['submit', 'lookup']);
      expect(
        find.text(
          'Confirmado. El servidor registró la aplicación (folio $folioA).',
        ),
        findsOneWidget,
      );
    });
  });
}
