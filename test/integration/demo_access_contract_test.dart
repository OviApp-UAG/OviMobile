import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ovimobile/affiliations/affiliation_models.dart';
import 'package:ovimobile/affiliations/affiliation_service.dart';
import 'package:ovimobile/affiliations/api_affiliation_service.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/operation_id.dart';
import 'package:ovimobile/auth/auth_services.dart';
import 'package:ovimobile/auth/mobile_access_session.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/animals/animal_draft.dart';
import 'package:ovimobile/features/animals/animal_fields.dart';
import 'package:ovimobile/features/animals/animal_models.dart';
import 'package:ovimobile/features/animals/animal_service.dart';
import 'package:ovimobile/features/animals/api_animal_service.dart';
import 'package:ovimobile/features/commercial/api_commercial_service.dart';
import 'package:ovimobile/features/commercial/commercial_models.dart';
import 'package:ovimobile/features/diets/api_diet_service.dart';
import 'package:ovimobile/features/diets/diet_models.dart';
import 'package:ovimobile/features/diets/diet_service.dart';
import 'package:ovimobile/features/exports/online_export_gateway.dart';
import 'package:ovimobile/features/finances/api_finance_service.dart';
import 'package:ovimobile/features/finances/finance_models.dart';
import 'package:ovimobile/features/health/api_health_service.dart';
import 'package:ovimobile/features/health/health_models.dart';
import 'package:ovimobile/features/health/health_service.dart';
import 'package:ovimobile/people/api_people_service.dart';
import 'package:ovimobile/people/people_grants.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/ranches/api_ranch_service.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/ranches/ranch_service.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/session_exit_fakes.dart';

final class _MemoryAuthStorage implements MobileSessionStorage {
  final _entries = <String, String>{};

  @override
  Future<String?> read(String entry) async => _entries[entry];

  @override
  Future<void> write(String entry, String value) async {
    _entries[entry] = value;
  }

  @override
  Future<void> delete(String entry) async {
    _entries.remove(entry);
  }
}

void main() {
  final environment = Platform.environment;
  final log = environment['OVI_DEMO_VERIFICATION_LOG'];
  final password = environment['OVI_DEMO_NEW_CONTACT_PASSWORD'];
  final base = environment['OVIAPI_TEST_BASE_URL'];
  test(
    'cliente móvil registra, verifica y recupera el alta idempotente del primer rancho',
    () async {
      final address = Uri.parse(base!);
      expect(address.host, '127.0.0.1');
      expect(address.port, 54762);
      final config = ApiConfig.parse(base) as ApiConfigured;
      final client = http.Client();
      final session = SessionController();
      addTearDown(client.close);
      addTearDown(session.dispose);
      final auth = MobileAccessSession(
        config: config,
        httpClient: client,
        session: session,
        storage: _MemoryAuthStorage(),
        exitStore: MemoryExitStore(),
        noticeVersion: 'aviso-demo-sintetico',
        noticeText: 'Aviso del entorno sintético de demostración local.',
      );
      const email = 'incorporacion.mobile@example.test';
      const phone = '+12025550137';
      expect(
        await auth.register(
          name: 'Productora de prueba',
          email: email,
          phone: phone,
          password: password!,
          acceptedNoticeVersion: 'aviso-demo-sintetico',
        ),
        AccessResult.registered,
      );
      expect(
        await auth.signIn(identifier: phone, password: password),
        AccessResult.authenticated,
      );
      final initial = session.state as ActiveSession;
      expect(initial.memberships, isEmpty);
      expect(initial.account.needsContactVerification, isTrue);
      final contacts = (await auth.loadPendingContacts(initial))!;
      expect(contacts.phone, phone);
      expect(
        await contacts.service.sendCode(ContactChannel.phone, phone),
        VerificationSendResult.sent,
      );
      final delivery = RegExp(r'DESARROLLO:.*PHONE para \+12\*+37: ([0-9]{6})')
          .allMatches(await File(log!).readAsString())
          .last
          .group(1)!;
      final verified = await contacts.service.verifyCode(
        ContactChannel.phone,
        phone,
        delivery,
      );
      expect(verified == VerificationResult.verified, isTrue);
      expect(await auth.refreshVerifiedProfile(initial), isTrue);
      final accountOnly = session.state as ActiveSession;
      expect(accountOnly.account.phoneVerified, isTrue);
      expect(accountOnly.memberships, isEmpty);

      final api = ApiClient(
        config: config,
        httpClient: client,
        accessTokenProvider: auth.accessToken,
      );
      final ranches = ApiRanchService(api);
      final draft = RanchDraft(
        name: 'Rancho móvil de demostración',
        country: 'MX',
        state: 'Jalisco',
        municipality: 'Municipio QA',
        locality: 'Localidad QA',
        locationDescription: 'Ubicación de prueba',
        timezone: 'America/Mexico_City',
      );
      final operation = newOperationId();
      final created = await ranches.createRanch(draft, operationId: operation);
      expect(created, isA<RanchCreated>());
      final ranchId = (created as RanchCreated).ranch.id;
      final repeated = await ranches.createRanch(draft, operationId: operation);
      expect((repeated as RanchCreated).ranch.id, ranchId);
      expect(
        await auth.refreshMembership(accountOnly.account.id, ranchId),
        isTrue,
      );
      final active = session.state as ActiveSession;
      expect(active.memberships, hasLength(1));
      expect(active.activeRanch?.id, ranchId);
      expect(active.effectivePermissions, contains('animal.read'));
      expect(await auth.verifyOnlineProfile(active), isTrue);
      expect(await auth.reauthenticate(active, password), isTrue);

      final now = DateTime.now();
      final today = CalendarDate(now.year, now.month, now.day);
      final date = now.toIso8601String().split('T').first;
      final animals = ApiAnimalService(api);
      final animalDraft = AnimalRegistrationDraft(
        folio: 'MOBILE-ALTA-QA',
        sex: AnimalSex.female,
        breedCode: 'PELIBUEY',
        colorCode: 'BLANCO',
        entryReason: EntryReason.purchase,
        entryDate: date,
        birthKind: BirthInfoKind.exact,
        birthDate: '2025-01-15',
        weightKind: WeightInfoKind.measured,
        weight: '31.5',
        weightDate: date,
        ownerId: active.account.id,
        mother: const ParentInput(
          choice: ParentChoice.unknown,
          reason: 'Sin antecedente materno disponible.',
        ),
        father: const ParentInput(
          choice: ParentChoice.unknown,
          reason: 'Sin antecedente paterno disponible.',
        ),
      );
      expect(animalDraft.validate(today), isEmpty);
      final animalOperation = newOperationId();
      Future<AnimalRegistrationResult> saveAnimal() => animals.registerAnimal(
        ranchId: ranchId,
        draft: animalDraft,
        operationId: animalOperation,
        responsibleId: active.account.id,
      );
      final registered = await saveAnimal();
      expect(registered, isA<AnimalRegistered>());
      final animal = (registered as AnimalRegistered).animal;
      expect((await saveAnimal() as AnimalRegistered).animal.id, animal.id);
      final matching = await animals.listAnimals(
        ranchId: ranchId,
        folio: animal.folio,
      ) as AnimalListLoaded;
      expect(matching.animals.single.id, animal.id);
      final detail = await animals.fetchAnimal(
        ranchId: ranchId,
        animalId: animal.id,
      ) as AnimalDetailLoaded;
      expect(detail.animal.folio, animalDraft.folio);

      final health = ApiHealthService(api);
      final products = await health.listProducts(
        name: 'Producto sintético QA',
      ) as HealthProductsLoaded;
      final product = products.products.single;
      final healthInput = HealthCaptureInput(
        kind: HealthCaptureKind.individual,
        animal: CaptureAnimal(id: animal.id, folio: animal.folio),
        date: date,
        product: product,
        quantity: '2.5',
        unit: product.unit,
        route: 'IM',
        reason: 'Aplicación de ensayo con datos sintéticos.',
        responsible: Applicator(userId: active.account.id, label: 'Productora'),
      );
      final validated = validateHealthInput(
        healthInput,
        today: today,
        canValidateClinical: false,
        ranchId: ranchId,
        transcriberName: 'Productora',
      );
      expect(validated.errors, isEmpty);
      final treatmentOperation = newOperationId();
      for (var submission = 0; submission < 2; submission++) {
        expect(
          await health.submit(
            operationId: treatmentOperation,
            capture: validated.capture!,
          ),
          isA<HealthCaptureAccepted>(),
        );
      }
      final treatments = await health.listTreatments(
        ranchId: ranchId,
        animalId: animal.id,
      ) as HealthTreatmentsLoaded;
      expect(treatments.records.single.productName, product.name);
      expect(double.parse(treatments.records.single.quantity), 2.5);

      final finances = ApiFinanceService(api);
      const reference = 'Proveedor sintético';
      final saved = await finances.createEntry(
        ranchId: ranchId,
        operationId: newOperationId(),
        draft: FinanceEntryDraft(
          type: FinanceType.expense,
          category: FinanceCategory.health,
          description: 'Compra de prueba',
          eventDate: now,
          amountMxn: 125.50,
          status: FinancePaymentState.pending,
          reference: reference,
        ),
      );
      expect(saved, isA<FinanceSaveAccepted>());
      final payment = (saved as FinanceSaveAccepted).entry;
      expect(payment.reference, reference);
      final list =
          await finances.listEntries(ranchId: ranchId) as FinanceLoaded;
      expect(list.entries.single.id, payment.id);
      final cash = await finances.cashReport(
        ranchId: ranchId,
        from: date,
        to: date,
      );
      expect(cash, isA<FinanceCashLoaded>());
      final report = (cash as FinanceCashLoaded).report;
      expect(report.pendingCommitmentsMxn, 125.50);
      expect(report.expensesPaidMxn, 0);

      final month = date.substring(0, 7);
      // El primer movimiento abrió el periodo correspondiente a su mes.
      Future<FinancePeriod> period() async =>
          (await finances.periods(ranchId: ranchId))
              .singleWhere((value) => value.period == month);
      expect((await period()).status, 'OPEN');
      const reason = 'Verificación de la presentación con datos sintéticos.';
      final preparation = await finances.preparePeriod(
        ranchId: ranchId,
        period: await period(),
        reason: reason,
        operationId: newOperationId(),
      );
      expect(preparation.succeeded, isTrue, reason: preparation.message);
      final prepared = await period();
      expect(prepared.status, 'PREPARED');
      expect(await auth.reauthenticate(active, password), isTrue);
      final closure = await finances.closePeriod(
        ranchId: ranchId,
        period: prepared,
        reason: reason,
        operationId: newOperationId(),
      );
      expect(closure.succeeded, isTrue, reason: closure.message);
      final closed = await period();
      expect(closed.status, 'CLOSED');
      expect(closed.version, prepared.version + 1);
      final reopening = await finances.reopenPeriod(
        ranchId: ranchId,
        period: closed,
        reason: reason,
        operationId: newOperationId(),
      );
      expect(reopening.succeeded, isTrue, reason: reopening.message);
      expect((await period()).status, 'OPEN');

      final file = await ApiOnlineExportGateway(api).export(
        ranchId: ranchId,
        ranchName: active.activeRanch!.name,
        permissions: active.effectivePermissions,
        cutAt: now,
      );
      expect(file.bytes.take(2), [0x50, 0x4b]);
      expect(file.offline, isFalse);

      const workerPhone = '+12025550138';
      final workerSession = SessionController();
      addTearDown(workerSession.dispose);
      final workerAuth = MobileAccessSession(
        config: config,
        httpClient: client,
        session: workerSession,
        storage: _MemoryAuthStorage(),
        exitStore: MemoryExitStore(),
        noticeVersion: 'aviso-demo-sintetico',
        noticeText: 'Aviso del entorno sintético de demostración local.',
      );
      const workerEmail = 'invitacion.mobile@example.test';
      expect(
        await workerAuth.register(
          name: 'Trabajadora de prueba',
          email: workerEmail,
          phone: workerPhone,
          password: password,
          acceptedNoticeVersion: 'aviso-demo-sintetico',
        ),
        AccessResult.registered,
      );
      expect(
        await workerAuth.signIn(identifier: workerEmail, password: password),
        AccessResult.authenticated,
      );
      final workerInitial = workerSession.state as ActiveSession;
      final workerContacts = (await workerAuth.loadPendingContacts(
        workerInitial,
      ))!;
      expect(
        await workerContacts.service.sendCode(
          ContactChannel.phone,
          workerPhone,
        ),
        VerificationSendResult.sent,
      );
      final workerCode = RegExp(
        r'DESARROLLO:.*PHONE para \+12\*+38: ([0-9]{6})',
      ).allMatches(await File(log).readAsString()).last.group(1)!;
      expect(
        await workerContacts.service.verifyCode(
          ContactChannel.phone,
          workerPhone,
          workerCode,
        ),
        VerificationResult.verified,
      );
      expect(await workerAuth.refreshVerifiedProfile(workerInitial), isTrue);
      final unlinked = workerSession.state as ActiveSession;
      expect(unlinked.memberships, isEmpty);
      final ownerPeople = ApiPeopleService(api);
      expect(invitableProfiles(active.activeMembership), contains('WORKER'));
      expect(
        await ownerPeople.send(
          PeopleOperation.invite(
            operationId: newOperationId(),
            ranchId: ranchId,
            ranchName: active.activeRanch!.name,
            phone: workerPhone,
            profile: 'WORKER',
            permissions: const ['animal.read'],
          ),
        ),
        isA<PeopleWriteApplied>(),
      );
      final workerPeople = ApiPeopleService(
        ApiClient(
          config: config,
          httpClient: client,
          accessTokenProvider: workerAuth.accessToken,
        ),
      );
      final inbox =
          await workerPeople.listOwnInvitations()
              as PeopleListLoaded<RanchInvitation>;
      final invitation = inbox.items.single;
      expect(invitation.ranchId, ranchId);
      expect(invitation.profile, 'WORKER');
      expect(
        await workerPeople.send(
          PeopleOperation.acceptInvitation(
            operationId: newOperationId(),
            invitation: invitation,
          ),
        ),
        isA<PeopleWriteApplied>(),
      );
      expect(
        await workerAuth.refreshMembership(unlinked.account.id, ranchId),
        isTrue,
      );
      final workerActive = workerSession.state as ActiveSession;
      expect(workerActive.effectivePermissions, {
        'animal.read',
        'animals.view',
      });
      final members = await ownerPeople.listMembers(
        ranchId,
      ) as PeopleListLoaded<RanchMember>;
      expect(
        members.items.any((member) => member.userId == workerActive.account.id),
        isTrue,
      );

      final affiliations = ApiAffiliationService(api);
      final directory = await affiliations.listAssociations(
        name: 'Asociación móvil QA',
      ) as AssociationListLoaded;
      final association = directory.associations.single;
      final request = await affiliations.send(
        ranchId,
        AffiliationRequestDraft(
          associationId: association.id,
          associationName: association.name,
          optionalSections: const [],
          termsVersion: 'afiliacion-demo-sintetica',
        ),
        operationId: newOperationId(),
      );
      expect(request, isA<AffiliationWriteDone>());
      final affiliationsNow =
          await affiliations.listAffiliations(ranchId) as AffiliationListLoaded;
      final affiliation = affiliationsNow.affiliations.single;
      expect(affiliation.status, AffiliationStatus.pending);
      expect(affiliation.associationId, association.id);
      expect(affiliation.sharedSections, isNot(contains('FINANCE')));

      final diets = ApiDietService(api);
      expect(
        await diets.listProfiles(ranchId: ranchId),
        isA<DietListLoaded<NutritionProfileView>>(),
      );
      expect(
        await diets.listFormulas(ranchId: ranchId),
        isA<DietListLoaded<FormulaVersionView>>(),
      );
      final offers = ApiCommercialService(api);
      expect(
        await offers.listOffers(ranchId: ranchId),
        isA<CommercialListLoaded>(),
      );
    },
    skip: log == null || password == null || base == null
        ? 'Requiere la API consolidada local y la entrega sintética de consola.'
        : false,
  );
}
