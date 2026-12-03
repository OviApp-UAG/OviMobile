// Destino «Animales», ficha y alta de animales (MOB-010: RF-05, RF-15,
// A-04, A-12, A-28). Servicio simulado: OviAPI todavía no tiene estas rutas.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_display.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_record_page.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/animals_page.dart';
import 'package:ovimobile/features/animals/api_animal_service.dart';
import 'package:ovimobile/features/animals/register_animal_page.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/animal_fakes.dart';
import '../support/fixtures.dart';

Future<void> openAnimals(WidgetTester tester) async {
  await tester.tap(find.text('Animales'));
  await tester.pumpAndSettle();
}

Future<void> openAnimalsDirectly(WidgetTester tester) async {
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(
    navigator.push<void>(
      MaterialPageRoute<void>(builder: (_) => const AnimalsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> openRegisterForm(WidgetTester tester) async {
  final button = find.ancestor(
    of: find.text(registerAnimalLabel),
    matching: find.byWidgetPredicate((w) => w is FilledButton),
  );
  await scrollIntoView(tester, button);
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byType(RegisterAnimalPage), findsOneWidget);
}

Future<FakeAnimalService> pumpAnimals(
  WidgetTester tester, {
  FakeAnimalService? service,
  String profile = 'OWNER',
  Set<String> permissions = const {'animals.view', 'animals.create'},
}) async {
  final fake = service ?? FakeAnimalService();
  final session = animalSession(profile: profile, permissions: permissions);
  addTearDown(session.dispose);
  await pumpOviApp(tester, session: session, animalService: fake);
  await openAnimals(tester);
  return fake;
}

void main() {
  group('Estados de la lista', () {
    testWidgets('sin sesión', (tester) async {
      await pumpOviApp(tester, animalService: FakeAnimalService());
      await openAnimals(tester);
      expect(find.text('Todavía no hay una sesión iniciada.'), findsOneWidget);
    });

    testWidgets('sin rancho activo', (tester) async {
      final session = twoRanchSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        animalService: FakeAnimalService(),
      );
      expect(find.text('Animales'), findsNothing);
      await openAnimalsDirectly(tester);
      expect(find.text('No hay un rancho activo.'), findsOneWidget);
    });

    testWidgets('sin permiso de consulta: explicación, no error', (
      tester,
    ) async {
      final service = FakeAnimalService();
      final session = animalSession(permissions: const {'PERMISO_PRUEBA_A'});
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session, animalService: service);
      expect(find.text('Animales'), findsNothing);
      await openAnimalsDirectly(tester);
      expect(
        find.text('Tu vínculo con este rancho no incluye consultar animales.'),
        findsOneWidget,
      );
      expect(service.listCalls, isEmpty);
      expect(find.text(registerAnimalLabel), findsNothing);
    });

    testWidgets('sin servidor configurado', (tester) async {
      final session = animalSession();
      addTearDown(session.dispose);
      await pumpOviApp(
        tester,
        session: session,
        config: const ApiNotConfigured(),
      );
      await openAnimals(tester);
      expect(
        find.text('Esta versión no tiene configurado el servidor de OviApp.'),
        findsOneWidget,
      );
    });

    testWidgets('cargando y luego vacío', (tester) async {
      final service = FakeAnimalService()
        ..pendingList = Completer<AnimalListResult>();
      final waiting = service.pendingList!;
      final session = animalSession();
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session, animalService: service);
      await tester.tap(find.text('Animales'));
      await tester.pump();
      expect(find.text('Consultando los animales…'), findsOneWidget);
      waiting.complete(
        const AnimalListLoaded(
          animals: [],
          pagination: AnimalPagination(
            page: 1,
            pageSize: 25,
            totalItems: 0,
            totalPages: 1,
            hasNext: false,
            hasPrevious: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(noAnimalsText), findsOneWidget);
      expect(service.listCalls.single.folio, isNull);
      expect(service.listCalls.single.ranchId, ranchOne.id);
    });

    testWidgets('error con referencia de soporte y «Reintentar»', (
      tester,
    ) async {
      final service = FakeAnimalService()
        ..listResults.add(
          const AnimalListFailed(
            message: UserMessageFixture.timeout,
            supportReference: 'req-ficticia-lista',
          ),
        )
        ..animals[ranchOne.id] = [animalRecord()];
      await pumpAnimals(tester, service: service);
      expect(find.text(UserMessageFixture.timeout.title), findsOneWidget);
      expect(find.text('Copiar referencia para soporte'), findsOneWidget);
      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      await scrollIntoView(tester, find.text('Folio OV-001'));
      expect(find.text('Folio OV-001'), findsOneWidget);
    });

    testWidgets('lista por folio con sexo, raza y calidad; «Cargar más»; '
        'sin UUID visibles', (tester) async {
      final service = FakeAnimalService()
        ..animals[ranchOne.id] = [
          for (var i = 1; i <= 26; i++)
            animalRecord(
              id:
                  '1a2b3c4d-${i.toString().padLeft(4, '0')}-4a1b-8c2d-'
                  '0000000000${i.toString().padLeft(2, '0')}',
              folio: 'OV-${i.toString().padLeft(3, '0')}',
              quality: i == 1 ? 'EVIDENCE_PENDING' : 'COMPLETE',
            ),
        ];
      await pumpAnimals(tester, service: service);
      expect(find.text('Folio OV-001'), findsOneWidget);
      expect(find.text('Hembra · Pelibuey'), findsWidgets);
      expect(find.text('Registro: Pendiente de evidencia'), findsOneWidget);
      expect(
        find.text('Mostrando 25 de 26 animales, por folio.'),
        findsOneWidget,
      );
      expectNoFixtureUuidVisible();

      final more = find.text('Cargar más');
      await scrollIntoView(tester, more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(service.listCalls.last.page, 2);
      await scrollIntoView(tester, find.text('Folio OV-026'));
      expect(find.text('Folio OV-026'), findsOneWidget);
      expect(find.text('Cargar más'), findsNothing);
      expectNoFixtureUuidVisible();
    });

    testWidgets('búsqueda por folio exacto y «Mostrar todos»', (tester) async {
      final service = FakeAnimalService()
        ..animals[ranchOne.id] = [
          animalRecord(folio: 'OV-001'),
          animalRecord(id: animalIdTwo, folio: 'OV-002'),
        ];
      await pumpAnimals(tester, service: service);

      await tester.enterText(
        find.widgetWithText(TextField, 'Buscar por folio exacto'),
        'ov 2',
      );
      await tester.tap(find.text('Buscar'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.',
        ),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Buscar por folio exacto'),
        ' ov-002 ',
      );
      await tester.tap(find.text('Buscar'));
      await tester.pumpAndSettle();
      expect(service.listCalls.last.folio, 'ov-002');
      await scrollIntoView(tester, find.text('Folio OV-002'));
      expect(find.text('Folio OV-002'), findsOneWidget);
      expect(find.text('Folio OV-001'), findsNothing);

      await scrollIntoView(tester, find.text('Mostrar todos'));
      await tester.tap(find.text('Mostrar todos'));
      await tester.pumpAndSettle();
      expect(service.listCalls.last.folio, isNull);
      await scrollIntoView(tester, find.text('Folio OV-001'));
      expect(find.text('Folio OV-001'), findsOneWidget);
    });

    testWidgets(
      'buscar el folio aparece antes que las herramientas del rancho',
      (tester) async {
        await pumpAnimals(tester);
        final search = find.widgetWithText(
          TextField,
          'Buscar por folio exacto',
        );
        final ranchTools = find.text('Otras tareas del rancho');
        expect(search.hitTestable(), findsOneWidget);
        expect(ranchTools.hitTestable(), findsNothing);
        await scrollIntoView(tester, ranchTools);
        expect(ranchTools.hitTestable(), findsOneWidget);
      },
    );

    testWidgets('trabajador con permiso de alta: se le ofrece (RF-05)', (
      tester,
    ) async {
      await pumpAnimals(tester, profile: 'WORKER');
      expect(find.text(registerAnimalLabel), findsOneWidget);
    });

    testWidgets('solo consulta: sin alta', (tester) async {
      await pumpAnimals(
        tester,
        profile: 'WORKER',
        permissions: const {'animals.view'},
      );
      expect(find.text(registerAnimalLabel), findsNothing);
    });

    testWidgets('dueño sin permiso de alta: sin botón', (tester) async {
      await pumpAnimals(tester, permissions: const {'animals.view'});
      expect(find.text(registerAnimalLabel), findsNothing);
    });
  });

  group('Ficha', () {
    Future<void> openRecord(
      WidgetTester tester,
      AnimalRecord animal, {
      FakeAnimalService? service,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AnimalRecordPage(
            service: service ?? FakeAnimalService(),
            ranchId: ranchOne.id,
            animalId: animal.id,
            initial: animal,
            today: () => DateTime(2026, 11, 23),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('nacimiento exacto: fecha y edad calculada', (tester) async {
      await openRecord(tester, animalRecord());
      // El folio queda una sola vez en la barra superior.
      expect(find.text('Folio OV-001'), findsOneWidget);
      expect(
        find.text('Nacimiento: 10 de febrero de 2024 (fecha exacta).'),
        findsOneWidget,
      );
      expect(find.text('Edad: 2 años y 9 meses.'), findsOneWidget);
      expect(find.textContaining('aproximada'), findsNothing);
      expect(find.text('Raza: Pelibuey'), findsOneWidget);
      expect(find.text('Color: Blanco'), findsOneWidget);
      expect(find.text('Registro: Completo'), findsOneWidget);
      expectNoFixtureUuidVisible();
    });

    testWidgets('edad aproximada: sin fecha de nacimiento derivada', (
      tester,
    ) async {
      await openRecord(
        tester,
        animalRecord(
          estimate: const {
            'edad_anios': 2,
            'edad_meses': 3,
            'fecha_estimacion': '2026-08-23',
          },
        ),
      );
      expect(
        find.text(
          'Edad aproximada: 2 años y 3 meses, estimada el 23 de agosto de '
          '2026.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Edad aproximada hoy: 2 años y 6 meses.'),
        findsOneWidget,
      );
      expect(find.textContaining('Nacimiento:'), findsNothing);
      expect(find.textContaining('Etapa (estimada)'), findsOneWidget);
    });

    testWidgets('sin nacimiento ni estimación', (tester) async {
      await openRecord(tester, animalRecord(birthDate: null));
      expect(
        find.text('Nacimiento sin registrar: no hay fecha ni edad aproximada.'),
        findsOneWidget,
      );
    });

    testWidgets('pendiente de evidencia con faltantes y padres desconocidos '
        '(A-12, A-28)', (tester) async {
      await openRecord(
        tester,
        animalRecord(
          quality: 'EVIDENCE_PENDING',
          evidence: const [],
          missing: [
            missingJson('peso_actual_kg', reason: 'La báscula no servía'),
          ],
          extra: {
            'madre': {
              'tipo': 'UNKNOWN',
              'certeza': 'DECLARED',
              'motivo': 'Comprada sin registro de la madre',
            },
            'padre': {
              'tipo': 'INTERNAL',
              'certeza': 'DOCUMENTED',
              'animal_id': animalIdTwo,
            },
          },
        ),
      );
      expect(find.text('Registro: Pendiente de evidencia'), findsOneWidget);
      expect(find.text('Pendiente de evidencia'), findsOneWidget);
      await scrollIntoView(tester, find.text('Peso actual'));
      expect(find.text('Peso actual'), findsOneWidget);
      expect(find.text('Motivo: La báscula no servía'), findsOneWidget);
      expect(
        find.text('Registrado el 20 de noviembre de 2026.'),
        findsOneWidget,
      );
      await scrollIntoView(tester, find.textContaining('Madre: Desconocida'));
      expect(
        find.text(
          'Madre: Desconocida. Motivo: Comprada sin registro de la madre',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Padre: Animal registrado en OviApp (certeza documentada).'),
        findsOneWidget,
      );
      expectNoFixtureUuidVisible();
    });

    testWidgets('provisional sin fotografías: alerta «Pendiente de '
        'evidencia» (A-12)', (tester) async {
      await openRecord(
        tester,
        animalRecord(
          quality: 'PROVISIONAL',
          evidence: const [],
          missing: [missingJson('sexo')],
        ),
      );
      expect(find.text('Registro: Provisional'), findsOneWidget);
      expect(find.text('Pendiente de evidencia'), findsOneWidget);
      expect(find.textContaining(animalPhotoLaterText), findsOneWidget);
      expect(find.textContaining('Se agrega a esta misma'), findsNothing);
    });

    testWidgets('campos omitidos por permiso: no se afirma «sin registrar» '
        'ni «sin calcular»', (tester) async {
      final json = animalJson()
        ..remove('corral_id')
        ..remove('fecha_nacimiento')
        ..remove('edad_estimada')
        ..remove('etapa');
      await openRecord(tester, AnimalRecord.tryParse(json)!);
      expect(find.text(birthInfoWithheldText), findsOneWidget);
      expect(find.text(stageWithheldText), findsOneWidget);
      expect(find.textContaining('sin registrar'), findsNothing);
      expect(find.textContaining('sin calcular'), findsNothing);
      expect(find.textContaining('(estimada)'), findsNothing);
      expect(find.textContaining('corral'), findsNothing);
      expectNoFixtureUuidVisible();
    });

    testWidgets('código de raza inactivo o desconocido', (tester) async {
      await openRecord(
        tester,
        AnimalRecord.tryParse(
          animalJson(breed: 'PRUEBA_RETIRADA', color: 'PRUEBA_DESCONOCIDO'),
        )!,
      );
      expect(find.text('Raza: Raza retirada de prueba'), findsOneWidget);
      expect(
        find.text('Color: Código no reconocido: PRUEBA_DESCONOCIDO'),
        findsOneWidget,
      );
    });
  });

  group('Alta', () {
    testWidgets('compra completa: envía el borrador y muestra un resultado '
        'veraz con «Ver ficha»', (tester) async {
      final service = await pumpAnimals(tester);
      await openRegisterForm(tester);
      expect(
        find.text('La fotografía todavía no se puede adjuntar'),
        findsOneWidget,
      );
      await fillCompleteForm(tester);
      await scrollIntoView(tester, find.text('Quedará pendiente:'));
      expect(
        find.text('• Fotografía: se enviará sin fotografía.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('quedará «Pendiente de evidencia»'),
        findsNothing,
      );
      expect(find.textContaining('completa'), findsNothing);
      await tapRegisterSubmit(tester);

      final call = service.registerCalls.single;
      expect(call.ranchId, ranchOne.id);
      expect(call.responsibleId, fakeAccount.id);
      expect(call.draft.ownerId, fakeAccount.id);
      final body = call.draft.toJson(
        operationId: call.operationId,
        responsibleId: call.responsibleId,
      );
      expect(body['folio'], 'OV-010');
      expect(body['peso_actual_kg'], 45.5);
      expect(body['faltantes'], [
        {
          'field': 'evidence_ids',
          'motivo': 'El formulario de alta no permite adjuntar la fotografía.',
          'responsable_id': fakeAccount.id,
        },
      ]);
      expect((body['madre'] as Map)['tipo'], 'UNKNOWN');

      expect(find.byType(RegisterAnimalPage), findsNothing);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
      expect(
        find.textContaining(
          'Calidad del registro según el servidor: Pendiente de evidencia.',
        ),
        findsOneWidget,
      );
      await scrollIntoView(tester, find.text('Folio OV-010'));
      expect(find.text('Folio OV-010'), findsOneWidget);
      await scrollIntoView(tester, find.text('Ver ficha'));
      await tester.tap(find.text('Ver ficha'));
      await tester.pumpAndSettle();
      expect(find.byType(AnimalRecordPage), findsOneWidget);
      expect(find.text('Pendiente de evidencia'), findsOneWidget);
      expectNoFixtureUuidVisible();
    });

    testWidgets('datos faltantes: errores por campo, aviso y foco en el '
        'primero', (tester) async {
      final service = await pumpAnimals(tester);
      await openRegisterForm(tester);
      await enterAnimalField(tester, 'Folio', 'OV 1');
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, isEmpty);
      expect(find.text('Revisa los datos marcados.'), findsOneWidget);
      expect(
        find.text(
          'Folio: usa de 1 a 20 letras, dígitos, guiones o guiones bajos.',
        ),
        findsOneWidget,
      );
      final folio = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Folio'),
      );
      expect(folio.focusNode!.hasFocus, isTrue);
    });

    testWidgets('folio ocupado (A-04): queda editable y lo dice en el folio', (
      tester,
    ) async {
      final service = FakeAnimalService()
        ..registerResults.add(
          const AnimalRegistrationRejected(
            fieldMessages: {AnimalFormField.folio: folioTakenMessage},
            folioConflict: true,
          ),
        );
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await fillCompleteForm(tester, folio: 'ABC-1');
      await tapRegisterSubmit(tester);
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(
        find.text('El animal no se registró: el folio ya está ocupado.'),
        findsOneWidget,
      );
      expect(find.text(folioTakenMessage), findsOneWidget);
      // Editable: se corrige y el siguiente envío es otra operación.
      await enterAnimalField(tester, 'Folio', 'ABC-2');
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(2));
      expect(
        service.registerCalls[0].operationId,
        isNot(service.registerCalls[1].operationId),
      );
      expect(service.registerCalls[1].draft.trimmedFolio, 'ABC-2');
      expect(find.text('Animal registrado con folio ABC-2.'), findsOneWidget);
    });

    testWidgets('resultado desconocido: congelado, aviso en la lista y '
        'reintento con el mismo envío', (tester) async {
      final service = FakeAnimalService()
        ..registerResults.add(
          const AnimalRegistrationFailed(
            message: UserMessageFixture.timeout,
            kind: AnimalRegistrationFailureKind.outcomeUnknown,
            supportReference: 'req-ficticia-alta',
          ),
        );
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);

      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      expect(find.text('Copiar referencia para soporte'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(animalRetrySubmitLabel), findsOneWidget);
      expect(find.text('Datos enviados'), findsOneWidget);
      expectNoFixtureUuidVisible();

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        find.text('¿Salir sin saber si el animal se registró?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
      // Otra alta con el mismo folio normalizado está bloqueada.
      await openRegisterForm(tester);
      await fillCompleteForm(tester, folio: 'ov-010');
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(1));
      expect(
        find.textContaining('Ya hay un alta con este folio esperando'),
        findsOneWidget,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir sin registrar'));
      await tester.pumpAndSettle();

      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(2));
      expect(
        service.registerCalls[1].operationId,
        service.registerCalls[0].operationId,
      );
      expect(
        service.registerCalls[1].draft,
        same(service.registerCalls[0].draft),
      );
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
    });

    testWidgets('en revisión (202): no se afirma que se registró', (
      tester,
    ) async {
      final service = FakeAnimalService()
        ..registerResults.add(
          const AnimalRegistrationUnderReview(folio: 'OV-010'),
        );
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      expect(
        find.text('El alta del folio OV-010 quedó en revisión.'),
        findsOneWidget,
      );
      expect(find.textContaining('Animal registrado'), findsNothing);
    });

    testWidgets('progenitor del rancho por folio; un macho no puede ser la '
        'madre', (tester) async {
      final service = FakeAnimalService()
        ..animals[ranchOne.id] = [
          animalRecord(id: animalIdTwo, folio: 'OV-002', sex: 'MALE'),
        ];
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await chooseAnimalOption(tester, 'Madre', 'Animal de este rancho');
      await enterAnimalField(tester, 'Folio de la madre', 'ov-002');
      await scrollIntoView(tester, find.text('Buscar madre'));
      await tester.tap(find.text('Buscar madre'));
      await tester.pumpAndSettle();
      expect(service.listCalls.last.folio, 'ov-002');
      expect(service.listCalls.last.pageSize, 1);
      expect(find.text('Encontrado: folio OV-002, macho.'), findsOneWidget);
      await tapRegisterSubmit(tester);
      expect(
        find.text(
          'Ese animal está registrado como macho; no puede ser la madre.',
        ),
        findsOneWidget,
      );
      // La verificación genética no se ofrece.
      await chooseAnimalOption(tester, 'Certeza de la filiación', 'Declarada');
      expect(find.text('Verificada genéticamente'), findsNothing);
      expectNoFixtureUuidVisible();
    });
  });

  group('Alta conservada (ADR-005): 401, 429 y 4xx tras un resultado '
      'desconocido', () {
    Future<void> submitNew(WidgetTester tester) async {
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
    }

    void expectSameOperation(FakeAnimalService service, int calls) {
      expect(service.registerCalls, hasLength(calls));
      for (final call in service.registerCalls) {
        expect(call.operationId, service.registerCalls.first.operationId);
        expect(call.draft, same(service.registerCalls.first.draft));
      }
    }

    void expectFrozen() {
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(animalRetrySubmitLabel), findsOneWidget);
      expect(_registerButton(), findsNothing);
    }

    testWidgets('tiempo agotado y luego 429: sigue congelado, sin «no se '
        'registró», y el siguiente reintento usa el mismo envío', (
      tester,
    ) async {
      final service = FakeAnimalService()
        ..registerResults.addAll([_timeout, _rateLimited]);
      await pumpAnimals(tester, service: service);
      await submitNew(tester);
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      expectFrozen();

      await tapRegisterSubmit(tester);
      expectSameOperation(service, 2);
      expectFrozen();
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      expect(find.text(animalNotProcessedTitle), findsNothing);
      expect(find.textContaining('no se registró'), findsNothing);
      expect(find.textContaining(_rateLimited.message.title), findsOneWidget);
      expect(find.textContaining('sigue sin saberse'), findsOneWidget);
      expect(find.text('Copiar referencia para soporte'), findsOneWidget);

      await tapRegisterSubmit(tester);
      expectSameOperation(service, 3);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
    });

    testWidgets('401 en el primer envío: no se procesó; congelado y el '
        'aviso de la lista lo dice; reintento con el mismo envío', (
      tester,
    ) async {
      final service = FakeAnimalService()..registerResults.add(_unauthorized);
      await pumpAnimals(tester, service: service);
      await submitNew(tester);
      expectFrozen();
      expect(find.text(animalNotProcessedTitle), findsOneWidget);
      expect(find.text(animalOutcomeUnknownTitle), findsNothing);
      expect(find.textContaining(_unauthorized.message.title), findsOneWidget);
      expect(find.textContaining('se manda el mismo envío'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(
        find.text(pendingAnimalNotProcessedTitle('OV-010')),
        findsOneWidget,
      );
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);

      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expectFrozen();
      await tapRegisterSubmit(tester);
      expectSameOperation(service, 2);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
    });

    testWidgets('403 tras un resultado desconocido: mensaje del catálogo, '
        'sigue sin saberse y se conserva; en la lista también', (tester) async {
      final service = FakeAnimalService()
        ..registerResults.addAll([_timeout, _forbidden]);
      await pumpAnimals(tester, service: service);
      await submitNew(tester);
      await tapRegisterSubmit(tester);
      expectSameOperation(service, 2);
      expectFrozen();
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      expect(find.textContaining(_forbidden.message.title), findsOneWidget);
      expect(find.textContaining('sigue sin saberse'), findsOneWidget);
      expect(find.textContaining('no se registró'), findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
      expect(find.textContaining(_forbidden.message.title), findsOneWidget);
      expect(find.textContaining('no se registró'), findsNothing);
    });

    testWidgets('403 en el primer envío: rechazo conocido, formulario '
        'editable', (tester) async {
      final service = FakeAnimalService()..registerResults.add(_forbidden);
      await pumpAnimals(tester, service: service);
      await submitNew(tester);
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(find.textContaining('El animal no se registró'), findsOneWidget);
      expect(find.text(registerAnimalLabel), findsWidgets);
      expect(find.text(animalRetrySubmitLabel), findsNothing);
    });

    testWidgets('409 IDEMPOTENCY_CONFLICT: solo lectura, sin reenvío y con '
        '«Volver a la lista»', (tester) async {
      final service = FakeAnimalService()
        ..registerResults.addAll([
          _timeout,
          const AnimalRegistrationConflict(
            message: UserMessage(
              title:
                  'Esta operación ya se había enviado antes con otros datos.',
              action:
                  'Los datos nuevos no se guardaron. Revisa lo que quedó '
                  'registrado del primer envío antes de intentar de nuevo.',
            ),
          ),
        ]);
      await pumpAnimals(tester, service: service);
      await submitNew(tester);
      await tapRegisterSubmit(tester);
      expectSameOperation(service, 2);
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(
        find.text('Esta operación ya se había enviado antes con otros datos.'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.text(animalRetrySubmitLabel), findsNothing);
      expect(_registerButton(), findsNothing);
      expect(find.text('Datos enviados'), findsOneWidget);

      final back = find.text(animalBackToListLabel);
      await scrollIntoView(tester, back);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byType(RegisterAnimalPage), findsNothing);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
      expect(
        find.textContaining('Busca el folio en esta lista'),
        findsOneWidget,
      );
      expect(service.registerCalls, hasLength(2));
    });

    testWidgets('un mensaje del servidor sobre un dato que no está en '
        'pantalla va al panel general', (tester) async {
      final service = _ApiRegisterService(
        (_) => _failureResponse(400, 'VALIDATION_ERROR', [
          {
            'field': 'peso_actual_kg',
            'code': 'REQUIRED',
            'message': 'Mensaje ficticio sobre el peso.',
          },
        ]),
      );
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await chooseAnimalOption(
        tester,
        '¿Se pesó al animal?',
        'No se pudo pesar',
      );
      await enterAnimalField(
        tester,
        'Por qué no se pudo pesar',
        'La báscula no estaba disponible',
      );
      await tapRegisterSubmit(tester);
      expect(
        find.text('El animal no se registró. Revisa los datos.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Mensaje ficticio sobre el peso.'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextField, 'Peso en kilogramos'),
        findsNothing,
      );
    });
  });

  group('Navegación protegida', () {
    testWidgets('doble toque en «Registrar animal» abre una sola página', (
      tester,
    ) async {
      await pumpAnimals(tester);
      final button = find.ancestor(
        of: find.text(registerAnimalLabel),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      );
      await scrollIntoView(tester, button);
      await tester.tap(button);
      await tester.tap(button, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        find.byType(RegisterAnimalPage, skipOffstage: false),
        findsNothing,
      );
      // Al cerrarse, se puede volver a abrir.
      await openRegisterForm(tester);
    });

    testWidgets('doble toque en «Reintentar» de la lista abre una sola '
        'página', (tester) async {
      final service = FakeAnimalService()..registerResults.add(_timeout);
      await pumpAnimals(tester, service: service);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();

      final retry = find.text('Reintentar');
      await scrollIntoView(tester, retry);
      await tester.tap(retry);
      await tester.tap(retry, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(RegisterAnimalPage), findsOneWidget);
      expect(service.registerCalls, hasLength(1));
      // Al salir no queda otra página debajo.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(
        find.byType(RegisterAnimalPage, skipOffstage: false),
        findsNothing,
      );
    });
  });

  group('Aislamiento por rancho y cuenta', () {
    const perms = {'animals.view', 'animals.create'};

    SessionController twoOwnedRanches() => SessionController()
      ..establish(
        account: fakeAccount,
        memberships: [
          membership(ranchOne, permissions: perms),
          membership(ranchTwo, permissions: perms),
        ],
        activeRanchId: ranchOne.id,
      );

    testWidgets('alta en curso, cambio de rancho y regreso: el aviso solo '
        'está en su rancho y «Reintentar» usa el mismo envío, sin envío '
        'doble', (tester) async {
      final session = twoOwnedRanches();
      addTearDown(session.dispose);
      final service = FakeAnimalService()
        ..pendingRegistration = Completer<AnimalRegistrationResult>();
      final waiting = service.pendingRegistration!;
      await pumpOviApp(tester, session: session, animalService: service);
      await openAnimals(tester);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await scrollIntoView(tester, registerSubmit());
      await tester.tap(registerSubmit());
      await tester.pump();
      expect(find.text('Enviando…'), findsOneWidget);
      expect(service.registerCalls, hasLength(1));

      session.selectRanch(ranchTwo.id);
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      expect(find.byType(RegisterAnimalPage), findsNothing);
      await unlockTestSession(tester);
      await openAnimals(tester);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
      expect(find.textContaining('OV-010'), findsNothing);

      // El resultado llega mientras se trabaja en el otro rancho.
      waiting.complete(_timeout);
      await tester.pumpAndSettle();
      expect(find.textContaining('OV-010'), findsNothing);

      session.selectRanch(ranchOne.id);
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openAnimals(tester);
      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
      expect(service.registerCalls, hasLength(1));

      await scrollIntoView(tester, find.text('Reintentar'));
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text(animalOutcomeUnknownTitle), findsOneWidget);
      await tapRegisterSubmit(tester);
      expect(service.registerCalls, hasLength(2));
      expect(
        service.registerCalls[1].operationId,
        service.registerCalls[0].operationId,
      );
      expect(
        service.registerCalls[1].draft,
        same(service.registerCalls[0].draft),
      );
      expect(service.registerCalls[1].ranchId, ranchOne.id);
      expect(find.text('Animal registrado con folio OV-010.'), findsOneWidget);
    });

    testWidgets('otra cuenta no ve el alta en duda; al volver la primera '
        'reaparece', (tester) async {
      final session = animalSession();
      addTearDown(session.dispose);
      final service = FakeAnimalService()..registerResults.add(_timeout);
      await pumpOviApp(tester, session: session, animalService: service);
      await openAnimals(tester);
      await openRegisterForm(tester);
      await fillCompleteForm(tester);
      await tapRegisterSubmit(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salir'));
      await tester.pumpAndSettle();
      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);

      session.establish(
        account: longAccount,
        memberships: [membership(ranchOne, permissions: perms)],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sesión bloqueada'), findsOneWidget);
      await unlockTestSession(tester);
      await openAnimals(tester);
      expect(find.text(pendingAnimalTitle('OV-010')), findsNothing);
      expect(find.textContaining('OV-010'), findsNothing);
      // La otra cuenta captura un formulario vacío y editable.
      await openRegisterForm(tester);
      expect(find.text(animalOutcomeUnknownTitle), findsNothing);
      expect(find.widgetWithText(TextField, 'Folio'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      session.establish(
        account: fakeAccount,
        memberships: [membership(ranchOne, permissions: perms)],
        activeRanchId: ranchOne.id,
      );
      await tester.pumpAndSettle();
      await unlockTestSession(tester);
      await openAnimals(tester);
      expect(find.text(pendingAnimalTitle('OV-010')), findsOneWidget);
      expect(service.registerCalls, hasLength(1));
    });

    testWidgets('una respuesta de lista que llega tarde tras cambiar el '
        'filtro se descarta', (tester) async {
      final late = Completer<AnimalListResult>();
      final service = FakeAnimalService()
        ..animals[ranchOne.id] = [
          animalRecord(folio: 'OV-001'),
          animalRecord(id: animalIdTwo, folio: 'OV-002'),
        ]
        ..pendingList = late;
      final session = animalSession();
      addTearDown(session.dispose);
      await pumpOviApp(tester, session: session, animalService: service);
      await tester.tap(find.text('Animales'));
      await tester.pump();
      expect(find.text('Consultando los animales…'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Buscar por folio exacto'),
        'OV-002',
      );
      await tester.tap(find.text('Buscar'));
      await tester.pumpAndSettle();
      expect(service.listCalls.last.folio, 'OV-002');
      expect(
        find.text('Resultado de la búsqueda del folio OV-002.'),
        findsOneWidget,
      );

      // Llega la respuesta de la consulta anterior, sin filtro.
      late.complete(
        AnimalListLoaded(
          animals: [
            animalRecord(folio: 'OV-001'),
            animalRecord(id: animalIdThree, folio: 'OV-999'),
          ],
          pagination: const AnimalPagination(
            page: 1,
            pageSize: 25,
            totalItems: 2,
            totalPages: 1,
            hasNext: false,
            hasPrevious: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Folio OV-999'), findsNothing);
      expect(find.text('Folio OV-001'), findsNothing);
      expect(
        find.text('Resultado de la búsqueda del folio OV-002.'),
        findsOneWidget,
      );
      await scrollIntoView(tester, find.text('Folio OV-002'));
      expect(find.text('Folio OV-002'), findsOneWidget);
    });
  });
}

const _timeout = AnimalRegistrationFailed(
  message: UserMessageFixture.timeout,
  kind: AnimalRegistrationFailureKind.outcomeUnknown,
  supportReference: 'req-ficticia-tiempo',
);

const _rateLimited = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'Se hicieron demasiadas solicitudes en poco tiempo.',
    action: 'Espera unos minutos antes de intentar de nuevo.',
  ),
  kind: AnimalRegistrationFailureKind.notProcessed,
  supportReference: 'req-ficticia-429',
);

const _unauthorized = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'Tu acceso ya no es válido.',
    action: 'Vuelve a iniciar sesión para continuar.',
  ),
  kind: AnimalRegistrationFailureKind.notProcessed,
);

const _forbidden = AnimalRegistrationFailed(
  message: UserMessage(
    title: 'No tienes permiso para esta acción en el rancho activo.',
    action: 'Si lo necesitas, pide al dueño del rancho que te lo conceda.',
  ),
  kind: AnimalRegistrationFailureKind.knownRejection,
);

http.Response _failureResponse(
  int status,
  String code,
  List<Map<String, Object?>> details,
) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'success': false,
      'error': {
        'code': code,
        'message': 'Mensaje ficticio del servidor.',
        'details': details,
      },
      'meta': {'request_id': 'req-ficticia-400'},
    }),
  ),
  status,
  headers: {
    'content-type': 'application/json',
    'x-request-id': 'req-ficticia-400',
  },
);

/// Servicio falso cuyo alta pasa por [ApiAnimalService] con una respuesta
/// HTTP simulada, para probar la asignación de rutas de `error.details`.
final class _ApiRegisterService extends FakeAnimalService {
  _ApiRegisterService(http.Response Function(http.Request) handler)
    : _api = ApiAnimalService(
        ApiClient(
          config: testConfig,
          httpClient: MockClient((request) async => handler(request)),
          accessTokenProvider: () => 'token-de-prueba',
        ),
      );

  final ApiAnimalService _api;

  @override
  Future<AnimalRegistrationResult> registerAnimal({
    required String ranchId,
    required AnimalRegistrationDraft draft,
    required String operationId,
    required String responsibleId,
  }) {
    registerCalls.add((
      ranchId: ranchId,
      draft: draft,
      operationId: operationId,
      responsibleId: responsibleId,
    ));
    return _api.registerAnimal(
      ranchId: ranchId,
      draft: draft,
      operationId: operationId,
      responsibleId: responsibleId,
    );
  }
}

/// Botón «Registrar animal» del formulario (no el título de la barra).
Finder _registerButton() => find.ancestor(
  of: find.text(registerAnimalLabel),
  matching: find.byWidgetPredicate((widget) => widget is FilledButton),
);
