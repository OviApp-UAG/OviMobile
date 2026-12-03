/// Implementación de [PeopleService] contra OviAPI (`CONTRATOS_API.md`
/// 1.6.3 y 1.6.4; ADR-001, ADR-002, ADR-003 y ADR-005).
library;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/contract_reader.dart' show isOperationId;
import '../api/operation_receipts.dart';
import '../api/user_messages.dart';
import '../ranches/api_ranch_service.dart'
    show RanchPagination, maxPageSize, ranchesPath;
import '../ranches/ranch_models.dart';
import 'people_models.dart';
import 'people_service.dart';

/// Ruta de las invitaciones propias, relativa a `/api/v1/`.
const String ownInvitationsPath = 'invitations/';

/// Ruta de los perfiles versionados, relativa a `/api/v1/`.
const String permissionProfilesPath = 'permission-profiles/';

/// Ruta relativa de [operation], o `null` si alguno de sus identificadores
/// no tiene forma de UUID: nunca se arma una ruta con otro texto.
String? peopleOperationPath(PeopleOperation operation) {
  final ranch = operation.ranchId;
  final resource = operation.resourceId;
  bool valid(String? id) => id != null && isResourceId(id);
  return switch (operation.kind) {
    PeopleOperationKind.invite =>
      valid(ranch) ? '$ranchesPath$ranch/invitations/' : null,
    PeopleOperationKind.cancelInvitation =>
      valid(ranch) && valid(resource)
          ? '$ranchesPath$ranch/invitations/$resource/cancel/'
          : null,
    PeopleOperationKind.resendInvitation =>
      valid(ranch) && valid(resource)
          ? '$ranchesPath$ranch/invitations/$resource/resend/'
          : null,
    PeopleOperationKind.changePermissions =>
      valid(ranch) && valid(resource)
          ? '$ranchesPath$ranch/members/$resource/permissions/'
          : null,
    PeopleOperationKind.revokeMember =>
      valid(ranch) && valid(resource)
          ? '$ranchesPath$ranch/members/$resource/revoke/'
          : null,
    PeopleOperationKind.acceptInvitation =>
      valid(resource) ? '$ownInvitationsPath$resource/accept/' : null,
    PeopleOperationKind.rejectInvitation =>
      valid(resource) ? '$ownInvitationsPath$resource/reject/' : null,
  };
}

/// Consulta y modifica personas con [ApiClient]. No reintenta por su
/// cuenta.
final class ApiPeopleService implements PeopleService {
  ApiPeopleService(this._client, {OperationReceiptLookup? receipts})
    : _receipts = receipts ?? ApiOperationReceiptLookup(_client);

  final ApiClient _client;

  /// Consulta de acuses compartida con las demás escrituras en línea.
  final OperationReceiptLookup _receipts;

  @override
  Future<ReceiptLookupResult> lookupReceipt(String operationId) =>
      _receipts.lookup(operationId);

  @override
  Future<PeopleListResult<RanchMember>> listMembers(
    String ranchId, {
    int page = 1,
  }) => isResourceId(ranchId)
      ? _list('$ranchesPath$ranchId/members/', page, RanchMember.tryParse)
      : Future.value(PeopleReadFailed(message: _unrecognizedResponse));

  @override
  Future<PeopleListResult<RanchInvitation>> listRanchInvitations(
    String ranchId, {
    int page = 1,
  }) => isResourceId(ranchId)
      ? _list(
          '$ranchesPath$ranchId/invitations/',
          page,
          RanchInvitation.tryParse,
        )
      : Future.value(PeopleReadFailed(message: _unrecognizedResponse));

  @override
  Future<PeopleListResult<RanchInvitation>> listOwnInvitations({
    int page = 1,
  }) => _list(
    ownInvitationsPath,
    page,
    RanchInvitation.tryParse,
    ranchInbox: true,
  );

  /// Lee una página (ADR-003) con `page` y `page_size` explícitos y sin
  /// filtros: el orden es el predeterminado del contrato.
  Future<PeopleListResult<T>> _list<T>(
    String path,
    int page,
    T? Function(Object?) parse, {
    bool ranchInbox = false,
  }) async {
    if (page < 1) {
      throw ArgumentError.value(page, 'page', 'Debe ser ≥ 1 (ADR-003).');
    }
    final result = await _client.get('$path?page=$page&page_size=$maxPageSize');
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data, :final meta):
        final pagination = RanchPagination.tryParse(meta['pagination']);
        final items = _readList(data, parse, ranchInbox: ranchInbox);
        if (pagination == null ||
            items == null ||
            pagination.page != page ||
            pagination.pageSize != maxPageSize ||
            data is! List ||
            data.length > maxPageSize) {
          return PeopleReadFailed(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        return PeopleListLoaded(
          items: items,
          page: page,
          hasNext: pagination.hasNext,
        );
      case ApiSuccess():
        return PeopleReadFailed(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return _readFailed(result);
    }
  }

  @override
  Future<PermissionProfilesResult> loadPermissionProfiles() async {
    final result = await _client.get(permissionProfilesPath);
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data):
        final profiles = PermissionProfiles.tryParse(data);
        return profiles == null
            ? PeopleReadFailed<Never>(
                message: _unrecognizedResponse,
                supportReference: result.requestId,
              )
            : PermissionProfilesLoaded(profiles);
      case ApiSuccess():
        return PeopleReadFailed<Never>(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return _readFailed<Never>(result);
    }
  }

  @override
  Future<RanchDetailResult> loadRanch(String ranchId) async {
    if (!isResourceId(ranchId)) {
      return PeopleReadFailed<Never>(message: _unrecognizedResponse);
    }
    final result = await _client.get('$ranchesPath$ranchId/');
    switch (result) {
      case ApiSuccess(statusCode: 200, :final data):
        final ranch = RanchRecord.tryParse(data);
        if (ranch == null || ranch.id.toLowerCase() != ranchId.toLowerCase()) {
          return PeopleReadFailed<Never>(
            message: _unrecognizedResponse,
            supportReference: result.requestId,
          );
        }
        // `official_owner_id` no es un campo de DOC-002; si no viene o no es
        // un identificador, se trata como desconocido.
        final owner = (data! as Map<String, Object?>)['official_owner_id'];
        return RanchDetailLoaded(
          ranch: ranch,
          officialOwnerId: owner is String && isResourceId(owner)
              ? owner.toLowerCase()
              : null,
        );
      case ApiSuccess():
        return PeopleReadFailed<Never>(
          message: _unrecognizedResponse,
          supportReference: result.requestId,
        );
      case ApiFailure():
        return _readFailed<Never>(result);
    }
  }

  @override
  Future<PeopleWriteResult> send(PeopleOperation operation) async {
    final path = peopleOperationPath(operation);
    // Sin un `operation_id` válido la escritura no sería idempotente ni
    // tendría acuse que consultar: no se envía.
    if (path == null || !isOperationId(operation.operationId)) {
      // No salió del teléfono: no hay resultado que consultar.
      return PeopleWriteFailed(
        message: _unrecognizedResponse,
        kind: PeopleFailureKind.notSent,
      );
    }
    final body = operation.toRequestBody();
    final result = operation.kind == PeopleOperationKind.changePermissions
        ? await _client.patch(path, body: body)
        : await _client.post(path, body: body);
    return switch (result) {
      ApiSuccess() => _readApplied(operation, result),
      ApiNormalizedError(statusCode: 400, code: 'VALIDATION_ERROR') =>
        peopleRejectedFrom(message: result.message, details: result.details),
      ApiNormalizedError() => PeopleWriteFailed(
        message: _describe(operation, result),
        kind: _failureKind(result),
        supportReference: result.requestId,
        durable: _isReceiptOf(operation, result.receipt),
      ),
      // Transporte o fuera de contrato: sin respuesta utilizable no se sabe
      // si el servidor alcanzó a aplicar la acción.
      ApiFailure() => PeopleWriteFailed(
        message: describeApiFailure(result),
        kind: PeopleFailureKind.outcomeUnknown,
        supportReference: result.requestId,
      ),
    };
  }

  /// Lee el éxito de una escritura. El contrato fija «201 invitación» al
  /// invitar y «200» en lo demás; cualquier otro éxito, o un `data` que no
  /// es el recurso esperado, no permite saber qué pasó.
  PeopleWriteResult _readApplied(PeopleOperation operation, ApiSuccess result) {
    final expected = operation.kind == PeopleOperationKind.invite ? 201 : 200;
    final data = result.data;
    PeopleWriteApplied? applied;
    if (result.statusCode == expected) {
      switch (operation.kind) {
        case PeopleOperationKind.invite ||
            PeopleOperationKind.cancelInvitation ||
            PeopleOperationKind.resendInvitation ||
            PeopleOperationKind.rejectInvitation:
          final invitation = RanchInvitation.tryParse(data);
          if (invitation != null && _matches(operation, invitation.id)) {
            applied = PeopleWriteApplied(invitation: invitation);
          }
        case PeopleOperationKind.changePermissions ||
            PeopleOperationKind.revokeMember:
          final member = RanchMember.tryParse(data);
          if (member != null && _matches(operation, member.id)) {
            applied = PeopleWriteApplied(member: member);
          }
        case PeopleOperationKind.acceptInvitation:
          // «200 Vinculo e invitación»: DOC-002 no fija la forma del objeto;
          // se lee la de OviAPI (`invitation` y `membership`).
          if (data is Map<String, Object?>) {
            final invitation = RanchInvitation.tryParse(data['invitation']);
            final member = RanchMember.tryParse(data['membership']);
            if (invitation != null &&
                member != null &&
                _matches(operation, invitation.id)) {
              applied = PeopleWriteApplied(
                invitation: invitation,
                member: member,
              );
            }
          }
      }
    }
    return applied ??
        PeopleWriteFailed(
          message: _unrecognizedResponse,
          kind: PeopleFailureKind.outcomeUnknown,
          supportReference: result.requestId,
        );
  }

  /// El recurso de la respuesta es el de la operación (al invitar todavía
  /// no hay uno con el que comparar).
  static bool _matches(PeopleOperation operation, String id) =>
      operation.resourceId == null ||
      operation.resourceId!.toLowerCase() == id.toLowerCase();

  static bool _isReceiptOf(
    PeopleOperation operation,
    ApiReceiptMetadata receipt,
  ) =>
      receipt is ApiReceipt &&
      receipt.operationId.toLowerCase() == operation.operationId.toLowerCase();

  /// Clasifica un error normalizado que no es `400 VALIDATION_ERROR`.
  ///
  /// 5xx (y cualquier estado fuera de 4xx) no acredita que la escritura se
  /// haya revertido: ADR-005 lo agrupa con la respuesta perdida.
  static PeopleFailureKind _failureKind(ApiNormalizedError error) =>
      switch ((error.statusCode, error.code)) {
        (401 || 429, _) => PeopleFailureKind.notProcessed,
        (403, _) => PeopleFailureKind.denied,
        (404, _) => PeopleFailureKind.notFound,
        (409, 'STATE_CONFLICT') => PeopleFailureKind.stateConflict,
        (409, 'VERSION_CONFLICT') => PeopleFailureKind.versionConflict,
        (409, 'IDEMPOTENCY_CONFLICT') => PeopleFailureKind.idempotencyConflict,
        (>= 400 && < 500, _) => PeopleFailureKind.otherRejection,
        _ => PeopleFailureKind.outcomeUnknown,
      };

  /// Mensaje del rechazo según la acción. Se decide por estado y código,
  /// nunca por el texto del servidor.
  static UserMessage _describe(
    PeopleOperation operation,
    ApiNormalizedError error,
  ) =>
      describePeopleRejection(operation.kind, _failureKind(error)) ??
      describeApiFailure(error);

  static PeopleReadFailed<T> _readFailed<T>(ApiFailure failure) =>
      PeopleReadFailed<T>(
        message: describeApiFailure(failure),
        denied:
            failure is ApiNormalizedError &&
            (failure.statusCode == 403 || failure.statusCode == 404),
        supportReference: failure.requestId,
      );

  static List<T>? _readList<T>(
    Object? data,
    T? Function(Object?) parse, {
    required bool ranchInbox,
  }) {
    if (data is! List<Object?>) return null;
    final items = <T>[];
    for (final raw in data) {
      // La bandeja de la API también incluye asignaciones institucionales.
      if (ranchInbox && raw is Map && raw.containsKey('association_id')) {
        continue;
      }
      final item = parse(raw);
      if (item == null) {
        // Un elemento fuera de contrato invalida la página: no se ocultan
        // registros en silencio.
        return null;
      }
      items.add(item);
    }
    return items;
  }

  static final UserMessage _unrecognizedResponse = describeApiFailure(
    const ApiOutOfContract(
      statusCode: 0,
      problem: ApiContractProblem.unrecognizedJson,
      requestId: null,
    ),
  );
}

/// Mensaje propio de personas para un rechazo conocido, o `null` si basta
/// el del catálogo general.
UserMessage? describePeopleRejection(
  PeopleOperationKind kind,
  PeopleFailureKind failure,
) {
  final accountScoped =
      kind == PeopleOperationKind.acceptInvitation ||
      kind == PeopleOperationKind.rejectInvitation;
  return switch (failure) {
    PeopleFailureKind.denied
        when kind == PeopleOperationKind.acceptInvitation =>
      const UserMessage(
        title: 'No se pudo aceptar la invitación.',
        action:
            'El servidor ya no la admite: puede que quien te invitó ya no '
            'pueda conceder esos permisos o que tu teléfono no esté '
            'verificado. Pide que te inviten de nuevo.',
      ),
    PeopleFailureKind.denied when !accountScoped => const UserMessage(
      title: 'El servidor no permitió esta acción.',
      action:
          'Puede que ya no administres personas en este rancho, o que la '
          'acción solo corresponda al dueño oficial. No se cambió nada.',
    ),
    PeopleFailureKind.notFound => UserMessage(
      title: accountScoped
          ? 'La invitación ya no está disponible.'
          : 'Ya no se encontró a la persona o la invitación.',
      action: 'No se cambió nada. Actualiza la lista para ver cómo quedó.',
    ),
    PeopleFailureKind.stateConflict => switch (kind) {
      PeopleOperationKind.invite => const UserMessage(
        title: 'Ya hay una invitación pendiente para ese teléfono.',
        action:
            'No se creó otra. Búscala en las invitaciones pendientes; si '
            'hace falta, reenvíala para darle nueva vigencia.',
      ),
      PeopleOperationKind.acceptInvitation => const UserMessage(
        title: 'La invitación ya no se puede aceptar.',
        action:
            'Puede que haya caducado, que la hayan cancelado o que ya '
            'tengas acceso a ese rancho. Actualiza la lista.',
      ),
      PeopleOperationKind.changePermissions ||
      PeopleOperationKind.revokeMember => const UserMessage(
        title: 'El acceso de esta persona ya no admite ese cambio.',
        action:
            'Puede que ya se haya retirado. No se cambió nada; actualiza '
            'la lista.',
      ),
      _ => const UserMessage(
        title: 'La invitación ya no está en un estado que admita la acción.',
        action: 'No se cambió nada. Actualiza la lista para ver cómo quedó.',
      ),
    },
    PeopleFailureKind.versionConflict => const UserMessage(
      title: 'Alguien cambió estos datos antes que tú.',
      action:
          'No se aplicó tu cambio. Actualiza la lista, revisa cómo quedó y '
          'vuelve a intentarlo si todavía hace falta.',
    ),
    _ => null,
  };
}
