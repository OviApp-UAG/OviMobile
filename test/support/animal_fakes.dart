// Datos sintéticos, doble programable de AnimalService y utilidades del
// formulario «Registrar animal», exclusivos de las pruebas. Todos los datos
// son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/features/animals/animal_catalogs.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import 'fixtures.dart';

/// Identificadores UUID v4 ficticios de las fichas de prueba. Ninguno debe
/// aparecer en pantalla.
const animalIdOne = '1a2b3c4d-0001-4a1b-8c2d-000000000001';
const animalIdTwo = '1a2b3c4d-0002-4a1b-9c2d-000000000002';
const animalIdThree = '1a2b3c4d-0003-4a1b-ac2d-000000000003';
const responsibleIdFixture = '2b3c4d5e-0001-4b2c-8d3e-000000000010';
const evidenceIdFixture = '3c4d5e6f-0001-4c3d-9e4f-000000000020';
const corralIdFixture = '4d5e6f70-0001-4d4e-af50-000000000030';

/// Todos los UUID de las fichas de prueba, para comprobar que no se ven.
const fixtureUuids = [
  animalIdOne,
  animalIdTwo,
  animalIdThree,
  responsibleIdFixture,
  evidenceIdFixture,
  corralIdFixture,
];

/// Faltante pendiente válido en JSON.
Map<String, Object?> missingJson(String field, {String? reason}) => {
  'field': field,
  'motivo': reason ?? 'Motivo ficticio de prueba para $field',
  'responsable_id': responsibleIdFixture,
  'status': 'PENDING',
  'recorded_at': '2026-11-20T18:00:00Z',
  'resolved_at': null,
  'resolution_reason': null,
};

/// Animal válido según el tipo Animal del contrato, con datos ficticios.
Map<String, Object?> animalJson({
  String id = animalIdOne,
  String folio = 'OV-001',
  String sex = 'FEMALE',
  String breed = 'PRUEBA_PELIBUEY',
  String color = 'PRUEBA_BLANCO',
  String entryDate = '2026-11-01',
  String? birthDate = '2024-02-10',
  Map<String, Object?>? estimate,
  String quality = 'COMPLETE',
  String? stage = 'ADULT',
  List<Map<String, Object?>> missing = const [],
  List<String> evidence = const [evidenceIdFixture],
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'version': 1,
  'created_at': '2026-11-20T18:00:00Z',
  'updated_at': '2026-11-20T18:00:00Z',
  'folio': folio,
  'sexo': sex,
  'raza_codigo': breed,
  'color_codigo': color,
  'fecha_ingreso': entryDate,
  'fecha_nacimiento': estimate == null ? birthDate : null,
  'edad_estimada': estimate,
  'estado_inventario': 'ACTIVE',
  'etapa': stage,
  'condicion': 'NO_DIAGNOSIS',
  'estado_registro': quality,
  'faltantes': missing,
  'corral_id': null,
  'evidence_ids': evidence,
  ...extra,
};

AnimalRecord animalRecord({
  String id = animalIdOne,
  String folio = 'OV-001',
  String sex = 'FEMALE',
  String? birthDate = '2024-02-10',
  Map<String, Object?>? estimate,
  String quality = 'COMPLETE',
  List<Map<String, Object?>> missing = const [],
  List<String> evidence = const [evidenceIdFixture],
  Map<String, Object?> extra = const {},
}) => AnimalRecord.tryParse(
  animalJson(
    id: id,
    folio: folio,
    sex: sex,
    birthDate: birthDate,
    estimate: estimate,
    quality: quality,
    missing: missing,
    evidence: evidence,
    extra: extra,
  ),
)!;

/// Catálogo ficticio de raza con códigos de prueba.
AnimalCatalog testBreeds() => AnimalCatalog(
  kind: CatalogKind.breed,
  entries: const [
    CatalogEntry(
      code: 'PRUEBA_PELIBUEY',
      label: 'Pelibuey',
      version: 'prueba-1',
      active: true,
      validFrom: '2026-01-01',
    ),
    CatalogEntry(
      code: 'PRUEBA_KATAHDIN',
      label: 'Katahdin',
      version: 'prueba-1',
      active: true,
      validFrom: '2026-01-01',
    ),
    CatalogEntry(
      code: 'PRUEBA_RETIRADA',
      label: 'Raza retirada de prueba',
      version: 'prueba-0',
      active: false,
      validFrom: '2025-01-01',
      validUntil: '2025-12-31',
    ),
  ],
);

/// Catálogo ficticio de color con códigos de prueba.
AnimalCatalog testColors() => AnimalCatalog(
  kind: CatalogKind.color,
  entries: const [
    CatalogEntry(
      code: 'PRUEBA_BLANCO',
      label: 'Blanco',
      version: 'prueba-1',
      active: true,
      validFrom: '2026-01-01',
    ),
    CatalogEntry(
      code: 'PRUEBA_NEGRO',
      label: 'Negro',
      version: 'prueba-1',
      active: true,
      validFrom: '2026-01-01',
    ),
  ],
);

typedef ListCall = ({String ranchId, int page, int pageSize, String? folio});
typedef RegisterCall = ({
  String ranchId,
  AnimalRegistrationDraft draft,
  String operationId,
  String responsibleId,
});

/// Servicio falso: registra cada llamada y responde con lo programado o,
/// en su defecto, con un inventario en memoria por rancho.
class FakeAnimalService implements AnimalService {
  /// Inventario por rancho para las respuestas por omisión.
  final Map<String, List<AnimalRecord>> animals = {};

  AnimalCatalogResult breedResult = AnimalCatalogLoaded(testBreeds());
  AnimalCatalogResult colorResult = AnimalCatalogLoaded(testColors());

  final List<ListCall> listCalls = [];
  final List<AnimalListResult> listResults = [];
  Completer<AnimalListResult>? pendingList;

  final List<RegisterCall> registerCalls = [];
  final List<AnimalRegistrationResult> registerResults = [];
  Completer<AnimalRegistrationResult>? pendingRegistration;

  final List<String> detailCalls = [];

  @override
  Future<AnimalCatalogResult> loadCatalog(CatalogKind kind) async =>
      kind == CatalogKind.breed ? breedResult : colorResult;

  @override
  Future<AnimalListResult> listAnimals({
    required String ranchId,
    int page = 1,
    int pageSize = animalPageSize,
    String? folio,
  }) {
    listCalls.add((
      ranchId: ranchId,
      page: page,
      pageSize: pageSize,
      folio: folio,
    ));
    final waiting = pendingList;
    if (waiting != null) {
      pendingList = null;
      return waiting.future;
    }
    if (listResults.isNotEmpty) return Future.value(listResults.removeAt(0));
    final all = [
      for (final animal in animals[ranchId] ?? const <AnimalRecord>[])
        if (folio == null ||
            normalizeFolio(animal.folio) == normalizeFolio(folio))
          animal,
    ];
    final total = all.length;
    final totalPages = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
    final start = (page - 1) * pageSize;
    final end = start + pageSize > total ? total : start + pageSize;
    return Future.value(
      AnimalListLoaded(
        animals: all.sublist(start, end),
        pagination: AnimalPagination(
          page: page,
          pageSize: pageSize,
          totalItems: total,
          totalPages: totalPages,
          hasNext: page < totalPages,
          hasPrevious: page > 1,
        ),
      ),
    );
  }

  @override
  Future<AnimalDetailResult> fetchAnimal({
    required String ranchId,
    required String animalId,
  }) async {
    detailCalls.add(animalId);
    for (final animal in animals[ranchId] ?? const <AnimalRecord>[]) {
      if (animal.id == animalId) return AnimalDetailLoaded(animal);
    }
    return const AnimalDetailFailed(
      message: UserMessageFixture.notFound,
      supportReference: 'req-ficticia-ficha',
    );
  }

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
    final waiting = pendingRegistration;
    if (waiting != null) {
      pendingRegistration = null;
      return waiting.future;
    }
    if (registerResults.isNotEmpty) {
      return Future.value(registerResults.removeAt(0));
    }
    final animal = registeredFrom(draft, id: animalIdThree);
    (animals[ranchId] ??= []).add(animal);
    return Future.value(AnimalRegistered(animal: animal));
  }
}

/// Mensajes de prueba con la forma de [UserMessage].
abstract final class UserMessageFixture {
  static const notFound = UserMessage(
    title: 'No se encontró la información solicitada.',
    action: 'Revisa que estés en el rancho correcto e intenta de nuevo.',
  );
  static const timeout = UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  );
}

/// Ficha que devolvería el servidor para [draft]: sin fotografía queda
/// pendiente de evidencia y con faltantes, provisional.
AnimalRecord registeredFrom(
  AnimalRegistrationDraft draft, {
  String id = animalIdThree,
}) => AnimalRecord.tryParse(
  animalJson(
    id: id,
    folio: draft.trimmedFolio,
    sex: draft.sex!.code,
    breed: draft.breedCode!,
    color: draft.colorCode!,
    entryDate: draft.entryDate.trim(),
    birthDate: draft.birthKind == BirthInfoKind.exact
        ? draft.birthDate.trim()
        : null,
    estimate: draft.birthKind == BirthInfoKind.approximate
        ? {
            'edad_anios': int.parse(draft.ageYears.trim()),
            'edad_meses': int.parse(draft.ageMonths.trim()),
            'fecha_estimacion': draft.estimationDate.trim(),
          }
        : null,
    quality: draft.missing.isEmpty ? 'EVIDENCE_PENDING' : 'PROVISIONAL',
    stage: null,
    evidence: const [],
    missing: [for (final item in draft.missing) missingJson(item.field)],
  ),
)!;

/// Borrador válido de una compra con datos completos (sin fotografía).
AnimalRegistrationDraft completeDraft({
  String folio = 'OV-010',
  String ownerId = responsibleIdFixture,
}) => AnimalRegistrationDraft(
  folio: folio,
  sex: AnimalSex.female,
  breedCode: 'PRUEBA_PELIBUEY',
  colorCode: 'PRUEBA_BLANCO',
  entryReason: EntryReason.purchase,
  entryDate: '2026-11-01',
  birthKind: BirthInfoKind.exact,
  birthDate: '2024-02-10',
  weightKind: WeightInfoKind.measured,
  weight: '45.5',
  weightDate: '2026-11-01',
  mother: const ParentInput(
    choice: ParentChoice.unknown,
    reason: 'Comprada sin registro de la madre',
  ),
  father: const ParentInput(
    choice: ParentChoice.unknown,
    reason: 'Comprada sin registro del padre',
  ),
  ownerId: ownerId,
);

/// Sesión con un rancho activo y el perfil y permisos indicados.
SessionController animalSession({
  String profile = 'OWNER',
  Set<String> permissions = const {'animals.view', 'animals.create'},
  Account account = fakeAccount,
  Ranch ranch = ranchOne,
}) => SessionController()
  ..establish(
    account: account,
    memberships: [
      membership(ranch, profile: profile, permissions: permissions),
    ],
  );

/// Botón principal del formulario: «Registrar animal», «Enviando…» o
/// «Reintentar el envío».
Finder registerSubmit() => find.ancestor(
  of: find.textContaining(
    RegExp(r'^(Registrar animal|Enviando…|Reintentar el envío)$'),
  ),
  matching: find.byWidgetPredicate((widget) => widget is FilledButton),
);

/// Lleva [finder] a la vista dentro del primer desplazable.
Future<void> scrollIntoView(WidgetTester tester, Finder finder) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(finder, 150, scrollable: scrollable);
  await tester.pump();
}

/// Escribe [text] en el campo de texto con etiqueta [label].
Future<void> enterAnimalField(
  WidgetTester tester,
  String label,
  String text,
) async {
  final field = find.widgetWithText(TextField, label);
  await scrollIntoView(tester, field);
  await tester.enterText(field, text);
  await tester.pump();
}

/// Elige [option] en la lista con etiqueta [label].
Future<void> chooseAnimalOption(
  WidgetTester tester,
  String label,
  String option,
) async {
  final field = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField),
  );
  await scrollIntoView(tester, field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

/// Captura una compra con fecha exacta, peso y padres desconocidos.
Future<void> fillCompleteForm(
  WidgetTester tester, {
  String folio = 'OV-010',
}) async {
  await enterAnimalField(tester, 'Folio', folio);
  await chooseAnimalOption(tester, 'Sexo', 'Hembra');
  await chooseAnimalOption(tester, 'Raza', 'Pelibuey');
  await chooseAnimalOption(tester, 'Color', 'Blanco');
  await chooseAnimalOption(tester, 'Motivo de ingreso', 'Compra');
  await enterAnimalField(tester, 'Fecha de ingreso', '2026-11-01');
  await chooseAnimalOption(
    tester,
    '¿Qué se sabe del nacimiento?',
    'Fecha exacta de nacimiento',
  );
  await enterAnimalField(tester, 'Fecha de nacimiento', '2024-02-10');
  await chooseAnimalOption(
    tester,
    '¿Se pesó al animal?',
    'Sí, capturar peso y fecha',
  );
  await enterAnimalField(tester, 'Peso en kilogramos', '45,5');
  await enterAnimalField(tester, 'Fecha del peso', '2026-11-01');
  await chooseAnimalOption(tester, 'Madre', 'Desconocida');
  await enterAnimalField(
    tester,
    'Por qué se desconoce la madre',
    'Comprada sin registro de la madre',
  );
  await chooseAnimalOption(tester, 'Padre', 'Desconocido');
  await enterAnimalField(
    tester,
    'Por qué se desconoce el padre',
    'Comprado sin registro del padre',
  );
  final owner = find.text('Soy el propietario de este animal');
  await scrollIntoView(tester, owner);
  await tester.tap(owner);
  await tester.pump();
}

/// Toca el botón principal del formulario.
Future<void> tapRegisterSubmit(WidgetTester tester) async {
  await scrollIntoView(tester, registerSubmit());
  await tester.tap(registerSubmit());
  await tester.pumpAndSettle();
}

/// Comprueba que ningún identificador interno de las fixtures se ve.
void expectNoFixtureUuidVisible() {
  for (final id in fixtureUuids) {
    expect(find.textContaining(id), findsNothing, reason: id);
  }
  // Ningún texto con forma de UUID.
  expect(
    find.textContaining(
      RegExp(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'),
    ),
    findsNothing,
  );
}

/// Fecha fija «hoy» de las pruebas.
const testToday = CalendarDate(2026, 11, 23);
