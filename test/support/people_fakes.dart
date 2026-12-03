// Servidor ficticio de personas, invitaciones y permisos, y utilidades de
// las pantallas de «Personas», exclusivos de las pruebas. Todos los datos
// son ficticios.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/api/operation_receipts.dart';
import 'package:ovimobile/api/user_messages.dart';
import 'package:ovimobile/people/people_entry.dart';
import 'package:ovimobile/people/people_models.dart';
import 'package:ovimobile/people/people_page.dart';
import 'package:ovimobile/people/people_service.dart';
import 'package:ovimobile/ranches/ranch_models.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';
import 'package:ovimobile/storage/pending_intent_store.dart';

import 'fixtures.dart';
import 'ranch_fakes.dart' show scrollTo;

/// Cuentas ficticias con identificador con forma de UUID, como los entrega
/// el servidor.
const ownerAccount = Account(
  id: '11111111-1111-4111-8111-111111111111',
  name: 'Dueña Ficticia',
);
const coOwnerAccount = Account(
  id: '22222222-2222-4222-8222-222222222222',
  name: 'Codueño Ficticio',
);
const workerAccount = Account(
  id: '33333333-3333-4333-8333-333333333333',
  name: 'Trabajadora Ficticia',
);
const guestAccount = Account(
  id: '44444444-4444-4444-8444-444444444444',
  name: 'Invitada Ficticia',
);

const peopleRanch = Ranch(
  id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  name: 'Rancho Ficticio Uno',
);
const otherPeopleRanch = Ranch(
  id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  name: 'Rancho Ficticio Dos',
);

const fakePhone = '+5200000000001';
const otherFakePhone = '+5200000000002';

/// Concesiones de un dueño ficticio que administra personas.
const ownerPermissions = {
  'members.manage',
  'animals.view',
  'animals.create',
  'weights.capture',
  'finance.view',
};

/// Límites ficticios de los perfiles, con la forma de
/// `GET permission-profiles/`.
PermissionProfiles fakeProfiles() => PermissionProfiles([
  PermissionProfile(
    code: 'OWNER',
    version: '1.0',
    permissions: {
      'members.manage',
      'animals.view',
      'animals.create',
      'weights.capture',
      'finance.view',
      'finance.close',
    },
  ),
  PermissionProfile(
    code: 'WORKER',
    version: '1.0',
    permissions: {
      'animals.view',
      'animals.create',
      'weights.capture',
      'health.capture',
    },
  ),
  PermissionProfile(
    code: 'PRIVATE_VETERINARIAN',
    version: '1.0',
    permissions: {'animals.view', 'health.capture', 'health.edit'},
  ),
  PermissionProfile(
    code: 'ASSOCIATION_VETERINARIAN',
    version: '1.0',
    permissions: {'animals.view', 'health.capture'},
  ),
]);

/// Sesión de [account] en [peopleRanch] como rancho activo.
SessionController peopleSession({
  Account account = ownerAccount,
  String profile = 'OWNER',
  Set<String> permissions = ownerPermissions,
  bool secondRanch = false,
}) => SessionController()
  ..establish(
    account: account,
    memberships: [
      RanchMembership(
        ranch: peopleRanch,
        profile: profile,
        permissions: permissions,
        status: MembershipStatus.active,
      ),
      if (secondRanch)
        RanchMembership(
          ranch: otherPeopleRanch,
          profile: 'WORKER',
          permissions: const {'animals.view'},
          status: MembershipStatus.active,
        ),
    ],
    activeRanchId: peopleRanch.id,
  );

/// Sesión de [account] sin ningún vínculo (área de cuenta).
SessionController accountOnlySession({Account account = guestAccount}) =>
    SessionController()..establish(account: account, memberships: const []);

int _sequence = 0;

/// Identificador ficticio con forma de UUID, distinto en cada llamada.
String fakeId() {
  _sequence++;
  return '00000000-0000-4000-8000-${_sequence.toString().padLeft(12, '0')}';
}

RanchMember fakeMember({
  String? id,
  required String userId,
  String profile = 'WORKER',
  Iterable<String> permissions = const ['animals.view', 'weights.capture'],
  MembershipStatus status = MembershipStatus.active,
  int version = 1,
}) => RanchMember(
  id: id ?? fakeId(),
  version: version,
  userId: userId,
  profile: profile,
  permissions: permissions,
  status: status,
  validFrom: DateTime.utc(2026, 11, 3, 18),
  validUntil: status == MembershipStatus.active
      ? null
      : DateTime.utc(2026, 11, 20, 18),
);

RanchInvitation fakeInvitation({
  String? id,
  String? phone = fakePhone,
  String profile = 'WORKER',
  Iterable<String> permissions = const ['animals.view'],
  InvitationStatus status = InvitationStatus.pending,
  int version = 1,
  String? ranchId,
  DateTime? expiresAt,
}) => RanchInvitation(
  id: id ?? fakeId(),
  version: version,
  phone: phone,
  profile: profile,
  permissions: permissions,
  status: status,
  expiresAt: expiresAt ?? DateTime.utc(2026, 12, 8, 18),
  ranchId: ranchId,
);

RanchRecord fakeRanchRecord(Ranch ranch) => RanchRecord(
  id: ranch.id,
  version: 1,
  name: ranch.name,
  country: 'MX',
  state: 'Jalisco',
  municipality: 'Municipio Ficticio',
  locality: 'Localidad Ficticia',
  locationDescription: 'A dos kilómetros del entronque ficticio',
  timezone: 'America/Mexico_City',
);

const _timeout = UserMessage(
  title: 'El servidor de OviApp tardó demasiado en responder.',
  action: 'Intenta de nuevo en unos minutos.',
);

const _offline = UserMessage(
  title: 'No fue posible comunicarse con el servidor de OviApp.',
  action:
      'Revisa que el teléfono tenga conexión a internet e intenta de nuevo.',
);

/// Resultado desconocido de un envío (tiempo agotado).
const unknownPeopleOutcome = PeopleWriteFailed(
  message: _timeout,
  kind: PeopleFailureKind.outcomeUnknown,
);

/// Servidor ficticio con el registro central de operaciones de ADR-005.
///
/// Aplica cada operación una sola vez por identificador, conserva su acuse
/// y permite perder la respuesta de una operación que sí se aplicó, perder
/// la solicitud antes de llegar y hacer fallar las consultas.
final class FakePeopleServer implements PeopleService {
  FakePeopleServer({
    List<RanchMember>? members,
    List<RanchInvitation>? sent,
    List<RanchInvitation>? own,
    PermissionProfiles? profiles,
    this.officialOwnerId,
    this.accountId,
  }) : members = members ?? [],
       sent = sent ?? [],
       own = own ?? [],
       profiles = profiles ?? fakeProfiles();

  /// Vínculos de [peopleRanch].
  final List<RanchMember> members;

  /// Invitaciones emitidas por [peopleRanch].
  final List<RanchInvitation> sent;

  /// Invitaciones dirigidas a la cuenta en sesión.
  final List<RanchInvitation> own;

  /// Límites de los perfiles; `null` hace fallar su consulta.
  PermissionProfiles? profiles;

  /// Dueño oficial que informa `GET R/`; `null` si el servidor no lo dice.
  String? officialOwnerId;

  /// Cuenta en sesión: es el `user_id` del vínculo que crea una aceptación.
  String? accountId;

  /// Ranchos que `GET R/` puede entregar, por identificador.
  final Map<String, RanchRecord> ranches = {
    peopleRanch.id: fakeRanchRecord(peopleRanch),
    otherPeopleRanch.id: fakeRanchRecord(otherPeopleRanch),
  };

  /// Lecturas recibidas, en orden (`members`, `sent`, `own`, `profiles`,
  /// `ranch:<id>`).
  final List<String> reads = [];

  /// Escrituras que llegaron al servidor, en orden.
  final List<PeopleOperation> received = [];

  /// Operaciones aplicadas, por identificador.
  final Map<String, PeopleOperation> applied = {};

  /// Consultas de acuse recibidas, en orden.
  final List<String> lookups = [];

  /// Llamadas en el orden en que ocurrieron: `lookup` o `send`.
  final List<String> order = [];

  /// Respuestas programadas para los siguientes envíos, en orden. Si no hay,
  /// la operación se aplica.
  final List<PeopleWriteResult> results = [];

  /// La siguiente operación se aplica, pero su respuesta no llega.
  bool loseNextResponse = false;

  /// La siguiente operación no llega al servidor.
  bool loseNextRequest = false;

  /// Las consultas de acuse fallan (sin conexión).
  bool lookupUnavailable = false;

  /// Todas las lecturas fallan (sin conexión).
  bool readsUnavailable = false;

  /// La respuesta de una aceptación no informa el rancho (`ranch_id`), como
  /// lo permite el tipo Invitacion de DOC-002.
  bool omitRanchIdOnAccept = false;

  /// Si no es `null`, el siguiente envío se aplica y luego espera.
  Completer<PeopleWriteResult>? hangNextResponse;

  PeopleReadFailed<T> _failed<T>() => PeopleReadFailed<T>(message: _offline);

  @override
  Future<PeopleListResult<RanchMember>> listMembers(
    String ranchId, {
    int page = 1,
  }) async {
    reads.add('members');
    return readsUnavailable || ranchId != peopleRanch.id
        ? _failed()
        : PeopleListLoaded(items: [...members], page: page, hasNext: false);
  }

  @override
  Future<PeopleListResult<RanchInvitation>> listRanchInvitations(
    String ranchId, {
    int page = 1,
  }) async {
    reads.add('sent');
    return readsUnavailable || ranchId != peopleRanch.id
        ? _failed()
        : PeopleListLoaded(items: [...sent], page: page, hasNext: false);
  }

  @override
  Future<PeopleListResult<RanchInvitation>> listOwnInvitations({
    int page = 1,
  }) async {
    reads.add('own');
    return readsUnavailable
        ? _failed()
        : PeopleListLoaded(items: [...own], page: page, hasNext: false);
  }

  @override
  Future<PermissionProfilesResult> loadPermissionProfiles() async {
    reads.add('profiles');
    final loaded = profiles;
    return readsUnavailable || loaded == null
        ? _failed<Never>()
        : PermissionProfilesLoaded(loaded);
  }

  @override
  Future<RanchDetailResult> loadRanch(String ranchId) async {
    reads.add('ranch:$ranchId');
    final ranch = ranches[ranchId];
    return readsUnavailable || ranch == null
        ? _failed<Never>()
        : RanchDetailLoaded(
            ranch: ranch,
            officialOwnerId: ranchId == peopleRanch.id ? officialOwnerId : null,
          );
  }

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) async {
    lookups.add(operationId);
    order.add('lookup');
    if (lookupUnavailable) {
      return const ReceiptLookupFailed(
        problem: ReceiptLookupProblem.unavailable,
        message: _offline,
      );
    }
    if (!applied.containsKey(operationId)) {
      return const ReceiptAbsent();
    }
    return ReceiptFound(
      receipt: ApiReceipt(
        operationId: operationId,
        status: ApiReceiptStatus.confirmed,
        receivedAt: DateTime.utc(2026, 11, 30, 18),
        resourceId: applied[operationId]!.resourceId,
        resourceVersion: null,
      ),
    );
  }

  @override
  Future<PeopleWriteResult> send(PeopleOperation operation) {
    order.add('send');
    if (loseNextRequest) {
      loseNextRequest = false;
      return Future.value(unknownPeopleOutcome);
    }
    received.add(operation);
    if (results.isNotEmpty) {
      return Future.value(results.removeAt(0));
    }
    final result = _apply(operation);
    final hang = hangNextResponse;
    if (hang != null) {
      hangNextResponse = null;
      return hang.future;
    }
    if (loseNextResponse) {
      loseNextResponse = false;
      return Future.value(unknownPeopleOutcome);
    }
    return Future.value(result);
  }

  /// Aplica [operation] una sola vez por identificador.
  PeopleWriteApplied _apply(PeopleOperation operation) {
    final first = !applied.containsKey(operation.operationId);
    applied[operation.operationId] = operation;
    switch (operation.kind) {
      case PeopleOperationKind.invite:
        if (first) {
          sent.add(
            fakeInvitation(
              phone: operation.phone,
              profile: operation.profile!,
              permissions: operation.permissions!,
              ranchId: operation.ranchId,
            ),
          );
        }
        return PeopleWriteApplied(invitation: sent.last);
      case PeopleOperationKind.cancelInvitation:
        return PeopleWriteApplied(
          invitation: _replace(
            sent,
            operation.resourceId!,
            InvitationStatus.cancelled,
            first,
          ),
        );
      case PeopleOperationKind.resendInvitation:
        return PeopleWriteApplied(
          invitation: _replace(
            sent,
            operation.resourceId!,
            InvitationStatus.pending,
            first,
            expiresAt: DateTime.utc(2026, 12, 15, 18),
          ),
        );
      case PeopleOperationKind.rejectInvitation:
        return PeopleWriteApplied(
          invitation: _replace(
            own,
            operation.resourceId!,
            InvitationStatus.rejected,
            first,
          ),
        );
      case PeopleOperationKind.acceptInvitation:
        final accepted = _replace(
          own,
          operation.resourceId!,
          InvitationStatus.accepted,
          first,
          dropRanchId: omitRanchIdOnAccept,
        );
        return PeopleWriteApplied(
          invitation: accepted,
          member: fakeMember(
            userId: accountId ?? guestAccount.id,
            profile: accepted.profile,
            permissions: accepted.permissions,
          ),
        );
      case PeopleOperationKind.changePermissions:
        final index = members.indexWhere((m) => m.id == operation.resourceId);
        final before = members[index];
        if (first) {
          members[index] = fakeMember(
            id: before.id,
            userId: before.userId,
            profile: before.profile,
            permissions: operation.permissions!,
            version: before.version + 1,
          );
        }
        return PeopleWriteApplied(member: members[index]);
      case PeopleOperationKind.revokeMember:
        final index = members.indexWhere((m) => m.id == operation.resourceId);
        final before = members[index];
        if (first) {
          members[index] = fakeMember(
            id: before.id,
            userId: before.userId,
            profile: before.profile,
            permissions: before.permissions,
            status: MembershipStatus.revoked,
            version: before.version + 1,
          );
        }
        return PeopleWriteApplied(member: members[index]);
    }
  }

  static RanchInvitation _replace(
    List<RanchInvitation> list,
    String id,
    InvitationStatus status,
    bool first, {
    DateTime? expiresAt,
    bool dropRanchId = false,
  }) {
    final index = list.indexWhere((item) => item.id == id);
    final before = list[index];
    if (first) {
      list[index] = fakeInvitation(
        id: before.id,
        phone: before.phone,
        profile: before.profile,
        permissions: before.permissions,
        status: status,
        version: before.version + 1,
        ranchId: before.ranchId,
        expiresAt: expiresAt ?? before.expiresAt,
      );
    }
    final current = list[index];
    return dropRanchId
        ? fakeInvitation(
            id: current.id,
            phone: current.phone,
            profile: current.profile,
            permissions: current.permissions,
            status: current.status,
            version: current.version,
            expiresAt: current.expiresAt,
          )
        : current;
  }
}

/// Abre «Cuenta y rancho» (si hay navegación inferior) y entra a
/// «Personas».
Future<void> openPeople(WidgetTester tester) async {
  final tab = find.text('Cuenta y rancho');
  if (tab.evaluate().isNotEmpty) {
    await tester.tap(tab.last);
    await tester.pumpAndSettle();
  }
  final inbox = find.text('Ver mis invitaciones');
  final entry = inbox.evaluate().isEmpty ? find.text(peopleEntryLabel) : inbox;
  await scrollTo(tester, entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(find.byType(PeoplePage), findsOneWidget);
}

/// Desplaza la lista de la página que está al frente hasta [finder].
Future<void> scrollPeopleTo(WidgetTester tester, Finder finder) async {
  // La lista de la página, no el desplazamiento interno de un campo de
  // texto o de un diálogo.
  final scrollable = find
      .descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(
    finder,
    120,
    scrollable: scrollable,
    // Con texto al doble de tamaño la página es mucho más larga.
    maxScrolls: 200,
  );
  await tester.pump();
}

/// Desplaza hasta [finder] y lo toca.
Future<void> tapPeople(WidgetTester tester, Finder finder) async {
  await scrollPeopleTo(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Escribe [text] en el campo de motivo del diálogo abierto.
Future<void> enterReason(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    ),
    text,
  );
  await tester.pump();
}

/// Toca el botón [label] del diálogo abierto.
Future<void> tapDialog(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, label),
    ),
  );
  await tester.pumpAndSettle();
}

/// Monta la aplicación con el servidor ficticio de personas.
Future<void> pumpPeopleApp(
  WidgetTester tester, {
  required SessionController session,
  required FakePeopleServer server,
  PendingIntentStore? store,
}) async {
  final state = session.state;
  if (state is ActiveSession) {
    server.accountId ??= state.account.id;
  }
  await pumpOviApp(
    tester,
    session: session,
    peopleService: server,
    pendingIntentStore: store,
  );
}
