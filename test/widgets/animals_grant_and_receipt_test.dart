// Devolución del PR de MOB-010:
// - RF-05: el alta se ofrece según la concesión `animals.create` del vínculo
//   activo, no según el perfil. Un trabajador habilitado registra en su
//   rancho, otro sin el permiso no, y el permiso no se hereda al cambiar de
//   rancho.
// - ADR-005, «Reintentos»: un alta en duda consulta primero su acuse; si el
//   servidor ya registró el animal, se recupera su ficha sin otro envío, y
//   si la consulta falla el pendiente se conserva.
// Servicio simulado: no es una prueba de integración con OviAPI. El doble
// entrega por omisión la referencia del propietario a una cuenta que no es
// dueña: es el contrato propuesto a API-016 (`official_owner_id` en `GET
// R/`), no lo que OviAPI responde hoy a un trabajador; ese caso es la
// prueba «el servidor no entrega la referencia del propietario».

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_record_page.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/animals_page.dart';
import 'package:ovimobile/features/animals/register_animal_page.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';

const _view = {'animals.view'};
const _capture = {'animals.view', 'animals.create'};

Future<void> _openAnimals(WidgetTester tester) async {
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
}

Finder _registerButton() => find.ancestor(
  of: find.text(registerAnimalLabel),
  matching: find.byWidgetPredicate((w) => w is FilledButton),
);

Future<void> _openRegisterForm(WidgetTester tester) async {
  await scrollIntoView(tester, _registerButton());
  await tester.tap(_registerButton());
  await tester.pumpAndSettle();
  expect(find.byType(RegisterAnimalPage), findsOneWidget);
}

Future<FakeAnimalService> _pump(
  WidgetTester tester, {
  FakeAnimalService? service,
  String profile = 'WORKER',
  Set<String> permissions = _capture,
}) async {
  final fake = service ?? FakeAnimalService();
  final session = animalSession(profile: profile, permissions: permissions);
  addTearDown(session.dispose);
  await pumpOviApp(tester, session: session, animalService: fake);
  await _openAnimals(tester);
  return fake;
}

/// Deja un alta en duda cuyo animal el servidor sí registró, y vuelve a la
/// lista de «Animales».
Future<void> _loseResponseAndLeave(
  WidgetTester tester,
  FakeAnimalService service,
) async {
  service.loseNextResponse = true;
  await _openRegisterForm(tester);
  await fillCompleteForm(tester);
  await tapRegisterSubmit(tester);
  expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
  expect(service.registerCalls, hasLength(1));
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Salir'));
  await tester.pumpAndSettle();
  expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
}

void main() {
  group('Alta según la concesión (RF-05)', () {
    testWidgets('trabajador habilitado en su rancho: registra con el dueño '
        'oficial como propietario y él como responsable', (tester) async {
      final service = await _pump(tester);
      expect(_registerButton(), findsOneWidget);

      await _openRegisterForm(tester);
      expect(service.ownerReferenceCalls, [ranchOne.id]);
      // No se confirma a sí mismo: no es dueño.
      expect(find.text('Soy el propietario de este animal'), findsNothing);
      await fillCompleteForm(
        tester,
        ownerLabel: ownerOfRanchLabel(ranchOne.name),
      );
      await tapRegisterSubmit(tester);

      final call = service.registerCalls.single;
      expect(call.ranchId, ranchOne.id);
      expect(call.draft.ownerId, officialOwnerIdFixture);
      expect(call.responsibleId, fakeAccount.id);
      final body = call.draft.toJson(
        operationId: call.operationId,
        responsibleId: call.responsibleId,
      );
      expect(body['propietario_id'], officialOwnerIdFixture);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
      expectNoFixtureUuidVisible();
    });

    testWidgets('trabajador habilitado: sin confirmar al propietario no se '
        'envía y nada viene preseleccionado', (tester) async {
      final service = await _pump(tester);
      await _openRegisterForm(tester);
      final owner = find.widgetWithText(
        CheckboxListTile,
        ownerOfRanchLabel(ranchOne.name),
      );
      await scrollIntoView(tester, owner);
      expect(tester.widget<CheckboxListTile>(owner).value, isFalse);
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, isEmpty);
      await scrollIntoView(tester, owner);
      expect(
        find.text('Confirma quién es el propietario del animal.'),
        findsOneWidget,
      );
    });

    testWidgets('trabajador sin el permiso de alta: no se ofrece', (
      tester,
    ) async {
      final service = await _pump(tester, permissions: _view);
      expect(find.text(registerAnimalLabel), findsNothing);
      expect(service.ownerReferenceCalls, isEmpty);
      expect(service.registerCalls, isEmpty);
    });

    testWidgets('el permiso no se hereda al cambiar de rancho: habilitado en '
        'uno, sin alta en el otro, y de vuelta', (tester) async {
      final session = SessionController()
        ..establish(
          account: fakeAccount,
          memberships: [
            membership(ranchOne, profile: 'WORKER', permissions: _capture),
            membership(ranchTwo, profile: 'WORKER', permissions: _view),
          ],
          activeRanchId: ranchOne.id,
        );
      addTearDown(session.dispose);
      final service = FakeAnimalService();
      await pumpOviApp(tester, session: session, animalService: service);
      await _openAnimals(tester);
      expect(_registerButton(), findsOneWidget);

      session.selectRanch(ranchTwo.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await _openAnimals(tester);
      expect(find.text('Animales de ${ranchTwo.name}'), findsOneWidget);
      expect(find.text(registerAnimalLabel), findsNothing);

      session.selectRanch(ranchOne.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await _openAnimals(tester);
      expect(_registerButton(), findsOneWidget);
      await _openRegisterForm(tester);
      // La referencia del propietario se pide para el rancho activo.
      expect(service.ownerReferenceCalls, [ranchOne.id]);
    });

    testWidgets('dueño en un rancho y trabajador habilitado en otro: en cada '
        'uno el propietario es el que corresponde', (tester) async {
      final session = SessionController()
        ..establish(
          account: fakeAccount,
          memberships: [
            membership(ranchOne, permissions: _capture),
            membership(ranchTwo, profile: 'WORKER', permissions: _capture),
          ],
          activeRanchId: ranchOne.id,
        );
      addTearDown(session.dispose);
      final service = FakeAnimalService();
      await pumpOviApp(tester, session: session, animalService: service);
      await _openAnimals(tester);
      await _openRegisterForm(tester);
      expect(service.ownerReferenceCalls, isEmpty);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      expect(service.registerCalls.single.draft.ownerId, fakeAccount.id);

      session.selectRanch(ranchTwo.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await _openAnimals(tester);
      await _openRegisterForm(tester);
      expect(service.ownerReferenceCalls, [ranchTwo.id]);
      await fillCompleteForm(
        tester,
        folio: 'OV-020',
        ownerLabel: ownerOfRanchLabel(ranchTwo.name),
      );
      await tapRegisterSubmit(tester);
      final second = service.registerCalls.last;
      expect(second.ranchId, ranchTwo.id);
      expect(second.draft.ownerId, officialOwnerIdFixture);
      expect(second.responsibleId, fakeAccount.id);
    });

    testWidgets('el servidor no entrega la referencia del propietario: se '
        'explica, no hay formulario y no se envía nada', (tester) async {
      final service = FakeAnimalService()
        ..ownerReference = const OwnerReferenceWithheld(
          supportReference: 'req-ficticia-rancho',
        );
      await _pump(tester, service: service);
      await _openRegisterForm(tester);
      expect(find.text(ownerReferenceWithheldTitle), findsOneWidget);
      expect(
        find.text('Referencia para soporte: req-ficticia-rancho'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(registerSubmit(), findsNothing);
      expect(service.registerCalls, isEmpty);
      expectNoFixtureUuidVisible();
      // Sin datos capturados, salir no pide confirmación.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterAnimalPage), findsNothing);
    });

    testWidgets('la consulta del propietario falla: error con «Reintentar» y '
        'luego el formulario', (tester) async {
      final service = FakeAnimalService()
        ..ownerReference = const OwnerReferenceFailed(
          message: UserMessageFixture.timeout,
          supportReference: 'req-ficticia-rancho',
        );
      await _pump(tester, service: service);
      await _openRegisterForm(tester);
      expect(find.text(UserMessageFixture.timeout.title), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      service.ownerReference = const OwnerReferenceLoaded(
        officialOwnerIdFixture,
      );
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(service.ownerReferenceCalls, hasLength(2));
      expect(find.widgetWithText(TextField, 'Folio'), findsOneWidget);
    });

    testWidgets('trabajador que retoma un alta rechazada cuando el servidor '
        'ya no entrega la referencia: no hay formulario ni envío con la '
        'referencia anterior', (tester) async {
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service);
      await _openRegisterForm(tester);
      await fillCompleteForm(
        tester,
        ownerLabel: ownerOfRanchLabel(ranchOne.name),
      );
      await tapRegisterSubmit(tester);
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      // Al retomarla, el servidor ya no entrega la referencia y el acuse
      // dice que el alta se rechazó por un dato.
      service.ownerReference = const OwnerReferenceWithheld();
      service.lookupResults.add(
        animalReceipt(
          service.registerCalls.single.operationId,
          resourceId: null,
          status: ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'VALIDATION_ERROR',
            message: 'Los datos no son válidos.',
            details: [],
          ),
        ),
      );
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(
        find.text('El animal no se registró. Revisa los datos.'),
        findsOneWidget,
      );
      expect(find.text(ownerReferenceWithheldTitle), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(registerSubmit(), findsNothing);
      expectNoFixtureUuidVisible();
    });

    testWidgets('trabajador que corrige un alta rechazada cuando el dueño '
        'oficial cambió: la confirmación del propietario se pide de nuevo', (
      tester,
    ) async {
      const otherOwner = '5e6f7081-0002-4e5f-9a61-000000000041';
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service);
      await _openRegisterForm(tester);
      await fillCompleteForm(
        tester,
        ownerLabel: ownerOfRanchLabel(ranchOne.name),
      );
      await tapRegisterSubmit(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      service.ownerReference = const OwnerReferenceLoaded(otherOwner);
      service.lookupResults.add(
        animalReceipt(
          service.registerCalls.single.operationId,
          resourceId: null,
          status: ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'VALIDATION_ERROR',
            message: 'Los datos no son válidos.',
            details: [],
          ),
        ),
      );
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);

      final owner = find.widgetWithText(
        CheckboxListTile,
        ownerOfRanchLabel(ranchOne.name),
      );
      await scrollIntoView(tester, owner);
      expect(tester.widget<CheckboxListTile>(owner).value, isFalse);
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(1));

      await scrollIntoView(tester, owner);
      await tester.tap(owner);
      await tester.pump();
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(2));
      expect(service.registerCalls.last.draft.ownerId, otherOwner);
      expect(
        service.registerCalls.last.operationId,
        isNot(service.registerCalls.first.operationId),
      );
    });

    testWidgets('alta en duda de un trabajador: los datos enviados nombran '
        'al dueño oficial, sin identificadores', (tester) async {
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service);
      await _openRegisterForm(tester);
      await fillCompleteForm(
        tester,
        ownerLabel: ownerOfRanchLabel(ranchOne.name),
      );
      await tapRegisterSubmit(tester);
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      await scrollIntoView(
        tester,
        find.text('Dueño oficial de ${ranchOne.name}'),
      );
      expect(find.textContaining('Tu cuenta:'), findsNothing);
      expectNoFixtureUuidVisible();
    });
  });

  group('Acuse antes de reenviar (ADR-005)', () {
    testWidgets('el servidor registró el animal y la respuesta se perdió: al '
        'retomar se recupera la ficha del acuse, sin otro envío', (
      tester,
    ) async {
      final service = await _pump(tester, profile: 'OWNER');
      await _loseResponseAndLeave(tester, service);
      // El aviso dice que primero se consulta.
      expect(
        find.textContaining('Toca «Reintentar» para consultarlo'),
        findsOneWidget,
      );

      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('primero se consulta al servidor'),
        findsOneWidget,
      );
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(service.lookupCalls, [service.registerCalls.single.operationId]);
      expect(service.order, ['register', 'lookup', 'detail']);
      expect(service.animals[ranchOne.id], hasLength(1));
      expect(find.byType(RegisterAnimalPage), findsNothing);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);

      // La ficha recuperada se puede abrir desde el aviso.
      await tester.tap(find.text('Ver ficha'));
      await tester.pumpAndSettle();
      expect(find.byType(AnimalRecordPage), findsOneWidget);
      expect(find.textContaining('OV-010'), findsWidgets);
      expectNoFixtureUuidVisible();
    });

    testWidgets('la consulta del acuse falla: no se envía nada, se dice que '
        'no se pudo consultar y el pendiente se conserva', (tester) async {
      final service = await _pump(tester, profile: 'OWNER');
      await _loseResponseAndLeave(tester, service);
      service.lookupResults.add(animalLookupUnavailable);

      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(service.lookupCalls, hasLength(1));
      expect(service.detailCalls, isEmpty);
      // Sigue congelado, sin afirmar que no se registró.
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      expect(
        find.textContaining(
          'No se pudo consultar si el animal ya se registró.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('No se envió nada de nuevo'), findsOneWidget);
      expect(
        find.text('Referencia para soporte: req-ficticia-acuse'),
        findsOneWidget,
      );
      expect(find.textContaining('no se registró'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(animalRetrySubmitLabel), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
      expect(
        find.textContaining(
          'No se pudo consultar si el animal ya se registró.',
        ),
        findsOneWidget,
      );

      // Cuando la consulta responde, se resuelve con la misma alta.
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(1));
      expect(service.lookupCalls, hasLength(2));
      await scrollIntoView(
        tester,
        find.text('Animal registrado con folio OV-010.'),
      );
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
    });

    testWidgets('sin acuse (404): se reenvía la misma operación', (
      tester,
    ) async {
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service, profile: 'OWNER');
      await _openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);

      await tapRegisterSubmit(tester);
      expect(service.order, ['register', 'lookup', 'register']);
      expect(
        service.registerCalls[1].operationId,
        service.registerCalls[0].operationId,
      );
      expect(
        service.registerCalls[1].draft,
        same(service.registerCalls[0].draft),
      );
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
    });

    testWidgets('acuse confirmado y la ficha no carga: se confirma el alta '
        'sin pedir captura nueva', (tester) async {
      final service = await _pump(tester, profile: 'OWNER');
      await _loseResponseAndLeave(tester, service);
      service.detailResult = const AnimalDetailFailed(
        message: UserMessageFixture.timeout,
      );
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      await scrollIntoView(
        tester,
        find.text('El servidor confirmó el alta del folio OV-010.'),
      );
      expect(
        find.text('El servidor confirmó el alta del folio OV-010.'),
        findsOneWidget,
      );
      expect(find.textContaining('no lo captures de nuevo'), findsOneWidget);
      expect(find.text('Ver ficha'), findsNothing);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
    });

    testWidgets('acuse rechazado por un dato: el formulario vuelve a ser '
        'editable con el mensaje en su dato', (tester) async {
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service, profile: 'OWNER');
      await _openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      service.lookupResults.add(
        animalReceipt(
          service.registerCalls.single.operationId,
          resourceId: null,
          status: ApiReceiptStatus.rejected,
          error: const ReceiptError(
            code: 'VALIDATION_ERROR',
            message: 'Los datos no son válidos.',
            details: [
              ApiErrorDetail(
                field: 'fecha_ingreso',
                code: 'invalid',
                message: 'La fecha no puede ser futura.',
              ),
            ],
          ),
        ),
      );
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(
        find.text('El animal no se registró. Revisa los datos.'),
        findsOneWidget,
      );
      await scrollIntoView(
        tester,
        find.widgetWithText(TextField, 'Fecha de ingreso'),
      );
      expect(find.text('La fecha no puede ser futura.'), findsOneWidget);
      expect(find.text(registerAnimalLabel), findsWidgets);
    });

    testWidgets('acuse en conflicto: solo lectura con «Volver a la lista», '
        'sin afirmar si el animal existe', (tester) async {
      final service = FakeAnimalService()..registerResults.add(lostResponse);
      await _pump(tester, service: service, profile: 'OWNER');
      await _openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      service.lookupResults.add(
        animalReceipt(
          service.registerCalls.single.operationId,
          resourceId: null,
          status: ApiReceiptStatus.conflict,
          error: const ReceiptError(
            code: 'STATE_CONFLICT',
            message: 'Ficticio.',
            details: [],
          ),
        ),
      );
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(
        find.text(describeErrorCode('STATE_CONFLICT').title),
        findsOneWidget,
      );
      expect(find.text(animalBackToListLabel), findsOneWidget);
      expect(find.text(animalRetrySubmitLabel), findsNothing);
      expect(find.textContaining('no se registró'), findsNothing);
    });

    testWidgets('mientras se consulta el acuse el botón dice '
        '«Consultando…»; mientras se reenvía tras un 404, «Enviando…»', (
      tester,
    ) async {
      final service = _SlowLookupService()..registerResults.add(lostResponse);
      await _pump(tester, service: service, profile: 'OWNER');
      await _openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);

      // Sin acuse: tras la consulta se reenvía, y ese envío queda en vuelo.
      service.lookupResults.add(const ReceiptAbsent());
      final resend = Completer<AnimalRegistrationResult>();
      service.pendingRegistration = resend;
      await scrollIntoView(tester, registerSubmit());
      await tester.tap(registerSubmit());
      await tester.pump();
      expect(find.text(animalConsultingLabel), findsOneWidget);
      expect(find.text('Enviando…'), findsNothing);
      expect(service.registerCalls, hasLength(1));

      service.release();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump();
      expect(service.registerCalls, hasLength(2));
      expect(find.text('Enviando…'), findsOneWidget);
      expect(find.text(animalConsultingLabel), findsNothing);

      resend.complete(
        AnimalRegistered(
          animal: registeredFrom(service.registerCalls.last.draft),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RegisterAnimalPage), findsNothing);
    });

    testWidgets('acuse confirmado sin animal: se confirma el alta sin '
        'afirmar por qué falta la ficha', (tester) async {
      final service = await _pump(tester, profile: 'OWNER');
      await _loseResponseAndLeave(tester, service);
      service.lookupResults.add(
        animalReceipt(
          service.registerCalls.single.operationId,
          resourceId: null,
        ),
      );
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await tapRegisterSubmit(tester);

      expect(service.registerCalls, hasLength(1));
      expect(service.detailCalls, isEmpty);
      await scrollIntoView(
        tester,
        find.text('El servidor confirmó el alta del folio OV-010.'),
      );
      expect(
        find.textContaining('El servidor no indicó cuál es su ficha'),
        findsOneWidget,
      );
      expect(find.textContaining('ya no puede consultar'), findsNothing);
    });

    testWidgets('mientras se consulta, el botón dice «Consultando…»', (
      tester,
    ) async {
      final service = _SlowLookupService()..registerResults.add(lostResponse);
      await _pump(tester, service: service, profile: 'OWNER');
      await _openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);

      await scrollIntoView(tester, registerSubmit());
      await tester.tap(registerSubmit());
      await tester.pump();
      expect(find.text('Consultando…'), findsOneWidget);
      expect(service.registerCalls, hasLength(1));
      service.release();
      await tester.pumpAndSettle();
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
    });
  });
}

/// Servicio cuya consulta del acuse espera hasta [release].
class _SlowLookupService extends FakeAnimalService {
  void Function()? _release;

  void release() => _release?.call();

  @override
  Future<ReceiptLookupResult> lookupRegistration(String operationId) async {
    final gate = Future<void>(() {});
    var open = false;
    _release = () => open = true;
    while (!open) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await gate;
    return super.lookupRegistration(operationId);
  }
}
