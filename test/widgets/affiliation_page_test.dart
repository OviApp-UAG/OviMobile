// Afiliación del rancho activo: estado, fechas, datos compartidos, solicitud
// de afiliación y solicitud de baja (MOB-009; RF-02, RF-03 y RF-07;
// REGLAS_DE_NEGOCIO 2.4 y 7.1; A-02 y A-15; ADR-004 y ADR-005).
//
// El servidor de esta función (API-013) todavía no está integrado: todas las
// pruebas usan un servicio simulado con datos ficticios.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/affiliations/affiliation_models.dart';
import 'package:ovimobile/affiliations/affiliation_page.dart';
import 'package:ovimobile/affiliations/affiliation_scope.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/affiliations/affiliation_texts.dart';
import 'package:ovimobile/affiliations/pending_affiliation_writes.dart';
import 'package:ovimobile/affiliations/request_affiliation_page.dart';
import 'package:ovimobile/affiliations/withdraw_affiliation_page.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

import '../support/affiliation_fakes.dart';
import '../support/fixtures.dart';
import '../support/pending_intent_fakes.dart';
import 'layout_accessibility_test.dart'
    show
        expectAccessibilityGuidelines,
        expectReachable,
        setPhoneSurface,
        textScales;

const Set<String> _ownerGrants = {
  'ranch.read',
  affiliationRequestGrant,
  affiliationWithdrawalGrant,
};

/// Sesión con el rancho uno activo y las concesiones [permissions] en él.
SessionController affiliationSession({
  String profile = 'OWNER',
  Set<String> permissions = _ownerGrants,
}) => SessionController()
  ..establish(
    account: fakeAccount,
    memberships: [
      membership(ranchOne, profile: profile, permissions: permissions),
      membership(ranchTwo, profile: 'WORKER', permissions: {'ranch.read'}),
    ],
    activeRanchId: ranchOne.id,
  );

/// Botón (de cualquier tipo) con la etiqueta [label].
Finder button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
);

/// Lleva a la vista el primer elemento de [finder] en la lista principal,
/// que construye sus hijos conforme se desplaza.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  while (finder.evaluate().isEmpty &&
      position.pixels < position.maxScrollExtent) {
    position.jumpTo(
      (position.pixels + 200).clamp(0, position.maxScrollExtent).toDouble(),
    );
    await tester.pump();
  }
  expect(finder, findsWidgets);
  await Scrollable.ensureVisible(finder.evaluate().first, alignment: 0.5);
  await tester.pump();
}

Future<void> expectShown(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  expect(finder, findsWidgets);
}

Future<void> openAffiliation(WidgetTester tester) async {
  await tester.tap(find.text('Cuenta y rancho'));
  await tester.pumpAndSettle();
  await reveal(tester, button(openAffiliationAction));
  await tester.tap(button(openAffiliationAction));
  await tester.pumpAndSettle();
  expect(find.byType(AffiliationPage), findsOneWidget);
}

/// Monta la aplicación con sesión y abre la afiliación del rancho activo.
Future<SessionController> pumpAffiliation(
  WidgetTester tester,
  FakeAffiliationService service, {
  SessionController? session,
  String? termsVersion = testTermsVersion,
  MemoryPendingIntentStore? store,
}) async {
  final controller = session ?? affiliationSession();
  addTearDown(controller.dispose);
  await pumpOviApp(
    tester,
    session: controller,
    affiliationService: service,
    affiliationTermsVersion: termsVersion,
    pendingIntentStore: store,
  );
  await openAffiliation(tester);
  return controller;
}

Future<void> openRequestForm(WidgetTester tester) async {
  await reveal(tester, button(requestAffiliationAction));
  await tester.tap(button(requestAffiliationAction));
  await tester.pumpAndSettle();
  expect(find.byType(RequestAffiliationPage), findsOneWidget);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Elige la asociación uno, acepta las condiciones y envía.
Future<void> fillAndSubmitRequest(
  WidgetTester tester, {
  bool shareHealth = false,
}) async {
  await tapVisible(tester, find.text(associationOne.name));
  if (shareHealth) {
    await tapVisible(
      tester,
      find.text('Compartir ${SharedSection.health.label}'),
    );
  }
  await tapVisible(tester, find.textContaining('Acepto las condiciones'));
  await tapVisible(tester, button(submitAffiliationRequestAction));
}

Future<void> openWithdrawalForm(WidgetTester tester) async {
  await reveal(tester, button(requestWithdrawalAction));
  await tester.tap(button(requestWithdrawalAction));
  await tester.pumpAndSettle();
  expect(find.byType(WithdrawAffiliationPage), findsOneWidget);
}

const String _reason = 'Motivo ficticio para pedir la baja del rancho.';

Future<void> submitWithdrawal(
  WidgetTester tester, {
  String reason = _reason,
  bool confirm = true,
}) async {
  await tester.enterText(find.widgetWithText(TextField, 'Motivo'), reason);
  await tester.pump();
  await tapVisible(tester, button(submitWithdrawalAction));
  if (find.byType(AlertDialog).evaluate().isEmpty) {
    return;
  }
  await tester.tap(
    find.text(confirm ? confirmWithdrawalAction : 'No, regresar'),
  );
  await tester.pumpAndSettle();
}

AffiliationRecord activeAffiliation({
  List<String> sharedSections = institutionalCodes,
  int version = 2,
}) => affiliationRecord(
  version: version,
  status: AffiliationStatus.active,
  sharedSections: sharedSections,
  activeFrom: DateTime.utc(2026, 11, 4, 18, 30),
);

ReceiptFound receipt(String operationId, ApiReceiptStatus status) =>
    ReceiptFound(
      receipt: ApiReceipt(
        operationId: operationId,
        status: status,
        receivedAt: DateTime.utc(2026, 11, 27, 18),
        resourceId: null,
        resourceVersion: null,
      ),
    );

/// Reloj de prueba que se puede adelantar.
final class _ManualClock implements MonotonicClock {
  Duration elapsed = Duration.zero;

  @override
  MonotonicReading read() => MonotonicReading(elapsed, 'fixture');
}

/// Avanza cuadros con una espera en curso (el indicador de carga no deja
/// que la interfaz se asiente).
Future<void> pumpBusy(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  group('Entrada desde «Cuenta y rancho»', () {
    testWidgets('con rancho activo y servicio se ofrece ver la afiliación', (
      tester,
    ) async {
      final service = FakeAffiliationService();
      await pumpAffiliation(tester, service);
      expect(service.listCalls, [ranchOne.id]);
      expect(find.text('Afiliación de ${ranchOne.name}'), findsOneWidget);
      // El rancho activo sigue a la vista en la pantalla nueva (regla 2.1).
      expect(find.text('Rancho activo: ${ranchOne.name}'), findsOneWidget);
    });

    testWidgets('sin rancho activo no se ofrece', (tester) async {
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        affiliationService: FakeAffiliationService(),
      );
      await tester.tap(find.text('Cuenta y rancho'));
      await tester.pumpAndSettle();
      expect(find.text(openAffiliationAction), findsNothing);
    });

    testWidgets('sin servidor configurado no se ofrece', (tester) async {
      final session = affiliationSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        config: const ApiNotConfigured(),
      );
      await tester.tap(find.text('Cuenta y rancho'));
      await tester.pumpAndSettle();
      expect(find.text(openAffiliationAction), findsNothing);
    });
  });

  group('Estado y fechas', () {
    testWidgets('sin afiliación: lo dice y explica que el rancho opera igual', (
      tester,
    ) async {
      await pumpAffiliation(tester, FakeAffiliationService());
      expect(
        find.text('Este rancho no está afiliado a ninguna asociación.'),
        findsOneWidget,
      );
      await expectShown(tester, find.text(affiliationDoesNotBlockText));
      await expectShown(tester, find.text(noAutomaticVetAccessText));
      await expectShown(tester, find.text(birthsWhileAffiliatedText));
      await expectShown(tester, find.text(archiveAfterLeavingText));
      await expectShown(tester, find.text(birthsAfterLeavingText));
      await expectShown(tester, find.text(withdrawalProcessText));
    });

    testWidgets('solicitud pendiente: no bloquea operar y muestra qué se '
        'compartiría', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(
            status: AffiliationStatus.pending,
            sharedSections: [...institutionalCodes, 'HEALTH'],
          ),
        ];
      await pumpAffiliation(tester, service);
      await expectShown(tester, find.text(associationOne.name));
      expect(find.text('Estado: Solicitud pendiente'), findsOneWidget);
      expect(
        find.text('Solicitada el 2 de noviembre de 2026, 10:00 h'),
        findsOneWidget,
      );
      await expectShown(
        tester,
        find.text('Datos que se compartirán si la asociación acepta'),
      );
      await expectShown(tester, find.text('• Consulta clínica (sanidad)'));
      await expectShown(
        tester,
        find.textContaining('no te impide administrarlo ni capturar'),
      );
      // Pendiente no es afiliación vigente: se puede pedir a otra asociación.
      await expectShown(tester, button(requestAffiliationAction));
      expect(find.text(requestWithdrawalAction), findsNothing);
    });

    testWidgets('solicitud no aceptada: queda en el historial y se puede '
        'pedir otra', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(status: AffiliationStatus.rejected),
        ];
      await pumpAffiliation(tester, service);
      expect(
        find.text('Este rancho no está afiliado a ninguna asociación.'),
        findsOneWidget,
      );
      await expectShown(tester, find.text('Historial'));
      await expectShown(tester, find.text('Estado: Solicitud no aceptada'));
      await expectShown(tester, button(requestAffiliationAction));
    });

    testWidgets('afiliación activa: fechas, datos compartidos y regla de '
        'nacimientos', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service);
      await expectShown(tester, find.text('Estado: Afiliación activa'));
      await expectShown(
        tester,
        find.text('Activa desde el 4 de noviembre de 2026, 12:30 h'),
      );
      await expectShown(tester, find.text('Datos que se comparten'));
      for (final section in SharedSection.institutional) {
        await expectShown(tester, find.text('• ${section.label}'));
      }
      expect(find.text('• Finanzas'), findsNothing);
      await expectShown(
        tester,
        find.textContaining('se corrigen con una solicitud a la asociación'),
      );
      await expectShown(tester, find.text(affiliationTimeZoneNote));
      // A lo sumo una afiliación vigente: no se ofrece pedir otra.
      await expectShown(tester, find.text(singleAffiliationText));
      expect(find.text(requestAffiliationAction), findsNothing);
      await expectShown(tester, button(requestWithdrawalAction));
    });

    testWidgets('salida en curso: se muestra con su fecha límite, no como '
        'terminada ni como afiliación normal', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(
            version: 3,
            status: AffiliationStatus.withdrawalPending,
            activeFrom: DateTime.utc(2026, 11, 4, 18, 30),
            withdrawalRequestedAt: DateTime.utc(2026, 11, 28, 5, 30),
            withdrawalDueAt: DateTime.utc(2026, 12, 5, 6),
          ),
        ];
      await pumpAffiliation(tester, service);
      await expectShown(tester, find.text('Estado: Salida en curso'));
      expect(find.text('Estado: Afiliación activa'), findsNothing);
      expect(find.text('Estado: Afiliación terminada'), findsNothing);
      await expectShown(
        tester,
        find.text('Baja solicitada el 27 de noviembre de 2026, 23:30 h'),
      );
      await expectShown(
        tester,
        find.text(
          'La salida surte efecto a más tardar el 5 de diciembre de 2026, '
          '00:00 h',
        ),
      );
      await expectShown(
        tester,
        find.textContaining('Hasta entonces la afiliación sigue vigente'),
      );
      // Ni otra baja ni otra afiliación mientras la salida está en curso.
      expect(find.text(requestWithdrawalAction), findsNothing);
      expect(find.text(requestAffiliationAction), findsNothing);
      await expectShown(tester, find.text(singleAffiliationText));
    });

    testWidgets('afiliación terminada: alcance histórico y nueva solicitud', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(
            version: 4,
            status: AffiliationStatus.ended,
            activeFrom: DateTime.utc(2026, 11, 4, 18, 30),
            withdrawalRequestedAt: DateTime.utc(2026, 11, 20, 18),
            endedAt: DateTime.utc(2026, 11, 24, 17),
          ),
        ];
      await pumpAffiliation(tester, service);
      await expectShown(tester, find.text('Estado: Afiliación terminada'));
      await expectShown(
        tester,
        find.text('Terminó el 24 de noviembre de 2026, 11:00 h'),
      );
      await expectShown(tester, find.text('Datos que se compartieron'));
      await expectShown(
        tester,
        find.textContaining('deja de recibir hechos nuevos'),
      );
      await expectShown(tester, button(requestAffiliationAction));
    });

    testWidgets('un estado desconocido no se trata como afiliación vigente', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(
            status: AffiliationStatus.unrecognized,
            statusCode: 'SUSPENDED',
          ),
        ];
      await pumpAffiliation(tester, service);
      await expectShown(
        tester,
        find.text('Estado: Estado que esta versión no reconoce'),
      );
      expect(find.text('Estado: Afiliación activa'), findsNothing);
      expect(find.text(requestWithdrawalAction), findsNothing);
      // Tampoco se da por pasado ni se dice que el rancho no está afiliado.
      expect(find.text('Historial'), findsNothing);
      expect(
        find.text('Este rancho no está afiliado a ninguna asociación.'),
        findsNothing,
      );
    });

    testWidgets('sin el nombre de la asociación no se muestra su '
        'identificador', (tester) async {
      final service = FakeAffiliationService()
        ..directoryFailure = const AssociationListFailed(
          message: UserMessage(title: 'Fallo ficticio.', action: 'Reintenta.'),
        )
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service);
      await expectShown(tester, find.text(unknownAssociationName));
      expect(find.textContaining(associationOneId), findsNothing);
      expect(find.textContaining(affiliationOneId), findsNothing);
    });

    testWidgets('el servidor niega la consulta: lo dice y no ofrece acciones', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..listFailure = const AffiliationListFailed(
          message: UserMessage(
            title: 'Tu cuenta no puede consultar la afiliación de este rancho.',
            action: 'Pide el permiso a un dueño.',
          ),
          problem: AffiliationReadProblem.permissionDenied,
        );
      await pumpAffiliation(tester, service);
      expect(
        find.text('Tu cuenta no puede consultar la afiliación de este rancho.'),
        findsOneWidget,
      );
      expect(find.text(requestAffiliationAction), findsNothing);
      expect(find.text(requestWithdrawalAction), findsNothing);
      // Las reglas siguen a la vista aunque no haya estado que mostrar.
      await expectShown(tester, find.text(noAutomaticVetAccessText));
    });

    testWidgets('si la consulta falla se puede reintentar', (tester) async {
      final service = FakeAffiliationService()
        ..listFailure = const AffiliationListFailed(
          message: UserMessage(
            title: 'No fue posible comunicarse con el servidor de OviApp.',
            action: 'Revisa tu conexión.',
          ),
        );
      await pumpAffiliation(tester, service);
      expect(
        find.text('No fue posible comunicarse con el servidor de OviApp.'),
        findsOneWidget,
      );
      service
        ..listFailure = null
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await tester.tap(button('Reintentar'));
      await tester.pumpAndSettle();
      await expectShown(tester, find.text('Estado: Afiliación activa'));
      expect(service.listCalls, [ranchOne.id, ranchOne.id]);
    });

    testWidgets('lee todas las páginas del historial', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          for (var i = 0; i < affiliationHistoryPageSize; i++)
            affiliationRecord(
              id: '0f000000-0000-4000-8000-${(100 + i).toString().padLeft(12, '0')}',
              status: AffiliationStatus.rejected,
              requestedAt: DateTime.utc(
                2026,
                11,
                20,
              ).subtract(Duration(hours: i)),
            ),
          // La vigente está en la segunda página.
          activeAffiliation(),
        ];
      await pumpAffiliation(tester, service);
      expect(service.listCalls, [ranchOne.id, ranchOne.id]);
      expect(find.text('Estado: Afiliación activa'), findsOneWidget);
      expect(find.text(requestAffiliationAction), findsNothing);
    });
  });

  group('Acciones por concesión, no por perfil (ADR-004)', () {
    testWidgets('un trabajador con la concesión puede solicitar la '
        'afiliación', (tester) async {
      final session = affiliationSession(
        profile: 'WORKER',
        permissions: {affiliationRequestGrant},
      );
      await pumpAffiliation(tester, FakeAffiliationService(), session: session);
      await expectShown(tester, button(requestAffiliationAction));
      expect(find.text(missingRequestGrantText), findsNothing);
    });

    testWidgets('si el servidor niega la solicitud (403), lo dice y no queda '
        'nada pendiente', (tester) async {
      // API-013 exige además ser dueño: la aplicación no lo decide por
      // perfil, envía y muestra lo que responde el servidor.
      final session = affiliationSession(
        profile: 'WORKER',
        permissions: {affiliationRequestGrant},
      );
      final service = FakeAffiliationService()
        ..results.add(
          AffiliationWriteFailed(
            message: describeErrorCode('PERMISSION_DENIED'),
            kind: AffiliationFailureKind.knownRejection,
          ),
        );
      await pumpAffiliation(tester, service, session: session);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      expect(service.calls, hasLength(1));
      expect(find.byType(RequestAffiliationPage), findsNothing);
      expect(
        find.text('No tienes permiso para esta acción en el rancho activo.'),
        findsOneWidget,
      );
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      expect(find.text(pendingAffiliationNotProcessedTitle), findsNothing);
    });

    testWidgets('un dueño sin la concesión no ve el botón de solicitar', (
      tester,
    ) async {
      final session = affiliationSession(permissions: {'ranch.read'});
      await pumpAffiliation(tester, FakeAffiliationService(), session: session);
      await expectShown(tester, find.text(missingRequestGrantText));
      expect(find.text(requestAffiliationAction), findsNothing);
    });

    testWidgets('un codueño sin la concesión de baja no ve el botón de '
        'baja', (tester) async {
      final session = affiliationSession(
        permissions: {'ranch.read', affiliationRequestGrant},
      );
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service, session: session);
      await expectShown(tester, find.text(missingWithdrawalGrantText));
      expect(find.text(requestWithdrawalAction), findsNothing);
    });

    testWidgets('quien tiene la concesión de baja la ve aunque no sea '
        'dueño', (tester) async {
      final session = affiliationSession(
        profile: 'WORKER',
        permissions: {affiliationWithdrawalGrant},
      );
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service, session: session);
      await expectShown(tester, button(requestWithdrawalAction));
      expect(find.text(missingWithdrawalGrantText), findsNothing);
    });
  });

  group('Solicitar afiliación', () {
    testWidgets('nada viene preseleccionado y muestra qué se comparte', (
      tester,
    ) async {
      await pumpAffiliation(tester, FakeAffiliationService());
      await openRequestForm(tester);

      for (final section in SharedSection.institutional) {
        expect(find.text('• ${section.label}'), findsOneWidget);
      }
      final boxes = tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .toList();
      // Dos secciones opcionales y la aceptación de las condiciones.
      expect(boxes, hasLength(3));
      expect(boxes.every((box) => box.value == false), isTrue);
      expect(find.text('Asociación elegida'), findsNothing);
      expect(find.text('Todavía no eliges la asociación.'), findsOneWidget);
      expect(
        find.text('Versión de las condiciones: $testTermsVersion'),
        findsOneWidget,
      );
      expect(find.text(noAutomaticVetAccessText), findsOneWidget);
      expect(find.text(birthsWhileAffiliatedText), findsOneWidget);
    });

    testWidgets('sin asociación ni aceptación no envía nada', (tester) async {
      final service = FakeAffiliationService();
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await tapVisible(tester, button(submitAffiliationRequestAction));

      expect(service.calls, isEmpty);
      expect(find.byType(RequestAffiliationPage), findsOneWidget);
      expect(find.text(chooseAssociationMessage), findsWidgets);
      expect(find.text(acceptTermsMessage), findsWidgets);
    });

    testWidgets('envía la asociación, lo compartido y la versión aceptada', (
      tester,
    ) async {
      final service = FakeAffiliationService();
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await tapVisible(tester, find.text(associationOne.name));
      await tapVisible(
        tester,
        find.text('Compartir ${SharedSection.health.label}'),
      );
      // Antes de enviar, la pantalla dice exactamente qué se comparte.
      expect(
        find.textContaining(
          'a ${associationOne.name} y a compartir: Identificación del '
          'rancho; Inventario de animales; Nacimientos; Filiación de los '
          'animales; Trámites con la asociación; Consulta clínica '
          '(sanidad).',
        ),
        findsOneWidget,
      );
      await tapVisible(tester, find.textContaining('Acepto las condiciones'));
      await tapVisible(tester, button(submitAffiliationRequestAction));

      final call = service.calls.single;
      expect(call.ranchId, ranchOne.id);
      expect(call.draft.toJson(operationId: call.operationId), {
        'operation_id': call.operationId,
        'association_id': associationOneId,
        'shared_sections': [...institutionalCodes, 'HEALTH'],
        'terms_version': testTermsVersion,
        'terms_accepted': true,
      });

      // Regresa a la afiliación con la confirmación y el estado nuevo.
      expect(find.byType(RequestAffiliationPage), findsNothing);
      expect(find.text('Solicitud de afiliación registrada.'), findsOneWidget);
      await expectShown(tester, find.text('Estado: Solicitud pendiente'));
    });

    testWidgets('sin versión de condiciones no se puede enviar', (
      tester,
    ) async {
      final service = FakeAffiliationService();
      await pumpAffiliation(tester, service, termsVersion: null);
      await openRequestForm(tester);
      expect(find.text(termsNotConfiguredTitle), findsOneWidget);
      expect(find.textContaining('Acepto las condiciones'), findsNothing);
      await tester.ensureVisible(button(submitAffiliationRequestAction));
      expect(
        tester
            .widget<ButtonStyleButton>(button(submitAffiliationRequestAction))
            .onPressed,
        isNull,
      );
      expect(service.calls, isEmpty);
    });

    testWidgets('no deja elegir una asociación con solicitud pendiente', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(status: AffiliationStatus.pending),
        ];
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      expect(
        find.text('Ya hay una solicitud pendiente con esta asociación'),
        findsOneWidget,
      );
      await tapVisible(tester, find.text(associationOne.name));
      expect(find.text('Asociación elegida'), findsNothing);
      await tapVisible(tester, find.text(associationTwo.name));
      expect(find.text('Asociación elegida'), findsOneWidget);
    });

    testWidgets('un rechazo de los datos se corrige en el formulario y el '
        'envío siguiente es otra operación', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(
          const AffiliationWriteRejected(
            fieldMessages: {
              AffiliationField.termsVersion:
                  'Las condiciones ya no son las vigentes.',
            },
          ),
        );
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      expect(find.byType(RequestAffiliationPage), findsOneWidget);
      expect(
        find.text('El servidor rechazó la solicitud. No se registró nada.'),
        findsOneWidget,
      );
      expect(
        find.text('Las condiciones ya no son las vigentes.'),
        findsWidgets,
      );

      await tapVisible(tester, button(submitAffiliationRequestAction));
      expect(service.calls, hasLength(2));
      expect(service.calls[1].operationId, isNot(service.calls[0].operationId));
      expect(find.byType(RequestAffiliationPage), findsNothing);
    });

    testWidgets('un conflicto de estado regresa a la afiliación y la vuelve '
        'a consultar', (tester) async {
      final draft = requestDraft();
      final service = FakeAffiliationService()
        ..results.add(
          AffiliationWriteConflict(
            kind: AffiliationConflictKind.state,
            message: stateConflictMessage(draft),
            durable: true,
          ),
        );
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      expect(find.byType(RequestAffiliationPage), findsNothing);
      expect(
        find.text('El servidor no registró la solicitud de afiliación.'),
        findsOneWidget,
      );
      expect(service.listCalls, hasLength(2));
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
    });

    testWidgets('sin la lista de asociaciones no se puede enviar', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..directoryFailure = const AssociationListFailed(
          message: UserMessage(
            title: 'No se encontró la información solicitada.',
            action: 'Intenta de nuevo.',
          ),
        );
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      expect(
        find.textContaining('Sin la lista de asociaciones no se puede elegir'),
        findsOneWidget,
      );
      await tapVisible(tester, find.textContaining('Acepto las condiciones'));
      await tapVisible(tester, button(submitAffiliationRequestAction));
      expect(service.calls, isEmpty);
      expect(find.text(chooseAssociationMessage), findsWidgets);
    });

    testWidgets('la búsqueda filtra el directorio por nombre', (tester) async {
      final service = FakeAffiliationService();
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      final field = find.widgetWithText(
        TextField,
        'Buscar asociación por nombre',
      );

      await tester.enterText(field, 'D');
      await tapVisible(tester, button('Buscar'));
      expect(
        find.text('Escribe de 2 a 120 caracteres del nombre.'),
        findsOneWidget,
      );

      await tester.enterText(field, '  Dos ');
      await tapVisible(tester, button('Buscar'));
      expect(service.directoryCalls.last, 'Dos');
      expect(find.text(associationTwo.name), findsOneWidget);
      expect(find.text(associationOne.name), findsNothing);
    });
  });

  group('Resultado desconocido (ADR-005)', () {
    testWidgets('la solicitud queda en duda fuera del formulario y no se '
        'puede iniciar otra', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      expect(find.byType(RequestAffiliationPage), findsNothing);
      expect(find.text(pendingAffiliationInDoubtTitle), findsOneWidget);
      expect(
        find.textContaining(
          'No sabemos si el servidor registró la solicitud de afiliación a '
          '${associationOne.name}',
        ),
        findsOneWidget,
      );
      // No afirma que no se registró ni ofrece capturarla de nuevo.
      await reveal(tester, button(requestAffiliationAction));
      expect(
        tester
            .widget<ButtonStyleButton>(button(requestAffiliationAction))
            .onPressed,
        isNull,
      );
    });

    testWidgets('al retomarla consulta primero el acuse y solo con 404 '
        'reenvía la misma operación', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester, shareHealth: true);

      await reveal(tester, button(checkResultAction));
      await tester.tap(button(checkResultAction));
      await tester.pumpAndSettle();

      expect(service.order, ['send', 'lookup', 'send']);
      expect(service.lookups, [service.calls[0].operationId]);
      expect(service.calls[1].operationId, service.calls[0].operationId);
      expect(identical(service.calls[1].draft, service.calls[0].draft), isTrue);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      expect(find.text('Solicitud de afiliación registrada.'), findsOneWidget);
    });

    testWidgets('si el acuse existe se aplica y no se reenvía', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);
      service.receipts.add(
        receipt(service.calls.single.operationId, ApiReceiptStatus.confirmed),
      );
      // El servidor sí la había registrado.
      service.affiliations[ranchOne.id] = [
        affiliationRecord(status: AffiliationStatus.pending),
      ];

      await reveal(tester, button(checkResultAction));
      await tester.tap(button(checkResultAction));
      await tester.pumpAndSettle();

      expect(service.order, ['send', 'lookup']);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      expect(find.text('Solicitud de afiliación registrada.'), findsOneWidget);
      await expectShown(tester, find.text('Estado: Solicitud pendiente'));
    });

    testWidgets('si la consulta del acuse falla se conserva y no se envía '
        'nada', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);
      service.receipts.add(
        const ReceiptLookupFailed(
          problem: ReceiptLookupProblem.unavailable,
          message: UserMessage(
            title: 'No fue posible comunicarse con el servidor de OviApp.',
            action: 'Revisa tu conexión e intenta de nuevo.',
          ),
        ),
      );

      await reveal(tester, button(checkResultAction));
      await tester.tap(button(checkResultAction));
      await tester.pumpAndSettle();

      expect(service.order, ['send', 'lookup']);
      expect(find.text(pendingAffiliationInDoubtTitle), findsOneWidget);
      expect(
        find.text('No fue posible comunicarse con el servidor de OviApp.'),
        findsOneWidget,
      );
    });

    testWidgets('401 conserva la solicitud como pendiente de reenviar, sin '
        'decir que está en duda', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(
          const AffiliationWriteFailed(
            message: UserMessage(
              title: 'Tu acceso ya no es válido.',
              action: 'Vuelve a iniciar sesión para continuar.',
            ),
            kind: AffiliationFailureKind.retryLater,
          ),
        );
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      expect(find.text(pendingAffiliationNotProcessedTitle), findsOneWidget);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      await reveal(tester, button(resendAction));
      await tester.tap(button(resendAction));
      await tester.pumpAndSettle();
      // Nunca estuvo en duda: no hay resultado que consultar.
      expect(service.order, ['send', 'send']);
      expect(service.calls[1].operationId, service.calls[0].operationId);
    });

    testWidgets('respuesta perdida y reinicio: al volver se consulta el '
        'acuse solo y no se reenvía', (tester) async {
      final store = MemoryPendingIntentStore();
      final first = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()]
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, first, store: store);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester);
      expect(find.text(pendingAffiliationInDoubtTitle), findsOneWidget);
      final operationId = first.calls.single.operationId;
      final stored =
          jsonDecode(store.entries.values.single) as Map<String, Object?>;
      expect(stored['operation_id'], operationId);
      expect(stored['in_doubt'], isTrue);

      // «Reinicio del proceso»: otra aplicación sobre el mismo teléfono.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final second = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          affiliationRecord(
            version: 3,
            status: AffiliationStatus.withdrawalPending,
            activeFrom: DateTime.utc(2026, 11, 4, 18, 30),
            withdrawalRequestedAt: DateTime.utc(2026, 11, 27, 18),
            withdrawalDueAt: DateTime.utc(2026, 12, 5, 6),
          ),
        ]
        ..receipts.add(receipt(operationId, ApiReceiptStatus.underReview));
      await pumpAffiliation(tester, second, store: store);

      expect(second.lookups, [operationId]);
      expect(second.calls, isEmpty);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      expect(find.text('Solicitud de baja registrada.'), findsOneWidget);
      expect(store.entries, isEmpty);
      await expectShown(tester, find.text('Estado: Salida en curso'));
    });

    testWidgets('si se sale durante la consulta y se vuelve a entrar, al '
        'resolverse se vuelve a leer el estado del servidor', (tester) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      await pumpAffiliation(tester, service);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);

      // «Consultar resultado»: acuse ausente y reenvío que tarda.
      final resend = Completer<AffiliationWriteResult>();
      service.pendingSend = resend;
      await reveal(tester, button(checkResultAction));
      await tester.tap(button(checkResultAction));
      await pumpBusy(tester);
      expect(service.order, ['send', 'lookup', 'send']);

      // La persona sale y vuelve a entrar con el reenvío todavía en curso.
      await tester.tap(find.byType(BackButton));
      await pumpBusy(tester);
      expect(find.byType(AffiliationPage), findsNothing);
      await tester.tap(button(openAffiliationAction));
      await pumpBusy(tester);
      expect(find.byType(AffiliationPage), findsOneWidget);
      expect(find.text(requestAffiliationAction), findsOneWidget);
      final readsBefore = service.listCalls.length;

      // El servidor la registra mientras la pantalla nueva está abierta.
      service.affiliations[ranchOne.id] = [
        affiliationRecord(status: AffiliationStatus.pending),
      ];
      resend.complete(
        const AffiliationWriteDone(
          outcome: AffiliationWriteOutcome.requestRegistered,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(pendingSettledElsewhereTitle), findsOneWidget);
      expect(service.listCalls.length, readsBefore + 1);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      await expectShown(tester, find.text('Estado: Solicitud pendiente'));
    });

    testWidgets('la solicitud en duda de un rancho no aparece en otro', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..results.add(unknownAffiliationOutcome);
      final session = SessionController()
        ..establish(
          account: fakeAccount,
          memberships: [
            membership(ranchOne, permissions: _ownerGrants),
            membership(ranchTwo, permissions: _ownerGrants),
          ],
          activeRanchId: ranchOne.id,
        );
      await pumpAffiliation(tester, service, session: session);
      await openRequestForm(tester);
      await fillAndSubmitRequest(tester);
      expect(find.text(pendingAffiliationInDoubtTitle), findsOneWidget);

      // Cambiar de rancho bloquea la sesión y reinicia la navegación.
      session.selectRanch(ranchTwo.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openAffiliation(tester);
      expect(find.text('Afiliación de ${ranchTwo.name}'), findsOneWidget);
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      await expectShown(tester, button(requestAffiliationAction));
    });
  });

  group('Solicitar la baja', () {
    testWidgets('explica el plazo y el alcance antes de pedir el motivo', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [
          activeAffiliation(
            sharedSections: [...institutionalCodes, 'HEALTH', 'FINANCE'],
          ),
        ];
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      expect(find.text(withdrawalProcessText), findsOneWidget);
      expect(find.text(archiveAfterLeavingText), findsOneWidget);
      expect(find.text(birthsAfterLeavingText), findsOneWidget);
      expect(
        find.text(
          'Dejará de compartirse desde que se registre: Consulta clínica '
          '(sanidad); Finanzas.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('un motivo corto no se envía', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester, reason: 'Corto');
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('El motivo debe tener al menos 10 caracteres.'),
        findsOneWidget,
      );
      expect(service.calls, isEmpty);
    });

    testWidgets('cancelar la confirmación no envía nada', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester, confirm: false);
      expect(service.calls, isEmpty);
      expect(find.byType(WithdrawAffiliationPage), findsOneWidget);
    });

    testWidgets('envía la versión vista y el motivo, y muestra la salida en '
        'curso con su fecha', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation(version: 2)];
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester, reason: '  $_reason  ');

      final call = service.calls.single;
      expect(call.ranchId, ranchOne.id);
      expect((call.draft as WithdrawalDraft).affiliationId, affiliationOneId);
      expect(call.draft.toJson(operationId: call.operationId), {
        'operation_id': call.operationId,
        'base_version': 2,
        'motivo': _reason,
      });

      expect(find.byType(WithdrawAffiliationPage), findsNothing);
      expect(find.text('Solicitud de baja registrada.'), findsOneWidget);
      // No se muestra como terminada: la salida todavía no surte efecto.
      await expectShown(tester, find.text('Estado: Salida en curso'));
      expect(find.text('Estado: Afiliación terminada'), findsNothing);
      await expectShown(
        tester,
        find.text(
          'La salida surte efecto a más tardar el 5 de diciembre de 2026, '
          '00:00 h',
        ),
      );
    });

    testWidgets('si la baja ya surtió efecto lo dice', (tester) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()]
        ..results.add(
          const AffiliationWriteDone(
            outcome: AffiliationWriteOutcome.withdrawalEffective,
          ),
        );
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester);
      expect(find.text('La baja ya surtió efecto.'), findsOneWidget);
    });

    testWidgets('un conflicto de versión regresa y vuelve a consultar', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()]
        ..results.add(
          const AffiliationWriteConflict(
            kind: AffiliationConflictKind.version,
            message: versionConflictMessage,
            durable: true,
          ),
        );
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester);

      expect(find.byType(WithdrawAffiliationPage), findsNothing);
      expect(find.text(versionConflictMessage.title), findsOneWidget);
      expect(service.listCalls, hasLength(2));
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
    });

    testWidgets('403 al pedir la baja: lo dice y no queda nada pendiente', (
      tester,
    ) async {
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()]
        ..results.add(
          AffiliationWriteFailed(
            message: describeErrorCode('PERMISSION_DENIED'),
            kind: AffiliationFailureKind.knownRejection,
          ),
        );
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await submitWithdrawal(tester);

      expect(find.byType(WithdrawAffiliationPage), findsNothing);
      expect(
        find.text('No tienes permiso para esta acción en el rancho activo.'),
        findsOneWidget,
      );
      expect(find.text(pendingAffiliationInDoubtTitle), findsNothing);
      await expectShown(tester, find.text('Estado: Afiliación activa'));
    });

    testWidgets('mientras se envía no se puede salir ni enviar de nuevo', (
      tester,
    ) async {
      final sending = Completer<AffiliationWriteResult>();
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()]
        ..pendingSend = sending;
      await pumpAffiliation(tester, service);
      await openWithdrawalForm(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Motivo'), _reason);
      await tester.pump();
      await tapVisible(tester, button(submitWithdrawalAction));
      await tester.tap(find.text(confirmWithdrawalAction));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text(submitWithdrawalAction), findsNothing);
      expect(find.text('Enviando la solicitud de baja'), findsOneWidget);
      final handled = await tester.binding.handlePopRoute();
      await tester.pump();
      expect(handled, isTrue);
      expect(find.byType(WithdrawAffiliationPage), findsOneWidget);

      sending.complete(
        const AffiliationWriteDone(
          outcome: AffiliationWriteOutcome.withdrawalRegistered,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WithdrawAffiliationPage), findsNothing);
      expect(service.calls, hasLength(1));
    });
  });

  group('Bloqueo local (ADR-004)', () {
    testWidgets('la afiliación queda tras el bloqueo de 5 minutos', (
      tester,
    ) async {
      final clock = _ManualClock();
      final session = affiliationSession();
      addTearDown(session.dispose);
      final service = FakeAffiliationService()
        ..affiliations[ranchOne.id] = [activeAffiliation()];
      await pumpOviApp(
        tester,
        session: session,
        affiliationService: service,
        affiliationTermsVersion: testTermsVersion,
        sessionNavigation: testSessionNavigation(session, clock: clock),
      );
      await openAffiliation(tester);
      expect(
        find.text('Afiliación de ${ranchOne.name}').hitTestable(),
        findsOneWidget,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.elapsed = const Duration(minutes: 5);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(
        find.text('Afiliación de ${ranchOne.name}').hitTestable(),
        findsNothing,
      );
      expect(
        find.text('Estado: Afiliación activa').hitTestable(),
        findsNothing,
      );
    });
  });

  for (final scale in textScales) {
    group('360×640 con escala de texto $scale', () {
      testWidgets('afiliación sin desbordes y acciones alcanzables', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final service = FakeAffiliationService()
          ..affiliations[ranchOne.id] = [
            activeAffiliation(
              sharedSections: [...institutionalCodes, 'HEALTH', 'FINANCE'],
            ),
            affiliationRecord(
              id: affiliationTwoId,
              associationId: associationTwoId,
              status: AffiliationStatus.ended,
              endedAt: DateTime.utc(2026, 10, 1, 17),
            ),
          ];
        final session = affiliationSession();
        addTearDown(session.dispose);
        await pumpOviApp(
          tester,
          session: session,
          affiliationService: service,
          affiliationTermsVersion: testTermsVersion,
        );
        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        await expectReachable(tester, button(openAffiliationAction));
        await tester.tap(button(openAffiliationAction));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        await expectReachable(tester, button(requestWithdrawalAction));
        expect(tester.takeException(), isNull);

        await tester.tap(button(requestWithdrawalAction));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectReachable(tester, button(submitWithdrawalAction));
        await expectAccessibilityGuidelines(tester);
        // Con el error del motivo a la vista tampoco se desborda.
        await tester.tap(button(submitWithdrawalAction));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      testWidgets('formulario de solicitud sin desbordes y botón alcanzable', (
        tester,
      ) async {
        setPhoneSurface(tester, scale);
        final service = FakeAffiliationService();
        final session = affiliationSession();
        addTearDown(session.dispose);
        await pumpOviApp(
          tester,
          session: session,
          affiliationService: service,
          affiliationTermsVersion: testTermsVersion,
        );
        await tester.tap(find.text('Cuenta y rancho'));
        await tester.pumpAndSettle();
        await expectReachable(tester, button(openAffiliationAction));
        await tester.tap(button(openAffiliationAction));
        await tester.pumpAndSettle();
        await expectReachable(tester, button(requestAffiliationAction));
        await tester.tap(button(requestAffiliationAction));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectAccessibilityGuidelines(tester);
        await expectReachable(tester, button(submitAffiliationRequestAction));
        // Con todos los mensajes de error a la vista tampoco se desborda.
        await tester.tap(button(submitAffiliationRequestAction));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(chooseAssociationMessage), findsWidgets);
      });
    });
  }

  test('las concesiones son las del catálogo de permisos del servidor', () {
    expect(affiliationRequestGrant, 'affiliation.request');
    expect(affiliationWithdrawalGrant, 'affiliation.request_withdrawal');
    expect(
      PendingAffiliationWrites().restoreStateFor('cuenta', 'rancho'),
      AffiliationRestoreState.ready,
    );
  });
}
