import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_id.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/api_animal_service.dart';
import 'package:ovimobile/features/births/birth_context.dart';
import 'package:ovimobile/features/births/birth_draft.dart';
import 'package:ovimobile/features/births/birth_recovery.dart';
import 'package:ovimobile/features/births/birth_submission.dart';
import 'package:ovimobile/genealogy/api_genealogy.dart';
import 'package:ovimobile/genealogy/genealogy.dart';
import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/storage/capture_intent_coordinator.dart';

import '../support/storage_fakes.dart';

void main() {
  final environment = Platform.environment;
  final base = environment['OVIAPI_TEST_BASE_URL'];
  final email = environment['OVI_MOBILE_SMOKE_EMAIL'];
  final password = environment['OVI_MOBILE_SMOKE_PASSWORD'];

  test(
    'parto móvil conserva el borrador, sincroniza una sola cría y relee el parentesco',
    () async {
      final address = Uri.parse(base!);
      expect(address.scheme, 'http');
      expect(address.host, '127.0.0.1');
      expect(address.port, 54762);
      expect(email, endsWith('@example.test'));
      final config = ApiConfig.parse(base) as ApiConfigured;
      final transport = http.Client();
      addTearDown(transport.close);
      String? token;
      final api = ApiClient(
        config: config,
        httpClient: transport,
        accessTokenProvider: () => token,
      );
      final deviceId = newOperationId();
      final login = await api.post(
        'auth/login/',
        body: {
          'identifier': email,
          'password': password,
          'client_type': 'MOBILE',
          'device_id': deviceId,
          'device_name': 'Ensayo local de parto',
        },
      );
      token = _data(login, 200)['access_token'] as String;
      final me = _data(await api.get('auth/me/'), 200);
      final accountId = me['id']! as String;
      expect(me['device_id'], deviceId);
      final membership = (me['memberships']! as List)
          .cast<Map<String, Object?>>()
          .singleWhere((row) => row['scope_type'] == 'RANCH');
      final ranchId = membership['scope_id']! as String;
      final animals = ApiAnimalService(api);
      final found = await animals.listAnimals(
        ranchId: ranchId,
        folio: 'MOBILE-QA-1',
      );
      expect(found, isA<AnimalListLoaded>());
      final mother = (found as AnimalListLoaded).animals.single;
      final detail = await animals.fetchAnimal(
        ranchId: ranchId,
        animalId: mother.id,
      );
      expect(detail, isA<AnimalDetailLoaded>());
      final pedigree = await loadGenealogy(
        api: api,
        ranchId: ranchId,
        animalId: mother.id,
        isCurrent: () => true,
      );
      expect((pedigree as GenealogyLoaded).pedigree.rootId, mother.id);
      final scope = (accountId: accountId, ranchId: ranchId);
      final motherChoice = (scope: scope, id: mother.id, label: mother.folio);
      final inputs = await loadBirthContext(api, motherChoice, () => true);
      expect(inputs, isNotNull);
      final context = inputs!;
      expect(
        context.pregnancies,
        isNotEmpty,
        reason: 'El seed necesita registrar una gestación confirmada.',
      );
      final draft =
          BirthDraft(
              scope: scope,
              responsibleId: accountId,
              suggestionIsPresumed: true,
            )
            ..changeOrigin(motherChoice, context.pregnancies.single)
            ..date = context.ranchDay
            ..growTo(1);
      final childFolio = 'QA-PARTO-${newOperationId().substring(0, 8)}';
      final child = draft.offspring.single
        ..folio = childFolio
        ..condition = BirthCondition.live
        ..sex = OffspringSex.female
        ..breed = context.breeds.keys.first
        ..color = context.colors.keys.first
        ..weight = '3.2'
        ..unknownReason = 'Sin padre documentado en la gestación de prueba';
      expect(draft.validateOffspring()[child.clientRef], isEmpty);

      final grant = _data(
        await api.post(
          'sync/authorization/',
          body: {
            'device_id': deviceId,
            'ranch_ids': [ranchId],
            'sections': ['BIRTHS', 'INVENTORY', 'IDENTIFICATION'],
          },
        ),
        201,
      );
      final grantId = grant['id']! as String;
      final reference = grant['server_reference_at']! as String;
      final identity = (accountId: accountId, deviceId: deviceId);
      final phone = await FakePhone.create();
      addTearDown(phone.dispose);
      final factory = phone.factory();
      final store = await factory.open(accountId);
      addTearDown(store.close);
      store.bindAccess(
        (
          identity: identity,
          authorizationId: grantId,
          permission: (
            ranchId: ranchId,
            section: 'reproduction',
            capability: OfflineCapability.consult,
          ),
          generation: 1,
          lockGeneration: 1,
        ),
        () => true,
        (permission) =>
            permission.ranchId == ranchId &&
            permission.section == 'reproduction',
        queueMaintenance: (_, _, _) => true,
      );
      final draftId = BirthDraft.newDraftId();
      final drafts = AccountBirthDraftStorage(store);
      await drafts.save(birthDraftRecord(draftId, draft, '1'));
      final submission = BirthSubmission(
        draftId: draftId,
        store: store,
        captureContext: () => {
          'declared_at': reference,
          'server_reference_at': reference,
          'monotonic_elapsed_ms': 0,
          'boot_context_id': newOperationId(),
          'time_confidence': 'CONTRASTABLE',
        },
        isCurrent: () => true,
      );
      final queued = await submission.confirm(draft, context.ranchDay, []);
      expect(queued.status, CaptureConfirmationStatus.confirmed);
      expect((await drafts.list(ranchId)).single.draftId, draftId);
      await store.close();
      final delivery = await factory.open(accountId);
      addTearDown(delivery.close);
      await delivery.deliver(
        api,
        identity,
        () => true,
        (_, _) => fail('El servidor retiró la autorización del ensayo.'),
      );
      await delivery.deliver(
        api,
        identity,
        () => true,
        (_, _) => fail('El servidor retiró la autorización del ensayo.'),
      );
      final receipts = ApiOperationReceiptLookup(api);
      final read = await receipts.lookup(queued.operationId!);
      expect(read, isA<ReceiptFound>());
      final receipt = (read as ReceiptFound).receipt;
      expect(receipt.status, ApiReceiptStatus.evidencePending);
      final birth = _data(
        await api.get('ranches/$ranchId/births/${receipt.resourceId}/'),
        200,
      );
      expect(birth['madre_id'], mother.id);
      expect(birth['nacidos_vivos'], 1);
      expect(birth['mortinatos'], 0);
      final offspring = (birth['crias']! as List)
          .cast<Map<String, Object?>>()
          .single;
      expect(offspring['folio'], childFolio);
      final childTree = await loadGenealogy(
        api: api,
        ranchId: ranchId,
        animalId: offspring['id']! as String,
        isCurrent: () => true,
      );
      final relation = (childTree as GenealogyLoaded).pedigree
          .generation(1)
          .first;
      expect(relation.animalId, mother.id);
      expect(relation.folio, mother.folio);
      final inventory = await animals.listAnimals(
        ranchId: ranchId,
        folio: childFolio,
      );
      expect((inventory as AnimalListLoaded).pagination.totalItems, 1);
    },
    skip: base == null || email == null || password == null
        ? 'Requiere la OviAPI sintética del puerto local 54762.'
        : false,
  );
}

Map<String, Object?> _data(ApiResult result, int status) {
  if (result
      case ApiSuccess(
        statusCode: final code,
        data: final Map<String, Object?> data,
      )
      when code == status) {
    return data;
  }
  final details = result is ApiNormalizedError
      ? '${result.statusCode} ${result.code} ${result.details.map((detail) => detail.field).join(', ')}'
      : result.runtimeType.toString();
  throw StateError(
    'Se esperaba la respuesta HTTP $status, se obtuvo $details.',
  );
}
