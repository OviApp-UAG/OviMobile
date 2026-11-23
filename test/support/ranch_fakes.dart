// Doble programable de RanchService y utilidades del formulario «Crear
// rancho», exclusivos de las pruebas. Todos los datos son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

  @override
  Future<RanchCreationResult> createRanch(
    RanchDraft draft, {
    required String operationId,
  }) {
    calls.add((draft: draft, operationId: operationId));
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
