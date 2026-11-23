// Formulario «Crear rancho» (RF-02, REGLAS_DE_NEGOCIO 2.4, ADR-005).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/ranches/create_ranch_page.dart';
import 'package:ovimobile/ranches/pending_ranch_creations.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/fixtures.dart';
import '../support/ranch_fakes.dart';

/// Pantalla de prueba con un botón que abre el formulario para
/// [fakeAccount]; guarda lo que devuelve cada vez que se cierra.
final class FormHarness {
  FormHarness(this.service);

  final RanchService service;
  final List<Object?> returned = [];
  final PendingRanchCreations creations = PendingRanchCreations();
  final SessionController session = SessionController()
    ..establish(account: fakeAccount, memberships: const []);

  PendingRanchCreation? get pending => creations.pendingFor(fakeAccount.id);

  /// Abre el formulario (otra vez, si ya se había cerrado).
  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('Abrir formulario'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsOneWidget);
  }
}

Future<FormHarness> pumpForm(WidgetTester tester, RanchService service) async {
  final harness = FormHarness(service);
  addTearDown(harness.session.dispose);
  addTearDown(harness.creations.dispose);
  await tester.pumpWidget(
    SessionScope(
      controller: harness.session,
      child: MaterialApp(
        locale: oviLocale,
        supportedLocales: const [oviLocale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildOviTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  harness.returned.add(
                    await Navigator.of(context).push<Object?>(
                      MaterialPageRoute(
                        builder: (_) => CreateRanchPage(
                          service: service,
                          creations: harness.creations,
                          accountId: fakeAccount.id,
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Abrir formulario'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await harness.open(tester);
  return harness;
}

const unknownFailure = RanchCreationFailed(
  message: UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
  kind: RanchCreationFailureKind.outcomeUnknown,
  supportReference: 'req-ficticia-1',
);

final rateLimited = RanchCreationFailed(
  message: describeErrorCode('RATE_LIMITED'),
  kind: RanchCreationFailureKind.retryLater,
  supportReference: 'req-ficticia-429',
);

final accessExpired = RanchCreationFailed(
  message: describeErrorCode('AUTHENTICATION_REQUIRED'),
  kind: RanchCreationFailureKind.retryLater,
  supportReference: 'req-ficticia-401',
);

final rejectedName = RanchRejected(
  fieldMessages: {RanchField.name: 'Mensaje ficticio del servidor.'},
);

/// Sale del formulario congelado confirmando el diálogo.
Future<void> leaveFrozenForm(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Salir'));
  await tester.pumpAndSettle();
  expect(find.byType(CreateRanchPage), findsNothing);
}

void main() {
  testWidgets('explica que el rancho es independiente', (tester) async {
    await pumpForm(tester, FakeRanchService());
    expect(
      find.textContaining('No necesitas pertenecer a una asociación'),
      findsOneWidget,
    );
    expect(find.textContaining('dueño responsable'), findsOneWidget);
    expect(find.textContaining('afiliación'), findsNothing);
    expect(find.text('México'), findsOneWidget);
    expect(find.text('Centro (la mayor parte del país)'), findsOneWidget);
    expect(
      find.text('Las fechas de tu rancho se calculan con esta zona.'),
      findsOneWidget,
    );
  });

  testWidgets('valida cada campo y no llama al servicio con datos inválidos', (
    tester,
  ) async {
    final service = FakeRanchService();
    final harness = await pumpForm(tester, service);

    await tapSubmit(tester);
    expect(service.calls, isEmpty);
    expect(harness.pending, isNull);
    for (final message in [
      'Escribe el nombre del rancho.',
      'Escribe el estado.',
      'Escribe el municipio.',
      'Escribe la localidad.',
      'Escribe cómo llegar o alguna referencia del lugar.',
    ]) {
      await scrollTo(tester, find.text(message));
      expect(find.text(message), findsOneWidget);
    }

    // El foco va al primer campo con problema.
    await tester.pumpAndSettle();
    final nameField = tester.widget<TextField>(ranchField('Nombre del rancho'));
    expect(nameField.focusNode!.hasFocus, isTrue);

    await fillRequired(tester, name: 'A');
    await enterRanchField(tester, 'Latitud (opcional)', '20.5');
    await tapSubmit(tester);
    expect(service.calls, isEmpty);
    await scrollTo(tester, find.text('Escribe al menos 2 letras.'));
    expect(find.text('Escribe al menos 2 letras.'), findsOneWidget);
    await scrollTo(
      tester,
      find.text('Escribe la latitud y la longitud, o deja las dos vacías.'),
    );
    expect(
      find.text('Escribe la latitud y la longitud, o deja las dos vacías.'),
      findsOneWidget,
    );

    await enterRanchField(tester, 'Longitud (opcional)', '-300');
    await tapSubmit(tester);
    await scrollTo(tester, find.text('La longitud va de -180 a 180.'));
    expect(find.text('La longitud va de -180 a 180.'), findsOneWidget);
    expect(service.calls, isEmpty);
  });

  testWidgets('envía el borrador esperado, devuelve el rancho creado y no '
      'deja nada pendiente', (tester) async {
    final service = FakeRanchService();
    final harness = await pumpForm(tester, service);

    await fillRequired(tester);
    await enterRanchField(tester, 'UPP (opcional)', '0012345');
    await tapSubmit(tester);

    final call = service.calls.single;
    expect(call.operationId, isNotEmpty);
    expect(call.draft.name, newRanchName);
    expect(call.draft.country, 'MX');
    expect(call.draft.state, 'Estado Ficticio');
    expect(call.draft.municipality, 'Municipio Ficticio');
    expect(call.draft.locality, 'Localidad Ficticia');
    expect(call.draft.locationDescription, 'Camino ficticio de prueba.');
    expect(call.draft.timezone, 'America/Mexico_City');
    expect(call.draft.upp, '0012345');
    expect(call.draft.address, isNull);
    expect(call.draft.latitude, isNull);

    expect(find.byType(CreateRanchPage), findsNothing);
    final result = harness.returned.single;
    expect(result, isA<RanchCreated>());
    expect((result! as RanchCreated).ranch.name, newRanchName);
    expect(harness.pending, isNull);
  });

  testWidgets('permite otro país y otra zona horaria', (tester) async {
    final service = FakeRanchService();
    await pumpForm(tester, service);
    await fillRequired(tester);

    await scrollTo(tester, find.text('El rancho está en otro país'));
    await tester.tap(find.text('El rancho está en otro país'));
    await tester.pump();
    await enterRanchField(tester, 'Código del país', 'gt');

    await scrollTo(tester, find.text('Centro (la mayor parte del país)'));
    await tester.tap(find.text('Centro (la mayor parte del país)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Otra zona (escribirla)').last);
    await tester.pumpAndSettle();
    await enterRanchField(tester, 'Otra zona horaria', 'America/Guatemala');

    await tapSubmit(tester);
    final draft = service.calls.single.draft;
    expect(draft.country, 'GT');
    expect(draft.timezone, 'America/Guatemala');
  });

  testWidgets('un doble toque no envía dos veces y el alta queda registrada '
      'antes de enviarse', (tester) async {
    final service = FakeRanchService()
      ..pending = Completer<RanchCreationResult>();
    final waiting = service.pending!;
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);

    await tapSubmit(tester, settle: false);
    expect(find.text('Creando rancho…'), findsOneWidget);
    // Registrada fuera del formulario mientras el envío sigue en curso.
    expect(harness.pending?.operationId, service.calls.single.operationId);
    expect(harness.creations.inFlightFor(fakeAccount.id), isNotNull);
    final button = tester.widget<FilledButton>(createRanchSubmit());
    expect(button.onPressed, isNull);
    await tester.tap(createRanchSubmit(), warnIfMissed: false);
    await tester.pump();
    expect(service.calls, hasLength(1));

    waiting.complete(createdFrom(service.calls.single.draft));
    await tester.pumpAndSettle();
    expect(service.calls, hasLength(1));
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(harness.pending, isNull);
  });

  testWidgets('el rechazo muestra mensajes por campo y conserva lo capturado', (
    tester,
  ) async {
    final service = FakeRanchService()
      ..results.add(
        const RanchRejected(
          fieldMessages: {
            RanchField.name: 'Mensaje ficticio del servidor para el nombre.',
          },
          generalMessages: ['Mensaje general ficticio del servidor.'],
        ),
      );
    await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    expect(find.byType(CreateRanchPage), findsOneWidget);
    expect(
      find.text('Mensaje ficticio del servidor para el nombre.'),
      findsOneWidget,
    );
    await scrollTo(
      tester,
      find.text('El rancho no se creó. Revisa los datos.'),
    );
    expect(
      find.textContaining('Mensaje general ficticio del servidor.'),
      findsOneWidget,
    );
    expect(find.text(newRanchName), findsOneWidget);
    expect(find.text('Estado Ficticio'), findsOneWidget);
  });

  testWidgets('tras un rechazo conocido se puede editar y el siguiente envío '
      'usa un identificador nuevo', (tester) async {
    final service = FakeRanchService()..results.add(rejectedName);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);
    expect(harness.pending, isNull);

    final nameField = tester.widget<TextField>(ranchField('Nombre del rancho'));
    expect(nameField.readOnly, isFalse);
    expect(nameField.enabled, isNot(false));
    expect(find.text(retrySubmitLabel), findsNothing);

    await enterRanchField(tester, 'Nombre del rancho', 'Rancho Ficticio B');
    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, isNot(service.calls[0].operationId));
    expect(service.calls[1].draft.name, 'Rancho Ficticio B');
    expect(harness.returned.single, isA<RanchCreated>());
  });

  testWidgets('tras un rechazo conocido cada envío es una operación nueva', (
    tester,
  ) async {
    // La corrección de un rechazo es otra operación (CONTRATOS_API, ADR-005);
    // nunca se reutiliza un identificador ya resuelto.
    final service = FakeRanchService()
      ..results.addAll([rejectedName, rejectedName, rejectedName]);
    await pumpForm(tester, service);
    await fillRequired(tester);

    await tapSubmit(tester); // A
    await tapSubmit(tester); // A otra vez
    await enterRanchField(tester, 'Nombre del rancho', 'Rancho Ficticio B');
    await tapSubmit(tester); // B

    final ids = [for (final call in service.calls) call.operationId];
    expect(ids, hasLength(3));
    expect(ids.toSet(), hasLength(3));
  });

  testWidgets('un rechazo conocido en el primer envío (403) avisa, conserva '
      'lo capturado y deja editar', (tester) async {
    final denied = describeErrorCode('PERMISSION_DENIED');
    final service = FakeRanchService()
      ..results.add(
        RanchCreationFailed(
          message: denied,
          kind: RanchCreationFailureKind.knownRejection,
        ),
      );
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    expect(find.text(denied.title), findsOneWidget);
    expect(find.textContaining('El rancho no se creó.'), findsOneWidget);
    expect(find.text(newRanchName), findsOneWidget);
    expect(harness.pending, isNull);
    final nameField = tester.widget<TextField>(ranchField('Nombre del rancho'));
    expect(nameField.readOnly, isFalse);
  });

  testWidgets('resultado desconocido: congela el contenido y reintenta con el '
      'mismo identificador y los mismos datos', (tester) async {
    final service = FakeRanchService()..results.add(unknownFailure);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining('no se creará otro'), findsOneWidget);
    expect(find.textContaining('no puedes cambiar los datos'), findsOneWidget);
    expect(find.textContaining('no se guardó'), findsNothing);
    expect(find.textContaining('no se creó'), findsNothing);
    expect(
      find.text('Referencia para soporte: req-ficticia-1'),
      findsOneWidget,
    );
    expect(find.text(newRanchName), findsOneWidget);
    expect(harness.pending?.operationId, service.calls.single.operationId);

    // Una sola acción principal: reintentar. Nada se puede editar.
    expect(find.text(retrySubmitLabel), findsOneWidget);
    expect(find.text('Crear rancho'), findsOneWidget); // solo la barra
    expectFormLocked(tester);

    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, service.calls[0].operationId);
    expect(service.calls[1].draft.sameContentAs(service.calls[0].draft), true);
    expect(harness.returned.single, isA<RanchCreated>());
    expect(harness.pending, isNull);
  });

  testWidgets('resultado desconocido: salir y volver muestra el borrador '
      'congelado y reintenta el mismo envío', (tester) async {
    final service = FakeRanchService()
      ..results.addAll([unknownFailure, unknownFailure]);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await enterRanchField(tester, 'UPP (opcional)', '000777');
    await tapSubmit(tester);

    // El diálogo de salida dice la verdad: no promete que se pierde.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('¿Salir sin saber si el rancho se creó?'), findsOneWidget);
    expect(
      find.textContaining('No tienes que capturarlo otra vez'),
      findsOneWidget,
    );
    expect(find.textContaining('no se guardará'), findsNothing);
    await tester.tap(find.text('Salir'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(harness.returned.single, isNull);

    // Al volver aparece el mismo contenido, congelado.
    await harness.open(tester);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.text(newRanchName), findsOneWidget);
    expect(find.text('Estado Ficticio'), findsOneWidget);
    expect(find.text('000777'), findsOneWidget);
    expectFormLocked(tester);

    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, service.calls[0].operationId);
    expect(service.calls[1].draft.sameContentAs(service.calls[0].draft), true);
    // Sigue en duda: el alta y el identificador se conservan.
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(harness.pending?.operationId, service.calls[0].operationId);

    // Otra salida y otra vuelta: el tercer envío tampoco cambia nada.
    await leaveFrozenForm(tester);
    await harness.open(tester);
    await tapSubmit(tester);
    expect(service.calls, hasLength(3));
    expect(service.calls[2].operationId, service.calls[0].operationId);
    expect(service.calls[2].draft.sameContentAs(service.calls[0].draft), true);
    expect(harness.returned.last, isA<RanchCreated>());
    expect(harness.pending, isNull);

    // Tras el alta confirmada, el formulario vuelve a estar vacío y el
    // siguiente envío es otra operación.
    await harness.open(tester);
    expect(find.text(outcomeUnknownTitle), findsNothing);
    expect(find.text(newRanchName), findsNothing);
    await fillRequired(tester, name: 'Rancho Ficticio Otro');
    await tapSubmit(tester);
    expect(service.calls, hasLength(4));
    expect(service.calls[3].operationId, isNot(service.calls[0].operationId));
  });

  testWidgets('resultado desconocido: no hay forma de enviar otro contenido '
      'ni otro identificador', (tester) async {
    final service = FakeRanchService()
      ..results.addAll([unknownFailure, unknownFailure]);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);
    expectFormLocked(tester);

    // Aunque algo intentara cambiar el texto de un campo, lo que se envía es
    // el contenido congelado.
    tester.widget<TextField>(ranchField('Nombre del rancho')).controller!.text =
        'Rancho Ficticio Cambiado';
    await tester.pump();
    await tapSubmit(tester);
    expect(service.calls, hasLength(2));
    expect(service.calls[1].operationId, service.calls[0].operationId);
    expect(service.calls[1].draft.name, newRanchName);

    // Tampoco puede empezarse otra alta en la misma cuenta.
    expect(
      () => harness.creations.create(
        service,
        accountId: fakeAccount.id,
        draft: draftNamed('Rancho Ficticio Distinto'),
      ),
      throwsStateError,
    );
    expect(service.calls, hasLength(2));
  });

  testWidgets('tiempo agotado y luego 429: sigue congelado, no dice que no '
      'se creó y el siguiente reintento envía el mismo identificador y '
      'cuerpo', (tester) async {
    final service = FakeRanchService()
      ..results.addAll([unknownFailure, rateLimited]);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);
    await tapSubmit(tester); // «Reintentar el envío» → 429

    expect(service.calls, hasLength(2));
    expect(harness.pending?.operationId, service.calls[0].operationId);
    expect(harness.pending?.inDoubt, isTrue);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining(rateLimited.message.title), findsOneWidget);
    expect(
      find.textContaining('sigue sin saberse si el rancho se creó'),
      findsOneWidget,
    );
    expect(find.textContaining('no se creó'), findsNothing);
    expect(find.text(retrySubmitLabel), findsOneWidget);
    expectFormLocked(tester);

    await tapSubmit(tester);
    expect(service.calls, hasLength(3));
    expect(service.calls[2].operationId, service.calls[0].operationId);
    expect(service.calls[2].draft.sameContentAs(service.calls[0].draft), true);
    expect(harness.returned.single, isA<RanchCreated>());
    expect(harness.pending, isNull);
  });

  testWidgets('tiempo agotado y luego 403: el alta sigue en duda, muestra el '
      'mensaje del catálogo y no deja capturar otra', (tester) async {
    final denied = describeErrorCode('PERMISSION_DENIED');
    final service = FakeRanchService()
      ..results.addAll([
        unknownFailure,
        RanchCreationFailed(
          message: denied,
          kind: RanchCreationFailureKind.knownRejection,
          supportReference: 'req-ficticia-403',
        ),
      ]);
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);
    await tapSubmit(tester); // reintento → 403

    expect(harness.pending?.operationId, service.calls[0].operationId);
    expect(harness.pending?.inDoubt, isTrue);
    expect(find.text(outcomeUnknownTitle), findsOneWidget);
    expect(find.textContaining(denied.title), findsOneWidget);
    expect(find.textContaining(denied.action), findsOneWidget);
    expect(
      find.textContaining('sigue sin saberse si el rancho se creó'),
      findsOneWidget,
    );
    expect(find.textContaining('no se creó'), findsNothing);
    expect(
      find.text('Referencia para soporte: req-ficticia-403'),
      findsOneWidget,
    );
    expectFormLocked(tester);

    await tapSubmit(tester);
    expect(service.calls, hasLength(3));
    expect(service.calls[2].operationId, service.calls[0].operationId);
    expect(service.calls[2].draft.sameContentAs(service.calls[0].draft), true);
  });

  for (final (label, failure) in [
    ('429', rateLimited),
    ('401', accessExpired),
  ]) {
    testWidgets('$label en el primer envío: dice que no se procesó, conserva '
        'el alta y reintenta la misma', (tester) async {
      final service = FakeRanchService()..results.add(failure);
      final harness = await pumpForm(tester, service);
      await fillRequired(tester);
      await tapSubmit(tester);

      expect(harness.pending?.operationId, service.calls.single.operationId);
      expect(harness.pending?.inDoubt, isFalse);
      expect(find.text(notProcessedTitle), findsOneWidget);
      expect(find.text(outcomeUnknownTitle), findsNothing);
      expect(find.textContaining(failure.message.title), findsOneWidget);
      expect(find.textContaining('se manda el mismo envío'), findsOneWidget);
      expect(find.textContaining('no se creó'), findsNothing);
      expectFormLocked(tester);

      // El diálogo de salida no habla de un resultado desconocido.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('¿Salir sin enviar el rancho?'), findsOneWidget);
      await tester.tap(find.text('Quedarme'));
      await tester.pumpAndSettle();

      await tapSubmit(tester);
      expect(service.calls, hasLength(2));
      expect(service.calls[1].operationId, service.calls[0].operationId);
      expect(
        service.calls[1].draft.sameContentAs(service.calls[0].draft),
        true,
      );
      expect(harness.returned.single, isA<RanchCreated>());
      expect(harness.pending, isNull);
    });
  }

  testWidgets('409 IDEMPOTENCY_CONFLICT usa el catálogo y no afirma que el '
      'rancho no se creó', (tester) async {
    final conflict = describeErrorCode('IDEMPOTENCY_CONFLICT');
    final service = FakeRanchService()
      ..results.add(
        RanchCreationConflict(
          message: conflict,
          supportReference: 'req-ficticia-2',
        ),
      );
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    expect(find.byType(CreateRanchPage), findsOneWidget);
    expect(find.text(conflict.title), findsOneWidget);
    expect(find.text(conflict.action), findsOneWidget);
    expect(find.textContaining('no se creó'), findsNothing);
    expect(find.textContaining('se creó.'), findsNothing);
    expect(
      find.text('Referencia para soporte: req-ficticia-2'),
      findsOneWidget,
    );
    // Reintentar con ese identificador daría siempre el mismo 409: el alta
    // en duda se retira.
    expect(harness.pending, isNull);
  });

  testWidgets('el error del país con México seleccionado se anuncia como '
      'error y lleva el foco a la casilla', (tester) async {
    final service = FakeRanchService()
      ..results.add(
        const RanchRejected(
          fieldMessages: {RanchField.country: 'Mensaje ficticio del país.'},
        ),
      );
    await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    final decorator = tester.widget<InputDecorator>(
      find.ancestor(
        of: find.text('México'),
        matching: find.byType(InputDecorator),
      ),
    );
    expect(decorator.decoration.errorText, 'Mensaje ficticio del país.');
    final checkbox = tester.widget<CheckboxListTile>(
      find.byType(CheckboxListTile),
    );
    expect(checkbox.focusNode!.hasFocus, isTrue);
  });

  testWidgets('el error de la zona horaria de la lista se anuncia como error '
      'y lleva el foco a la lista', (tester) async {
    final service = FakeRanchService()
      ..results.add(
        const RanchRejected(
          fieldMessages: {RanchField.timezone: 'Mensaje ficticio de la zona.'},
        ),
      );
    await pumpForm(tester, service);
    await fillRequired(tester);
    await tapSubmit(tester);

    final decorator = tester.widget<InputDecorator>(
      find.descendant(
        of: find.byType(DropdownButtonFormField<String>),
        matching: find.byType(InputDecorator),
      ),
    );
    expect(decorator.decoration.errorText, 'Mensaje ficticio de la zona.');
    final menu = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(menu.focusNode!.hasFocus, isTrue);
  });

  testWidgets('pide confirmación al salir con datos capturados', (
    tester,
  ) async {
    final service = FakeRanchService();
    final harness = await pumpForm(tester, service);
    await enterRanchField(tester, 'Nombre del rancho', newRanchName);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('¿Salir sin crear el rancho?'), findsOneWidget);
    await tester.tap(find.text('Seguir capturando'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsOneWidget);
    expect(find.text(newRanchName), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salir sin crear'));
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(harness.returned.single, isNull);
    expect(service.calls, isEmpty);
  });

  testWidgets('sin datos capturados sale sin preguntar', (tester) async {
    await pumpForm(tester, FakeRanchService());
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('¿Salir sin crear el rancho?'), findsNothing);
    expect(find.byType(CreateRanchPage), findsNothing);
  });

  testWidgets('si la cuenta en sesión cambia, el formulario se cierra sin '
      'enviar nada', (tester) async {
    final service = FakeRanchService();
    final harness = await pumpForm(tester, service);
    await fillRequired(tester);

    harness.session.establish(account: longAccount, memberships: const []);
    await tester.pumpAndSettle();
    expect(find.byType(CreateRanchPage), findsNothing);
    expect(service.calls, isEmpty);
    expect(harness.pending, isNull);
  });

  testWidgets('la ubicación descriptiva respeta el máximo del contrato', (
    tester,
  ) async {
    await pumpForm(tester, FakeRanchService());
    final field = tester.widget<TextField>(ranchField('Cómo llegar'));
    expect(field.maxLength, RanchLimits.locationDescriptionMax);
    expect(
      describeRanchFieldProblem(
        RanchField.locationDescription,
        RanchFieldProblem.tooLong,
      ),
      'Máximo 1,000 caracteres.',
    );
    expect(
      describeRanchFieldProblem(RanchField.name, RanchFieldProblem.tooLong),
      'Máximo 120 caracteres.',
    );
  });
}
