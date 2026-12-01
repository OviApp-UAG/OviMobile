// Doble programable de RanchService y utilidades del formulario «Crear
// rancho», exclusivos de las pruebas. Todos los datos son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_navigation_coordinator.dart';

import 'fixtures.dart';

/// Llamada registrada a [FakeRanchService.createRanch].
typedef RanchCall = ({RanchDraft draft, String operationId});

/// Servicio falso: registra cada llamada y responde con lo programado.
final class FakeRanchService implements RanchService {
  final List<RanchCall> calls = [];

  /// Respuestas en orden; si se agotan, crea el rancho con lo capturado.
  final List<RanchCreationResult> results = [];

  /// Si no es `null`, la siguiente llamada espera a que se complete.
  Completer<RanchCreationResult>? pending;

  /// Identificadores cuyo acuse se consultó, en orden.
  final List<String> lookups = [];

  /// Respuestas de la consulta del acuse, en orden; si se agotan, el
  /// servidor no conoce la operación (404).
  final List<ReceiptLookupResult> receipts = [];

  /// Llamadas en el orden en que ocurrieron: `lookup` o `create`.
  final List<String> order = [];

  /// La consulta del acuse lanza, como no debería hacerlo.
  bool lookupThrows = false;

  /// Si no es `null`, la siguiente consulta del acuse espera a que se
  /// complete.
  Completer<ReceiptLookupResult>? pendingLookup;

  @override
  Future<ReceiptLookupResult> lookupCreation(String operationId) async {
    lookups.add(operationId);
    order.add('lookup');
    if (lookupThrows) throw Exception('fallo ficticio');
    final waiting = pendingLookup;
    if (waiting != null) {
      pendingLookup = null;
      return waiting.future;
    }
    return receipts.isNotEmpty ? receipts.removeAt(0) : const ReceiptAbsent();
  }

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) {
    calls.add((draft: draft, operationId: operationId));
    order.add('create');
    final waiting = pending;
    if (waiting != null) {
      pending = null;
      return waiting.future;
    }
    return Future.value(
      results.isNotEmpty ? results.removeAt(0) : createdFrom(draft),
    );
  }
}

/// Rancho creado a partir de [draft] con un identificador ficticio.
RanchCreated createdFrom(
  RanchDraft draft, {
  bool possibleCoincidence = false,
  String id = 'rancho-ficticio-nuevo',
}) => RanchCreated(
  ranch: RanchRecord(
    id: id,
    version: 1,
    name: draft.name,
    country: draft.country,
    state: draft.state,
    municipality: draft.municipality,
    locality: draft.locality,
    locationDescription: draft.locationDescription,
    timezone: draft.timezone,
    upp: draft.upp,
  ),
  possibleCoincidence: possibleCoincidence,
);

/// Identificador ficticio, con forma de UUID, del rancho que crea
/// [FakeRanchServer].
const String serverRanchId = '00000000-0000-4000-8000-0000000000aa';

/// Servidor ficticio con el registro central de operaciones de ADR-005: una
/// misma operación (identificador y contenido) crea un solo rancho y su
/// acuse se puede consultar después. Permite perder la respuesta de un alta
/// que sí se aplicó, perder la solicitud antes de llegar y hacer fallar la
/// consulta del acuse.
final class FakeRanchServer implements RanchService {
  /// Contenido aplicado por operación.
  final Map<String, RanchDraft> applied = {};

  /// Solicitudes `POST ranches/` que llegaron, en orden.
  final List<RanchCall> posts = [];

  /// Consultas de acuse recibidas, en orden.
  final List<String> lookups = [];

  /// Llamadas en el orden en que ocurrieron: `lookup` o `create`.
  final List<String> order = [];

  /// El siguiente alta se aplica, pero su respuesta no llega al teléfono.
  bool loseNextResponse = false;

  /// El siguiente alta no llega al servidor (sin conexión).
  bool loseNextRequest = false;

  /// La consulta del acuse falla (sin conexión).
  bool lookupUnavailable = false;

  /// Si no es `null`, el siguiente alta se aplica y luego espera: modela un
  /// proceso que termina antes de recibir la respuesta.
  Completer<RanchCreationResult>? hangNextResponse;

  /// Ranchos que existen en el servidor.
  int get ranchCount => applied.length;

  static const _lost = RanchCreationFailed(
    message: UserMessage(
      title: 'El servidor de OviApp tardó demasiado en responder.',
      action: 'Intenta de nuevo en unos minutos.',
    ),
    kind: RanchCreationFailureKind.outcomeUnknown,
  );

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) {
    order.add('create');
    if (loseNextRequest) {
      loseNextRequest = false;
      return Future.value(_lost);
    }
    posts.add((draft: draft, operationId: operationId));
    final previous = applied[operationId];
    if (previous != null && !previous.sameContentAs(draft)) {
      return Future.value(
        RanchCreationConflict(
          message: describeErrorCode('IDEMPOTENCY_CONFLICT'),
        ),
      );
    }
    applied[operationId] = draft;
    final hang = hangNextResponse;
    if (hang != null) {
      hangNextResponse = null;
      return hang.future;
    }
    if (loseNextResponse) {
      loseNextResponse = false;
      return Future.value(_lost);
    }
    return Future.value(createdFrom(draft, id: serverRanchId));
  }

  @override
  Future<ReceiptLookupResult> lookupCreation(String operationId) async {
    lookups.add(operationId);
    order.add('lookup');
    if (lookupUnavailable) {
      return const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unavailable,
        message: UserMessage(
          title: 'No fue posible comunicarse con el servidor de OviApp.',
          action: 'Revisa la conexión e intenta de nuevo.',
        ),
      );
    }
    if (!applied.containsKey(operationId)) {
      return const ReceiptAbsent();
    }
    return confirmedReceipt(operationId);
  }
}

/// Acuse confirmado de [operationId] para el rancho [resourceId].
ReceiptFound confirmedReceipt(
  String operationId, {
  String? resourceId = serverRanchId,
  ApiReceiptStatus status = ApiReceiptStatus.confirmed,
  ReceiptError? error,
}) => ReceiptFound(
  receipt: ApiReceipt(
    operationId: operationId,
    status: status,
    receivedAt: DateTime.utc(2026, 11, 23, 16),
    resourceId: resourceId,
    resourceVersion: resourceId == null ? null : 1,
  ),
  error: error,
);

/// Consulta de acuse que no pudo completarse.
const ReceiptLookupFailed lookupUnavailable = ReceiptLookupFailed(
  problem: ReceiptLookupProblem.unavailable,
  message: UserMessage(
    title: 'No fue posible comunicarse con el servidor de OviApp.',
    action: 'Revisa la conexión e intenta de nuevo.',
  ),
);

/// Nombre ficticio que se captura en las pruebas.
const String newRanchName = 'Rancho Ficticio Nuevo';

/// Botón principal del formulario (no el título de la barra): «Crear
/// rancho», «Creando rancho…» o, con el contenido congelado, «Reintentar el
/// envío».
Finder createRanchSubmit() => find.ancestor(
  of: find.textContaining(
    RegExp(r'^(Crear rancho|Creando rancho…|Reintentar el envío)$'),
  ),
  matching: find.byWidgetPredicate((widget) => widget is FilledButton),
);

/// Indica si ningún dato del formulario se puede cambiar: los textos son de
/// solo lectura (o están deshabilitados) y la casilla del país y la lista de
/// zonas no responden.
void expectFormLocked(WidgetTester tester) {
  final fields = tester.widgetList<TextField>(find.byType(TextField));
  expect(fields, isNotEmpty);
  for (final field in fields) {
    expect(
      field.readOnly || field.enabled == false,
      isTrue,
      reason: field.decoration?.labelText,
    );
  }
  final checkbox = tester.widget<CheckboxListTile>(
    find.byType(CheckboxListTile),
  );
  expect(checkbox.onChanged, isNull);
  final menu = tester.widget<DropdownButton<String>>(
    find.byType(DropdownButton<String>),
  );
  expect(menu.onChanged, isNull);
}

/// Campo de texto con la etiqueta [label].
Finder ranchField(String label) => find.widgetWithText(TextField, label);

/// Lleva [finder] a la vista dentro del primer desplazable de la pantalla.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(finder, 120, scrollable: scrollable);
  await tester.pump();
}

/// Escribe [text] en el campo [label].
Future<void> enterRanchField(
  WidgetTester tester,
  String label,
  String text,
) async {
  final field = ranchField(label);
  await scrollTo(tester, field);
  await tester.enterText(field, text);
  await tester.pump();
}

/// Captura los obligatorios con datos ficticios válidos.
Future<void> fillRequired(
  WidgetTester tester, {
  String name = newRanchName,
}) async {
  await enterRanchField(tester, 'Nombre del rancho', name);
  await enterRanchField(tester, 'Estado', 'Estado Ficticio');
  await enterRanchField(tester, 'Municipio', 'Municipio Ficticio');
  await enterRanchField(tester, 'Localidad', 'Localidad Ficticia');
  await enterRanchField(tester, 'Cómo llegar', 'Camino ficticio de prueba.');
}

/// Toca «Crear rancho» en el formulario.
Future<void> tapSubmit(WidgetTester tester, {bool settle = true}) async {
  await scrollTo(tester, createRanchSubmit());
  await tester.tap(createRanchSubmit());
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// Borrador válido con datos ficticios y el nombre [name].
RanchDraft draftNamed(String name) => RanchDraft(
  name: name,
  country: 'MX',
  state: 'Estado Ficticio',
  municipality: 'Municipio Ficticio',
  locality: 'Localidad Ficticia',
  locationDescription: 'Camino ficticio de prueba.',
  timezone: 'America/Mexico_City',
);

/// Protección de sesión cuyo servidor también autoriza offline al dueño de
/// un rancho recién creado, aunque su vínculo todavía no traiga permisos.
///
/// Modela lo que hará API-028 (`POST sync/authorization/` con el rancho
/// nuevo), que aún no existe. La autorización cubre los vínculos de la
/// sesión en el momento de leerla, como [testSessionNavigation]. Sin esta
/// dependencia, el rancho recién creado deja la aplicación en «Acceso
/// offline no disponible», que es el estado real mientras falte API-028.
SessionNavigationDependencies ownerAuthorizedSessionNavigation(
  SessionController session,
) => testSessionNavigation(
  session,
  membershipAllows: (membership, _) =>
      membership.permissions.isNotEmpty || membership.profile == 'OWNER',
);
