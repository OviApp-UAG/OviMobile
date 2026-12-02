import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../api/user_messages.dart';
import '../animals/animal_service.dart';
import '../evidence/evidence_models.dart';
import 'correction_models.dart';

typedef _WriteTarget = ({String action, String resource});
typedef _LeaseKey = ({
  String account,
  String ranch,
  Uri api,
  _WriteTarget target,
});

// The host supplies one opaque object per authenticated session. A weak key
// keeps detached reservations from outliving that session in memory.
final _sessionLeases = Expando<Map<_LeaseKey, Object>>();
const _maxUnsettledWrites = 256;

bool _supportsSessionKey(Object session) =>
    session is! String &&
    session is! num &&
    session is! bool &&
    session is! Record;

/// A route owns one scope. Leaving that scope permanently invalidates it.
final class CorrectionScope extends ChangeNotifier {
  CorrectionScope({required this.authorization})
    : identity = authorization.value {
    authorization.addListener(_authorizationChanged);
  }

  final ValueListenable<CorrectionIdentity?> authorization;
  final CorrectionIdentity? identity;
  final _writers = <(Uri, _WriteTarget), CorrectionWriteController>{};
  bool _invalidated = false;

  bool get isCurrent =>
      !_invalidated &&
      identity != null &&
      _supportsSessionKey(identity!.session) &&
      correctionId(identity!.accountId) &&
      correctionId(identity!.ranchId) &&
      authorization.value == identity &&
      identical(authorization.value?.session, identity!.session);

  void _authorizationChanged() {
    if (isCurrent || _invalidated) return;
    _invalidate();
  }

  void _invalidate() {
    if (_invalidated) return;
    _invalidated = true;
    _writers.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _invalidate();
    authorization.removeListener(_authorizationChanged);
    super.dispose();
  }
}

final class CorrectionFailure implements Exception {
  const CorrectionFailure(this.message, {this.response});
  final String message;
  final ApiFailure? response;

  static CorrectionFailure fromApi(ApiFailure failure) {
    if (failure is ApiNormalizedError) {
      final detail = switch (failure.code) {
        'VERSION_CONFLICT' => 'Los datos cambiaron. Revisa la versión vigente antes de preparar otro intento.',
        'STATE_CONFLICT' => 'El trámite cambió de estado. Consulta el estado autorizado del servidor.',
        'IDEMPOTENCY_CONFLICT' => 'El identificador ya está asociado a otra operación o a otro contenido. Consulta el resultado registrado.',
        _ => null,
      };
      if (detail != null) return CorrectionFailure(detail, response: failure);
    }
    final message = describeApiFailure(failure);
    return CorrectionFailure(
      '${message.title} ${message.action}',
      response: failure,
    );
  }
}

const correctionScopeLost = CorrectionFailure('El contexto autorizado cambió.');
const correctionOffline = CorrectionFailure('Conéctate para continuar.');
const _invalidResponse = CorrectionFailure(
  'La respuesta de OviAPI no se pudo verificar.',
);
const _invalidInput = CorrectionFailure(
  'Revisa los campos, el motivo y la evidencia.',
);

/// An immutable, scope-bound command. Its callback always sends the same
/// operation ID and payload, including the same processed bytes for uploads.
final class CorrectionCommand {
  CorrectionCommand._(
    this._service,
    this._target,
    this._operationId,
    this._expectedId,
    this._send,
    this._read, {
    this.evidenceBirth,
  });

  final ApiCorrectionService _service;
  final _WriteTarget _target;
  bool _started = false;
  final String Function() _operationId;
  final String? Function() _expectedId;
  String get operationId => _operationId();
  String? get expectedId => _expectedId();
  final Future<ApiResult> Function(
    bool Function() canSend,
    void Function() onDispatch,
  )
  _send;
  final String? Function(ApiSuccess) _read;
  final AuthorizedBirth? evidenceBirth;
}

/// Proof of a confirmed upload from this scope and birth.
final class CorrectionEvidence {
  const CorrectionEvidence._(this._service, this._birth, this.id);

  final ApiCorrectionService _service;
  final AuthorizedBirth _birth;
  final String id;
}

typedef CorrectionCredentialReader =
    FutureOr<({CorrectionIdentity identity, String token})?> Function(
      CorrectionIdentity,
    );

final class ApiCorrectionService {
  ApiCorrectionService({
    required ApiClient client,
    required this.scope,
    required this.isOnline,
    required CorrectionCredentialReader readCredentials,
  }) : _client = client.withAccessTokenProvider(() async {
         if (!scope.isCurrent) return null;
         final expected = scope.identity!;
         final credential = await readCredentials(expected);
         return scope.isCurrent &&
                 credential?.identity == expected &&
                 identical(credential?.identity.session, expected.session)
             ? credential?.token
             : null;
       });

  final ApiClient _client;
  final CorrectionScope scope;
  final bool Function() isOnline;

  CorrectionWriteController creationFor(String birthId) =>
      _writer('create', birthId);
  CorrectionWriteController uploadFor(String birthId) =>
      _writer('upload', birthId);
  CorrectionWriteController cancellationFor(String requestId) =>
      _writer('cancel', requestId);

  CorrectionWriteController _writer(String action, String target) {
    final key = (action: action, resource: target.toLowerCase());
    return scope._writers.putIfAbsent((
      _client.config.baseUri,
      key,
    ), () => CorrectionWriteController._registered(this, key));
  }

  String get _collection =>
      'ranches/${scope.identity!.ranchId}/correction-requests/';
  static const _pageSize = 20;

  bool _canSend() => scope.isCurrent && isOnline();

  void requireCurrent() {
    if (!scope.isCurrent) throw correctionScopeLost;
  }

  void requireOnline() {
    requireCurrent();
    if (!isOnline()) throw correctionOffline;
  }

  Future<CorrectionPage> list({
    int page = 1,
    CorrectionStatus? status,
    String? animalId,
    bool Function()? isOpen,
  }) async {
    requireOnline();
    if (page < 1 || (animalId != null && !correctionId(animalId))) {
      throw _invalidInput;
    }
    final query = Uri(
      queryParameters: {
        'kind': birthCorrectionKind,
        'page': '$page',
        'page_size': '$_pageSize',
        if (status != null) 'status': status.code,
        'animal_id': ?animalId,
      },
    ).query;
    final result = await _client.get(
      '$_collection?$query',
      canSend: () => _canSend() && (isOpen?.call() ?? true),
    );
    if (isOpen?.call() == false) throw correctionScopeLost;
    requireCurrent();
    if (result is ApiFailure) throw CorrectionFailure.fromApi(result);
    if (result case ApiSuccess(
      statusCode: 200,
      data: final List<Object?> data,
      :final meta,
    )) {
      final pagination = AnimalPagination.tryParse(meta['pagination']);
      final requests = data.map(_parse).toList();
      if (pagination != null &&
          pagination.page == page &&
          pagination.pageSize == _pageSize &&
          data.length ==
              (pagination.hasNext
                  ? _pageSize
                  : pagination.totalItems - (page - 1) * _pageSize) &&
          requests.every(
            (request) =>
                request != null && (status == null || request.status == status),
          ) &&
          requests.map((request) => request?.id).toSet().length ==
              data.length) {
        return (
          requests: List<CorrectionRequest>.unmodifiable(
            requests.cast<CorrectionRequest>(),
          ),
          pagination: pagination,
        );
      }
    }
    throw _invalidResponse;
  }

  Future<CorrectionRequest> detail(String id, {bool Function()? isOpen}) async {
    requireOnline();
    if (!correctionId(id)) throw _invalidInput;
    final result = await _client.get(
      '$_collection$id/',
      canSend: () => _canSend() && (isOpen?.call() ?? true),
    );
    if (isOpen?.call() == false) throw correctionScopeLost;
    requireCurrent();
    if (result is ApiFailure) throw CorrectionFailure.fromApi(result);
    if (result case ApiSuccess(statusCode: 200, :final data)) {
      final request = _parse(data);
      if (request != null && request.id == id) return request;
    }
    throw _invalidResponse;
  }

  CorrectionRequest? _parse(Object? data) =>
      CorrectionRequest.tryParse(data, scope.identity!.ranchId);

  bool permitsBirth(AuthorizedBirth birth) =>
      scope.isCurrent &&
      scope.identity == birth.identity &&
      correctionId(birth.identity.affiliationId) &&
      correctionId(birth.birthId) &&
      positiveVersion(birth.version);

  CorrectionCommand create({
    required AuthorizedBirth birth,
    required List<BirthChange> changes,
    required String reason,
    Iterable<String> evidenceIds = const [],
    Iterable<CorrectionEvidence> uploads = const [],
    String? noEvidenceReason,
    String? previousRequestId,
  }) {
    requireCurrent();
    final selected = evidenceIds.toList();
    final uploaded = uploads.toList();
    final evidence = [...selected, ...uploaded.map((file) => file.id)];
    if (!permitsBirth(birth) ||
        !validBirthChanges(
          changes,
          birth.offspringVersions,
          linkedEvidence: birth.evidenceIds,
        ) ||
        !validCorrectionReason(reason) ||
        !selected.every(birth.evidenceIds.contains) ||
        !uploaded.every(
          (file) =>
              identical(file._service.scope, scope) &&
              file._birth.identity == birth.identity &&
              file._birth.birthId == birth.birthId,
        ) ||
        evidence.length > 20 ||
        !evidence.every(correctionId) ||
        evidence.toSet().length != evidence.length ||
        (evidence.isEmpty && noEvidenceReason == null) ||
        (noEvidenceReason != null &&
            !validCorrectionReason(noEvidenceReason)) ||
        (previousRequestId != null && !correctionId(previousRequestId))) {
      throw _invalidInput;
    }
    return _requestWrite(
      '',
      201,
      {
        'kind': birthCorrectionKind,
        'resource_id': birth.birthId,
        'resource_version': birth.version,
        'proposed_changes': changes.map((change) => change.toJson()).toList(),
        'motivo': reason.trim(),
        'evidence_ids': evidence,
        if (noEvidenceReason != null)
          'sin_evidencia_motivo': noEvidenceReason.trim(),
        'previous_request_id': ?previousRequestId,
      },
      CorrectionStatus.pending,
      birthId: birth.birthId,
      birthVersion: birth.version,
    );
  }

  bool permitsCancellation(CorrectionRequest request) =>
      scope.isCurrent &&
      request.ranchId == scope.identity!.ranchId &&
      request.canCancel(scope.identity!.accountId);

  CorrectionCommand cancel(CorrectionRequest request, String reason) {
    requireCurrent();
    if (!permitsCancellation(request) || !validCorrectionReason(reason)) {
      throw _invalidInput;
    }
    return _requestWrite(
      '${request.id}/cancel/',
      200,
      {'base_version': request.requestVersion, 'motivo': reason.trim()},
      CorrectionStatus.cancelled,
      id: request.id,
      birthId: request.birthId,
      birthVersion: request.targetBirthVersion,
    );
  }

  CorrectionCommand _requestWrite(
    String suffix,
    int status,
    Map<String, Object?> fields,
    CorrectionStatus expectedStatus, {
    String? id,
    required String birthId,
    required int birthVersion,
  }) {
    late final operation = newOperationId();
    return CorrectionCommand._(
      this,
      (
        action: id == null ? 'create' : 'cancel',
        resource: (id ?? birthId).toLowerCase(),
      ),
      () => operation,
      () => id,
      (canSend, onDispatch) => _client.post(
        '$_collection$suffix',
        body: {'operation_id': operation, ...fields},
        canSend: canSend,
        onDispatch: onDispatch,
      ),
      (response) {
        final row = _parse(response.data);
        if (response.statusCode != status ||
            row == null ||
            row.status != expectedStatus ||
            (id != null && row.id != id) ||
            row.requesterId != scope.identity!.accountId ||
            row.birthId != birthId ||
            row.targetBirthVersion != birthVersion ||
            !_confirmed(response, operation, row.id, row.requestVersion)) {
          return null;
        }
        return row.id;
      },
    );
  }

  CorrectionCommand upload(
    AuthorizedBirth birth,
    ProcessedEvidenceImage image,
  ) {
    requireCurrent();
    if (!permitsBirth(birth)) throw _invalidInput;
    late final file = newOperationId();
    late final operation = newOperationId();
    return CorrectionCommand._(
      this,
      (action: 'upload', resource: birth.birthId.toLowerCase()),
      () => operation,
      () => file,
      (canSend, onDispatch) => _client.uploadPhoto(
        'files/',
        fields: {
          'operation_id': operation,
          'file_id': file,
          'resource_id': birth.birthId,
          'purpose': 'CORRECTION',
          'sha256': image.hash,
        },
        bytes: image.bytes,
        canSend: canSend,
        onDispatch: onDispatch,
      ),
      (response) {
        final data = response.data;
        if (response.statusCode == 201 &&
            data is Map<String, Object?> &&
            data['id'] == file &&
            data['status'] == 'AVAILABLE' &&
            positiveVersion(data['version']) &&
            _confirmed(response, operation, file, data['version']! as int)) {
          return file;
        }
        return null;
      },
      evidenceBirth: birth,
    );
  }

  static bool _confirmed(
    ApiSuccess response,
    String operation,
    String resource,
    int version,
  ) {
    final receipt = response.receipt;
    return receipt is ApiReceipt &&
        receipt.status == ApiReceiptStatus.confirmed &&
        receipt.operationId == operation &&
        receipt.resourceId == resource &&
        receipt.resourceVersion == version;
  }
}

enum CorrectionWriteState {
  idle,
  busy,
  uncertain,
  confirmed,
  confirmedUnidentified,
  failed,
  invalidated,
}

/// One in-memory attempt. Calls that could resend are explicit user actions.
final class CorrectionWriteController extends ChangeNotifier {
  CorrectionWriteController(this.service) : _registeredTarget = null {
    service.scope.addListener(_invalidate);
  }

  CorrectionWriteController._registered(this.service, this._registeredTarget) {
    service.scope.addListener(_invalidate);
  }

  final ApiCorrectionService service;
  final _WriteTarget? _registeredTarget;
  bool get _isCurrent =>
      _state != CorrectionWriteState.invalidated && service.scope.isCurrent;
  CorrectionCommand? _command;
  _LeaseKey? _leaseKey;
  Object? _leaseToken;
  bool _dispatched = false;
  Map<_LeaseKey, Object>? get _leases =>
      _sessionLeases[service.scope.identity!.session];
  CorrectionWriteState _state = CorrectionWriteState.idle;
  CorrectionWriteState get state => _state;
  String? _message;
  String? get message => _isCurrent ? _message : null;
  String? _resourceId;
  String? get resourceId => _isCurrent ? _resourceId : null;
  CorrectionEvidence? _evidence;
  CorrectionEvidence? get evidence => _isCurrent ? _evidence : null;
  bool _mayRetry = false;
  bool get mayRetry => _isCurrent && _mayRetry;

  bool get locked =>
      _state == CorrectionWriteState.busy ||
      _state == CorrectionWriteState.uncertain;
  bool get confirmed =>
      _state == CorrectionWriteState.confirmed ||
      _state == CorrectionWriteState.confirmedUnidentified;

  Future<void> start(CorrectionCommand command) async {
    if (locked ||
        confirmed ||
        !_isCurrent ||
        command._started ||
        !identical(command._service, service) ||
        (_registeredTarget != null && _registeredTarget != command._target)) {
      return;
    }
    if (!service.isOnline()) {
      _finish(CorrectionWriteState.failed, correctionOffline.message);
      return;
    }
    final identity = service.scope.identity!;
    final target = command._target;
    final key = (
      account: identity.accountId.toLowerCase(),
      ranch: identity.ranchId.toLowerCase(),
      api: service._client.config.baseUri,
      // Upload and creation are exclusive steps for the same birth.
      target: (
        action: target.action == 'cancel' ? 'cancel' : 'birth',
        resource: target.resource,
      ),
    );
    final leases = _leases ?? (_sessionLeases[identity.session] = {});
    if (leases.containsKey(key) || leases.length >= _maxUnsettledWrites) {
      _finish(
        CorrectionWriteState.failed,
        'Hay envíos pendientes de verificar. Consulta su resultado antes de iniciar este trámite.',
      );
      return;
    }
    final token = Object();
    leases[key] = token;
    _leaseKey = key;
    _leaseToken = token;
    _dispatched = false;
    command._started = true;
    _command = command;
    await _dispatch(command);
  }

  Future<void> _dispatch(
    CorrectionCommand command, {
    bool reconciling = false,
  }) async {
    var result =
        const ApiTransportError(ApiTransportProblem.noConnection) as ApiResult;
    _finish(CorrectionWriteState.busy, null);
    try {
      result = await command._send(
        () => _owns(command) && service.isOnline(),
        () => _dispatched = true,
      );
    } on Exception {
      // The transport may have accepted the request before it failed.
    }
    if (!_owns(command)) return;
    if (result is ApiSuccess) {
      final resource = command._read(result);
      if (resource != null) {
        _finish(CorrectionWriteState.confirmed, null, resource: resource);
        return;
      }
    }
    if (result is ApiNormalizedError &&
        result.statusCode < 500 &&
        result.statusCode != 408 &&
        result.statusCode != 429) {
      final message = CorrectionFailure.fromApi(result).message;
      if (reconciling) {
        _uncertain(action: message);
        return;
      }
      _finish(CorrectionWriteState.failed, message);
      return;
    }
    if (_dispatched) {
      _uncertain();
    } else {
      _finish(CorrectionWriteState.failed, correctionOffline.message);
    }
  }

  Future<void> consultReceipt() async {
    final command = _command;
    if (_state != CorrectionWriteState.uncertain ||
        command == null ||
        !_isCurrent) {
      return;
    }
    if (!service.isOnline()) {
      _uncertain(allowRetry: mayRetry, action: correctionOffline.message);
      return;
    }
    _finish(CorrectionWriteState.busy, null);
    final ReceiptLookupResult result;
    try {
      final lookup = ApiOperationReceiptLookup(
        service._client,
        canSend: () => _owns(command) && service.isOnline(),
      );
      result = await lookup.lookup(command.operationId);
    } on Exception {
      if (_owns(command)) _uncertain();
      return;
    }
    if (!_owns(command)) return;
    switch (result) {
      case ReceiptFound(
        :final receipt,
        :final error,
        :final hasExplicitResourceFields,
        :final requiresReview,
        :final hasReviewFlag,
      ):
        final id = receipt.resourceId;
        if (receipt.operationId != command.operationId ||
            receipt.purgeLocalCopy) {
          _uncertain();
        } else if (receipt.status == ApiReceiptStatus.confirmed &&
            error == null &&
            !requiresReview &&
            hasExplicitResourceFields &&
            id == null &&
            receipt.resourceVersion == null &&
            command.evidenceBirth == null) {
          final target = command.expectedId;
          _finish(
            target == null
                ? CorrectionWriteState.confirmedUnidentified
                : CorrectionWriteState.confirmed,
            null,
            resource: target,
          );
        } else if (receipt.status == ApiReceiptStatus.confirmed &&
            error == null &&
            !requiresReview &&
            correctionId(id) &&
            positiveVersion(receipt.resourceVersion) &&
            (command.expectedId == null || command.expectedId == id)) {
          _finish(CorrectionWriteState.confirmed, null, resource: id);
        } else if ((receipt.status == ApiReceiptStatus.conflict ||
                receipt.status == ApiReceiptStatus.rejected) &&
            error != null &&
            hasReviewFlag &&
            !requiresReview &&
            hasExplicitResourceFields &&
            id == null &&
            receipt.resourceVersion == null &&
            receipt.clientRefs.isEmpty) {
          _finish(
            CorrectionWriteState.failed,
            'OviAPI confirmó que la operación no se completó.',
          );
        } else {
          _uncertain();
        }
      case ReceiptAbsent():
        _uncertain(allowRetry: true);
      case ReceiptLookupFailed(:final message):
        _uncertain(action: message.action);
    }
  }

  Future<void> retry() async {
    final command = _command;
    if (_state != CorrectionWriteState.uncertain ||
        !mayRetry ||
        command == null ||
        !_isCurrent) {
      return;
    }
    if (!service.isOnline()) {
      _uncertain(allowRetry: true, action: correctionOffline.message);
      return;
    }
    await _dispatch(command, reconciling: true);
  }

  bool _owns(CorrectionCommand command) =>
      _isCurrent && identical(_command, command) && _holdsLease;

  bool get _holdsLease =>
      _leaseToken != null && identical(_leases?[_leaseKey], _leaseToken);

  void _releaseLease() {
    if (_holdsLease) _leases!.remove(_leaseKey);
    _leaseKey = null;
    _leaseToken = null;
  }

  void _detachLease() {
    if (!_dispatched) {
      _releaseLease();
      return;
    }
    _leaseKey = null;
    _leaseToken = null;
  }

  void invalidate() => _invalidate();

  void _uncertain({bool allowRetry = false, String? action}) => _finish(
    CorrectionWriteState.uncertain,
    action == null
        ? 'Resultado sin confirmar.'
        : 'Resultado sin confirmar. $action',
    allowRetry: allowRetry,
  );

  void _finish(
    CorrectionWriteState state,
    String? message, {
    String? resource,
    bool allowRetry = false,
  }) {
    _state = state;
    _message = message;
    _resourceId = resource;
    final birth = _command?.evidenceBirth;
    _evidence = resource != null && birth != null
        ? CorrectionEvidence._(service, birth, resource)
        : null;
    _mayRetry = allowRetry;
    if (state == CorrectionWriteState.confirmed ||
        state == CorrectionWriteState.failed) {
      _releaseLease();
    } else if (state == CorrectionWriteState.invalidated) {
      // The server outcome is unknown. Keep only the reservation in the
      // session registry, and drop this controller's authority over it.
      _detachLease();
    }
    if (!locked) _command = null;
    notifyListeners();
  }

  void _invalidate() => _finish(CorrectionWriteState.invalidated, null);

  @override
  void dispose() {
    service.scope.removeListener(_invalidate);
    _state = CorrectionWriteState.invalidated;
    _detachLease();
    _command = null;
    _resourceId = null;
    _evidence = null;
    _message = null;
    super.dispose();
  }
}
