// Datos sintéticos y doble programable de DietService para las pruebas de
// MOB-033. Los perfiles y fórmulas son ficticios (límites aritméticos del
// ejemplo de las reglas 6.3, sin uso clínico); no son dietas para animales.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/app.dart';
import 'package:ovimobile/features/diets/diet_evidence.dart';
import 'package:ovimobile/features/diets/diet_models.dart';
import 'package:ovimobile/features/diets/diet_service.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

import 'animal_fakes.dart';
import 'fixtures.dart';
import 'pending_intent_fakes.dart';

export 'animal_fakes.dart'
    show animalIdOne, animalIdThree, animalIdTwo, animalRecord, scrollIntoView;

const profileIdQa = '7a1b2c3d-0001-4a1b-8c2d-000000000701';
const profileIdOther = '7a1b2c3d-0002-4a1b-9c2d-000000000702';
const formulaIdAb = '8b2c3d4e-0001-4b2c-8d3e-000000000801';
const formulaIdOther = '8b2c3d4e-0002-4b2c-9d3e-000000000802';
const formulaIdDraft = '8b2c3d4e-0003-4b2c-ad3e-000000000803';
const ingredientIdA = '9c3d4e5f-0001-4c3d-8e4f-000000000901';
const ingredientIdB = '9c3d4e5f-0002-4c3d-9e4f-000000000902';
const evaluationIdOne = 'ad4e5f60-0001-4d4e-8f50-000000000a01';
const assignmentIdOne = 'be5f6071-0001-4e5f-8a61-000000000b01';
const dietOperationOne = 'cf607182-0001-4f60-8b72-000000000c01';
const dietOperationTwo = 'cf607182-0002-4f60-9b72-000000000c02';
const dietOperationThree = 'cf607182-0003-4f60-ab72-000000000c03';

const dietAccount = Account(
  id: 'df718293-0001-4a71-8c83-000000000d01',
  name: 'Persona Ficticia de Nutrición',
);
const otherDietAccount = Account(
  id: 'df718293-0002-4a71-9c83-000000000d02',
  name: 'Otra Persona Ficticia',
);

/// Día fijo de las pruebas.
DateTime dietToday() => DateTime(2026, 12, 1, 10);

Map<String, Object?> profileJson({
  String id = profileIdQa,
  int version = 1,
  String name = 'Perfil QA aritmético',
  String status = 'DRAFT',
  String? source = 'Ejemplo sintético del SRS §6.3',
  String? validFrom = '2026-11-01',
  String? validUntil,
  String category = 'Ensayo aritmético',
  String state = 'Sin uso clínico',
  List<Map<String, Object?>>? limits,
}) => {
  'id': id,
  'version': version,
  'version_resource_id': 'aa1b2c3d-0001-4a1b-8c2d-000000000701',
  'nombre': name,
  'status': status,
  'especie': 'Ovina',
  'categoria': category,
  'situacion_fisiologica': state,
  'fuente': ?source,
  'vigencia_desde': ?validFrom,
  'vigencia_hasta': ?validUntil,
  'limites':
      limits ??
      [
        {
          'nutriente_codigo': 'PB',
          'unidad': 'g/kg',
          'base': 'DM',
          'minimo': 130,
          'maximo': 160,
        },
        {
          'nutriente_codigo': 'EM',
          'unidad': 'MJ/kg',
          'base': 'DM',
          'minimo': '10.5',
          'maximo': '11.5',
        },
      ],
};

Map<String, Object?> formulaJson({
  String id = formulaIdAb,
  int version = 1,
  String name = 'Fórmula ficticia AB',
  String status = 'VALIDATED',
  String? profileId = profileIdQa,
  int? profileVersion = 1,
  String? validFrom = '2026-11-01',
  String? validUntil,
  Object? dailyKg = '1.200000',
}) => {
  'id': id,
  'version': version,
  'nombre': name,
  'base': 'TCO',
  'status': status,
  'ingredientes': [
    {
      'ingrediente_id': ingredientIdA,
      'version': 1,
      'fraccion': '0.600000',
      'nombre': 'Ingrediente ficticio A',
    },
    {
      'ingrediente_id': ingredientIdB,
      'version': 1,
      'fraccion': '0.400000',
      'nombre': 'Ingrediente ficticio B',
    },
  ],
  'perfil_id': ?profileId,
  'perfil_version': ?profileVersion,
  'cantidad_diaria_kg': dailyKg,
  'vigencia_desde': ?validFrom,
  'vigencia_hasta': ?validUntil,
};

Map<String, Object?> evaluationJson({
  String status = 'EVALUABLE',
  String proteinCompliance = 'PASS',
  String energyCompliance = 'PASS',
}) => {
  'id': evaluationIdOne,
  'version': 1,
  'formula_id': formulaIdDraft,
  'formula_version': 1,
  'perfil_id': profileIdQa,
  'perfil_version': 1,
  'status': status,
  'results': [
    {
      'nutriente_codigo': 'PB',
      'valor': 140,
      'unidad': 'g/kg',
      'base': 'DM',
      'minimo': 130,
      'maximo': 160,
      'compliance': proteinCompliance,
    },
    {
      'nutriente_codigo': 'EM',
      'valor': 10.8,
      'unidad': 'MJ/kg',
      'base': 'DM',
      'minimo': 10.5,
      'maximo': 11.5,
      'compliance': energyCompliance,
    },
  ],
  'missing_fields': <String>[],
  'cost_mxn_kg_tco': '7.600000',
};

Map<String, Object?> assignmentJson({
  String id = assignmentIdOne,
  String animalId = animalIdOne,
  String formulaId = formulaIdOther,
  int formulaVersion = 1,
  String status = 'ACTIVE',
  String start = '2026-11-15',
  String? end,
  Object dailyKg = 0.9,
}) => {
  'id': id,
  'version': 1,
  'animal_id': animalId,
  'formula_id': formulaId,
  'formula_version': formulaVersion,
  'cantidad_diaria_kg': dailyKg,
  'fecha_inicio': start,
  'fecha_fin': end,
  'status': status,
};

NutritionProfileView profile([Map<String, Object?>? json]) =>
    NutritionProfileView.tryParse(json ?? profileJson())!;

FormulaVersionView formula([Map<String, Object?>? json]) =>
    FormulaVersionView.tryParse(json ?? formulaJson())!;

DietAssignmentView assignment([Map<String, Object?>? json]) =>
    DietAssignmentView.tryParse(
      json ?? assignmentJson(),
      animalId: (json ?? assignmentJson())['animal_id']! as String,
    )!;

final class SendCall {
  const SendCall(this.path, this.body, this.operationId);
  final String path;
  final Map<String, Object?> body;
  final String operationId;
}

/// Doble de [DietService]. Sin respuestas programadas: listas vacías,
/// envíos aceptados y acuse inexistente.
class FakeDietService implements DietService, DietReviewEvidenceService {
  DietListResult<NutritionProfileView> profiles = const DietListLoaded([]);
  DietListResult<FormulaVersionView> formulas = const DietListLoaded([]);
  final Map<String, DietListResult<DietAssignmentView>> assignments = {};

  final List<SendCall> sendCalls = [];
  final List<DietSendResult> sendResults = [];
  final List<String> lookupCalls = [];
  final List<ReceiptLookupResult> lookupResults = [];
  final List<String> order = [];
  Completer<DietSendResult>? pendingSend;

  final List<DietReviewPdf> reviewPdfs = [];

  @override
  Future<bool> uploadReviewPdf(
    DietReviewDocument document,
    DietReviewPdf pdf, {
    required bool Function() canSend,
  }) async {
    if (!canSend()) return false;
    reviewPdfs.add(pdf);
    return true;
  }

  @override
  Future<DietListResult<NutritionProfileView>> listProfiles({
    required String ranchId,
  }) async => profiles;

  @override
  Future<DietListResult<FormulaVersionView>> listFormulas({
    required String ranchId,
  }) async => formulas;

  DietListResult<IngredientNameView> ingredients = const DietListLoaded([
    IngredientNameView(
      id: ingredientIdA,
      version: 1,
      name: 'Ingrediente ficticio A',
    ),
    IngredientNameView(
      id: ingredientIdB,
      version: 1,
      name: 'Ingrediente ficticio B',
    ),
  ]);

  @override
  Future<DietListResult<IngredientNameView>> listIngredients({
    required String ranchId,
  }) async => ingredients;

  /// Versiones que entrega `fetchFormula`, por clave.
  final Map<String, FormulaVersionView> formulaVersions = {};
  final List<String> fetchCalls = [];

  @override
  Future<FormulaVersionView?> fetchFormula({
    required String ranchId,
    required String formulaId,
    required int version,
  }) async {
    fetchCalls.add(versionKey(formulaId, version));
    return formulaVersions[versionKey(formulaId, version)];
  }

  @override
  Future<DietListResult<DietAssignmentView>> listAssignments({
    required String ranchId,
    required String animalId,
  }) async => assignments[animalId] ?? const DietListLoaded([]);

  @override
  Future<DietSendResult> send({
    required String path,
    required Map<String, Object?> body,
    required String operationId,
  }) async {
    sendCalls.add(SendCall(path, Map.of(body), operationId));
    order.add('send');
    final waiting = pendingSend;
    if (waiting != null) {
      pendingSend = null;
      return waiting.future;
    }
    if (sendResults.isNotEmpty) return sendResults.removeAt(0);
    return DietSendAccepted(data: {'id': assignmentIdOne, 'version': 1});
  }

  @override
  Future<ReceiptLookupResult> lookup(String operationId) async {
    lookupCalls.add(operationId);
    order.add('lookup');
    if (lookupResults.isNotEmpty) return lookupResults.removeAt(0);
    return const ReceiptAbsent(supportReference: 'req-acuse-404');
  }
}

const unknownSend = DietSendUnknown(
  message: UserMessage(
    title: 'El servidor de OviApp tardó demasiado en responder.',
    action: 'Intenta de nuevo en unos minutos.',
  ),
);

/// Sesión con un rancho activo y las concesiones indicadas.
SessionController dietSession({
  Set<String> permissions = const {'animals.view', 'nutrition.view'},
  String profile = 'OWNER',
  Account account = dietAccount,
}) => SessionController()
  ..establish(
    account: account,
    memberships: [
      membership(ranchOne, profile: profile, permissions: permissions),
    ],
  );

FakeAnimalService dietAnimals() => FakeAnimalService()
  ..animals[ranchOne.id] = [
    animalRecord(id: animalIdOne, folio: 'OV-001'),
    animalRecord(id: animalIdTwo, folio: 'OV-002'),
  ];

/// Monta la aplicación con el servicio de nutrición de prueba.
class _TestPdfSource implements EvidenceSource {
  const _TestPdfSource();

  @override
  Future<Uint8List?> select(EvidenceScope scope) async =>
      Uint8List.fromList('%PDF-1.7\n'.codeUnits);
}

Future<MemoryPendingIntentStore> pumpDietApp(
  WidgetTester tester, {
  required SessionController session,
  required FakeDietService service,
  MemoryPendingIntentStore? store,
}) async {
  final intents = store ?? MemoryPendingIntentStore();
  await tester.pumpWidget(
    DietEvidenceSourceScope(
      source: const _TestPdfSource(),
      child: OviApp(
        requireSignIn: false,
        apiConfig: testConfig,
        httpClient: healthyClient(),
        sessionController: session,
        openLocalStore: neverOpensLocalStore,
        animalService: dietAnimals(),
        dietService: service,
        pendingIntentStore: intents,
        sessionNavigation: testSessionNavigation(session),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final state = session.state;
  if (state is ActiveSession && state.memberships.isNotEmpty) {
    await unlockTestSession(tester);
  }
  return intents;
}
