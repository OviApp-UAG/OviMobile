/// Contraste de tiempo y trato de reinicios y retiros de acceso sin conexión
/// (MOB-021; reglas 4.3, ADR-004 y ADR-005).
///
/// Se conecta a la protección de sesión y al almacenamiento local solo por
/// sus interfaces públicas:
///
/// - lee la autorización offline vigente y el contador monotónico que ya usa
///   la sesión para sellar el tiempo de cada captura;
/// - envuelve la lectura de la autorización guardada y el proveedor de
///   autorizaciones para que un retiro detectado siga oculto tras reiniciar;
/// - oculta de inmediato con `invalidateAuthorization` y entrega la cola
///   anterior con una apertura restringida de la base de la cuenta.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../session/offline_access_policy.dart';
import '../session/session_controller.dart';
import '../session/session_navigation_coordinator.dart';
import '../session/session_protection_ports.dart';
import '../storage/local_store.dart';
import '../storage/storage_clock.dart';
import 'capture_time.dart';
import 'capture_time_stamper.dart';
import 'restricted_queue.dart';
import 'revocation_records.dart';

/// Lo que el anfitrión entrega para activar el módulo.
///
/// Sin estas dependencias el módulo queda inerte: no guarda retiros, no
/// muestra avisos y no cambia nada de la sesión.
final class OfflineTrustDependencies {
  const OfflineTrustDependencies({
    required this.records,
    this.delivery,
    this.wallClock = utcNow,
    this.tolerance = CaptureTimeStamper.defaultTolerance,
    this.uncertainty = const TimeUncertainty(),
  });

  /// Registro durable de retiros (almacén seguro del sistema en el teléfono).
  final RevocationRecordStore records;

  /// Entrega de la cola anterior por `sync/operations/` (MOB-020). Sin ella
  /// la cola de un rancho retirado se conserva cifrada y no se purga.
  final RestrictedDeliveryPort? delivery;

  /// Reloj de pared del teléfono; se sustituye en pruebas.
  final StorageClock wallClock;

  /// Diferencia admitida entre reloj y estimación (reglas 4.3: 5 minutos).
  final Duration tolerance;
  final TimeUncertainty uncertainty;
}

typedef _ActiveAccount = ({String accountId, Set<String> ranchIds});

final class OfflineTrustController extends ChangeNotifier {
  OfflineTrustController({
    required this._session,
    required this._openStore,
    this._dependencies,
  }) {
    _session.addListener(_sessionChanged);
    _sessionChanged();
  }

  final SessionController _session;
  final LocalStoreOpenFn _openStore;
  final OfflineTrustDependencies? _dependencies;

  SessionNavigationCoordinator? _navigation;
  String? _deviceId;
  MonotonicClock? _clock;
  _ActiveAccount? _active;
  String? _displayAccount;
  CaptureTimeContext? _clockCheck;
  final _ledgers = <String, RevocationLedger>{};

  /// Cambios de cuentas cuyo registro guardado todavía no se pudo leer. No
  /// se escriben: se combinan con lo guardado cuando la lectura funcione.
  final _volatile = <String, RevocationLedger>{};
  final _unsaved = <String>{};
  final _knownRanches = <String, Set<String>>{};
  final _lastGrant = <String, OfflineAuthorizationMetadata>{};
  final _inFlight = <Future<void>>{};
  Future<void> _writes = Future<void>.value();
  Future<void> _deliveries = Future<void>.value();
  bool _notifyPending = false;
  bool _disposed = false;

  /// Indica si el anfitrión activó el módulo.
  bool get isActive => _dependencies != null;

  /// Último contraste del reloj con la autorización vigente, o `null` si no
  /// hay autorización. Se actualiza al volver a la aplicación, al cambiar el
  /// acceso y en cada captura sellada.
  CaptureTimeContext? get clockCheck => _clockCheck;

  /// Bloqueo vigente de la cuenta en sesión o, sin sesión, de la última
  /// cuenta de esta ejecución (para avisarle en el acceso que lo pendiente
  /// se conserva), o `null`.
  AccessHold? get hold => _view(_active?.accountId ?? _displayAccount)?.hold;

  /// A live profile cannot override a device or account hold. An unreadable
  /// revocation ledger must be retried before opening the online workspace.
  Future<bool> allowsOnlineAccount(String accountId) async {
    if (!isActive) return true;
    if (!_accountActive(accountId)) return false;
    final ledger = await _ledgerOf(accountId);
    return _accountActive(accountId) && ledger != null && hold == null;
  }

  /// Ranchos retirados de la cuenta **en sesión**. Sin sesión no se informa
  /// nada de ellos: ni cuántos son ni cuántas capturas esperan.
  List<RevocationRecord> get records =>
      List.unmodifiable(_view(_active?.accountId)?.records.values ?? const []);

  /// Un retiro detectado todavía no se pudo guardar en el almacén seguro.
  /// Sigue oculto mientras la aplicación esté abierta y se reintenta.
  bool get hasUnsavedRecords => _unsaved.isNotEmpty;

  /// Indica si «Entregar ahora» puede hacer algo.
  bool get canDeliver {
    final account = _active?.accountId;
    final ledger = account == null ? null : _ledgers[account];
    return _dependencies?.delivery != null &&
        ledger != null &&
        !(ledger.hold?.heldForSupport ?? false) &&
        ledger.records.values.any(
          (record) => record.stage == RevocationStage.pendingDelivery,
        );
  }

  /// Se completa cuando termina el trabajo en curso.
  Future<void> get idle async {
    while (_inFlight.isNotEmpty) {
      await Future.wait(_inFlight.toList());
    }
  }

  /// Registro conocido de [account]: el guardado o, si todavía no se pudo
  /// leer, lo detectado en esta ejecución.
  RevocationLedger? _view(String? account) =>
      account == null ? null : _ledgers[account] ?? _volatile[account];

  CaptureTimeStamper get _stamper {
    final dependencies = _dependencies;
    return CaptureTimeStamper(
      clock: _clock ?? const _NoClock(),
      wallClock: dependencies?.wallClock ?? utcNow,
      tolerance: dependencies?.tolerance ?? CaptureTimeStamper.defaultTolerance,
      uncertainty: dependencies?.uncertainty ?? const TimeUncertainty(),
    );
  }

  /// Envuelve las dependencias de la protección de sesión.
  ///
  /// La autorización guardada deja de valer si hay un bloqueo de la cuenta,
  /// pierde los ranchos retirados, y cada respuesta del proveedor de
  /// autorizaciones se revisa para detectar ranchos que ya no se conceden.
  SessionNavigationDependencies? guard(SessionNavigationDependencies? host) {
    if (host == null) return null;
    _deviceId = host.deviceId;
    _clock = host.clock;
    if (!isActive) return host;
    final provider = host.authorizationProvider;
    return SessionNavigationDependencies(
      deviceId: host.deviceId,
      clock: host.clock,
      readAuthorization: (identity) =>
          _readStored(host.readAuthorization, identity),
      membershipAllows: host.membershipAllows,
      unlockProvider: host.unlockProvider,
      authorizationProvider: provider == null
          ? null
          : _WatchedAuthorizationProvider(this, provider),
    );
  }

  /// Conecta el coordinador ya creado con las dependencias de [guard].
  void attach(SessionNavigationCoordinator navigation) {
    _navigation?.localStoreAccessChanges.removeListener(_accessChanged);
    _navigation = navigation;
    navigation.localStoreAccessChanges.addListener(_accessChanged);
    _accessChanged();
    // Al abrir la aplicación: lo que quedó pendiente de una ejecución
    // anterior se intenta entregar sin esperar otro cambio de sesión.
    final account = _active?.accountId;
    if (account != null && isActive) {
      unawaited(_track(() => _deliver(account)));
    }
  }

  /// Contexto temporal para una captura que se confirma ahora.
  ///
  /// Quien captura guarda `toContract()` en `OperationCapture.captureContext`
  /// junto con la referencia de la autorización. No decide si se puede
  /// capturar ni cambia la fecha efectiva.
  CaptureTimeContext stampCapture({bool monthlyCutoffApplies = true}) {
    final context = _stamper.stamp(
      _navigation?.metadata,
      monthlyCutoffApplies: monthlyCutoffApplies,
    );
    if (isActive) _setClockCheck(context);
    return context;
  }

  /// Registra un retiro de acceso informado por el servidor.
  ///
  /// Primero oculta: invalida la autorización en memoria antes de cualquier
  /// espera. Después guarda el retiro y, si es de un rancho, intenta la
  /// entrega restringida. Nunca borra capturas sin acuse durable.
  Future<void> reportRevocation(AccessRevocation revocation) {
    final accountId = revocation.accountId;
    final state = _session.state;
    final current = state is ActiveSession && state.account.id == accountId;
    final metadata = current ? _navigation?.metadata : null;
    final authorizationId =
        revocation.authorizationId ?? metadata?.authorization.id;
    final ranchIds =
        revocation.ranchIds ??
        {
          ...?_knownRanches[accountId],
          if (metadata != null)
            for (final permission in metadata.authorization.permissions)
              permission.ranchId,
          if (current)
            for (final membership in state.memberships) membership.ranch.id,
        };
    if (current) _navigation?.invalidateAuthorization();
    _displayAccount = accountId;
    if (!isActive) return Future<void>.value();
    return _track(() async {
      await _mutate(
        accountId,
        (ledger) => _withRevocation(
          ledger,
          revocation.kind,
          ranchIds: ranchIds,
          revokedAt: revocation.revokedAt,
          authorizationId: authorizationId,
        ),
      );
      _notify();
      await _deliver(accountId);
    });
  }

  /// Intenta entregar la cola anterior de los ranchos retirados.
  Future<void> deliverPending() {
    final account = _active?.accountId;
    if (account == null || !isActive) return Future<void>.value();
    return _track(() => _deliver(account));
  }

  /// Marca como visto el aviso de un rancho cuya cola anterior ya tiene
  /// acuse. El registro se conserva para mantener oculto el rancho.
  Future<void> acknowledge(String ranchId) {
    final account = _active?.accountId ?? _displayAccount;
    if (account == null || !isActive) return Future<void>.value();
    return _track(() async {
      await _mutate(account, (ledger) {
        final record = ledger.records[ranchId];
        return record == null ||
                record.stage != RevocationStage.purged ||
                record.acknowledged
            ? ledger
            : ledger.withRecord(record.copyWith(acknowledged: true));
      });
      _notify();
    });
  }

  RevocationLedger _withRevocation(
    RevocationLedger ledger,
    RevocationKind kind, {
    required Set<String> ranchIds,
    DateTime? revokedAt,
    String? authorizationId,
  }) {
    final now = _dependencies!.wallClock().toUtc();
    if (kind == RevocationKind.permission) {
      // El retiro de un rancho no invalida de forma durable la autorización
      // de los demás: al volver a leer la autorización guardada se le quitan
      // los ranchos retirados. (Un retiro informado con `reportRevocation`
      // sí bloquea todo en esta ejecución, hasta una autorización nueva.)
      var next = ledger;
      for (final ranchId in ranchIds) {
        next = next.withRecord(
          _recordFor(next.records[ranchId], ranchId, now, revokedAt),
        );
      }
      return next;
    }
    final previous = ledger.hold;
    return ledger.copyWith(
      revokedAuthorizationIds: {
        ...ledger.revokedAuthorizationIds,
        ?authorizationId,
      },
      distrustStored: true,
      trustedAuthorizationIds: const <String>[],
      hold: AccessHold(
        // Una suspensión ya registrada no se rebaja a un retiro de sesión.
        kind: previous != null && previous.heldForSupport
            ? previous.kind
            : kind,
        detectedAt: previous?.detectedAt ?? now,
        revokedAt: revokedAt ?? previous?.revokedAt,
        ranchIds: {...?previous?.ranchIds, ...ranchIds},
      ),
    );
  }

  static RevocationRecord _recordFor(
    RevocationRecord? existing,
    String ranchId,
    DateTime now,
    DateTime? revokedAt,
  ) => existing != null && existing.stage == RevocationStage.pendingDelivery
      ? existing.copyWith(revokedAt: existing.revokedAt ?? revokedAt)
      : RevocationRecord(
          ranchId: ranchId,
          detectedAt: now,
          revokedAt: revokedAt,
        );

  void _sessionChanged() {
    if (_disposed) return;
    final state = _session.state;
    if (state is! ActiveSession) {
      _active = null;
      _notify();
      return;
    }
    final accountId = state.account.id;
    final ranchIds = {
      for (final membership in state.memberships) membership.ranch.id,
    };
    final previous = _active;
    _active = (accountId: accountId, ranchIds: ranchIds);
    _displayAccount = accountId;
    if (!isActive) return;
    // Mismo proceso, misma cuenta: un rancho que el servidor dejó de
    // entregar entre dos cargas de vínculos es un retiro de permiso. El
    // vínculo ausente ya lo oculta; aquí se registra para entregar su cola.
    final lost = previous != null && previous.accountId == accountId
        ? previous.ranchIds.difference(ranchIds)
        : const <String>{};
    _knownRanches.putIfAbsent(accountId, () => {})
      ..addAll(ranchIds)
      ..removeAll(lost);
    unawaited(
      _track(() async {
        await _mutate(accountId, (ledger) {
          // También los ranchos que la cuenta tenía cuando se bloqueó y que
          // el servidor ya no entrega al volver a iniciar sesión.
          final hold = ledger.hold;
          final gone = {...lost, ...?hold?.ranchIds.difference(ranchIds)};
          if (gone.isEmpty) return ledger;
          final next = _withRevocation(
            ledger,
            RevocationKind.permission,
            ranchIds: gone,
          );
          return hold == null
              ? next
              : next.copyWith(
                  hold: AccessHold(
                    kind: hold.kind,
                    detectedAt: hold.detectedAt,
                    revokedAt: hold.revokedAt,
                    ranchIds: hold.ranchIds.intersection(ranchIds),
                  ),
                );
        });
        _notify();
        await _deliver(accountId);
      }),
    );
  }

  void _accessChanged() {
    if (_disposed || !isActive) return;
    final metadata = _navigation?.metadata;
    _setClockCheck(metadata == null ? null : _stamper.stamp(metadata));
  }

  void _setClockCheck(CaptureTimeContext? check) {
    final changed =
        (check?.clockWarning ?? false) != (_clockCheck?.clockWarning ?? false);
    _clockCheck = check;
    if (changed) _notify();
  }

  void _rememberGrant(String accountId, OfflineAuthorizationMetadata metadata) {
    _lastGrant[accountId] = metadata;
    _knownRanches.putIfAbsent(accountId, () => {}).addAll([
      for (final permission in metadata.authorization.permissions)
        permission.ranchId,
    ]);
  }

  Future<OfflineAuthorizationMetadata?> _readStored(
    Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity) read,
    OfflineIdentity identity,
  ) async {
    final stored = await read(identity);
    if (stored == null) return null;
    // Sin poder leer el registro de retiros no se concede nada.
    final ledger = await _ledgerOf(identity.accountId);
    final authorization = stored.authorization;
    if (ledger == null || !ledger.allowsStoredAuthorization(authorization.id)) {
      return null;
    }
    final revoked = ledger.revokedRanchIds;
    final permissions = {
      for (final permission in authorization.permissions)
        if (!revoked.contains(permission.ranchId)) permission,
    };
    if (permissions.isEmpty) return null;
    final metadata = permissions.length == authorization.permissions.length
        ? stored
        : OfflineAuthorizationMetadata(
            authorization: OfflineAuthorization(
              id: authorization.id,
              identity: authorization.identity,
              serverReferenceAt: authorization.serverReferenceAt,
              expiresAt: authorization.expiresAt,
              permissions: permissions,
              revoked: authorization.revoked,
            ),
            referenceReading: stored.referenceReading,
          );
    if (authorization.identity == identity) {
      _rememberGrant(identity.accountId, metadata);
    }
    return metadata;
  }

  Future<void> _authorizationAnswered(
    OfflineIdentity identity,
    OfflineAuthorizationMetadata? previous,
    OfflineAuthorizationUpdate update,
  ) async {
    final accountId = identity.accountId;
    switch (update) {
      case OfflineAuthorizationUnavailable():
        return;
      case OfflineAuthorizationWithdrawn():
        await _track(() => _withdrawn(accountId, previous));
      case OfflineAuthorizationVerified(:final metadata):
        final authorization = metadata.authorization;
        if (authorization.identity != identity) return;
        if (authorization.revoked || authorization.permissions.isEmpty) {
          await _track(() => _withdrawn(accountId, previous));
        } else if (_usable(identity, metadata)) {
          await _track(() => _granted(accountId, previous, metadata));
        } else {
          // La sesión la descartará (vencida o sin contador comparable):
          // no termina un bloqueo ni cambia lo registrado.
          return;
        }
    }
    _notify();
    // La entrega puede tardar: no detiene la respuesta a la sesión.
    unawaited(_track(() => _deliver(accountId)));
  }

  /// Misma comprobación con la que la sesión acepta una autorización nueva.
  bool _usable(
    OfflineIdentity identity,
    OfflineAuthorizationMetadata metadata,
  ) {
    final clock = _clock;
    return clock != null &&
        OfflineAccessPolicy(clock)
                .evaluate(
                  metadata: metadata,
                  identity: identity,
                  permission: metadata.authorization.permissions.first,
                )
                .status ==
            OfflineAccessStatus.valid;
  }

  /// El servidor retiró la autorización offline de esta cuenta en este
  /// dispositivo, sin decir qué rancho: se bloquea todo y no se purga nada.
  Future<void> _withdrawn(
    String accountId,
    OfflineAuthorizationMetadata? previous,
  ) => _mutate(
    accountId,
    (ledger) => _withRevocation(
      ledger,
      RevocationKind.device,
      ranchIds: {
        ...?_knownRanches[accountId],
        if (previous != null)
          for (final permission in previous.authorization.permissions)
            permission.ranchId,
      },
      authorizationId: previous?.authorization.id,
    ),
  );

  /// El servidor entregó una autorización nueva: termina el bloqueo de la
  /// cuenta y los ranchos que vuelve a conceder dejan de estar retirados.
  ///
  /// Un rancho que la autorización nueva no incluye **no** se toma por
  /// retirado: `sync/authorization/` solo responde por los ranchos que se le
  /// pidieron (DOC-002 §1.6.13). Sin permiso no se muestra, y su retiro se
  /// registra cuando lo informa el servidor (vínculos o `reportRevocation`).
  Future<void> _granted(
    String accountId,
    OfflineAuthorizationMetadata? previous,
    OfflineAuthorizationMetadata metadata,
  ) async {
    final authorization = metadata.authorization;
    final granted = {
      for (final permission in authorization.permissions) permission.ranchId,
    };
    await _mutate(accountId, (ledger) {
      if (ledger.isEmpty) return ledger;
      return ledger
          .withoutRecords(ledger.records.keys.where(granted.contains).toList())
          .copyWith(
            clearHold: true,
            trustedAuthorizationIds: {
              ...ledger.trustedAuthorizationIds,
              authorization.id,
            },
          );
    });
    _knownRanches[accountId] = {
      ...granted,
      if (_active?.accountId == accountId) ...?_active?.ranchIds,
    };
    _lastGrant[accountId] = metadata;
  }

  bool _accountActive(String accountId) =>
      !_disposed && _active?.accountId == accountId;

  /// Una entrega a la vez.
  Future<void> _deliver(String accountId) {
    final result = _deliveries.then((_) => _process(accountId));
    _deliveries = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Entrega restringida y purga de los ranchos retirados de [accountId].
  ///
  /// ADR-005: «La sesión debe seguir identificando a la misma cuenta
  /// activa». Con otra cuenta en sesión, o sin sesión, no se abre nada.
  Future<void> _process(String accountId) async {
    final dependencies = _dependencies;
    final deviceId = _deviceId;
    if (dependencies == null || _disposed) return;
    if (_unsaved.contains(accountId)) await _mutate(accountId, (l) => l);
    final ledger = await _ledgerOf(accountId);
    if (ledger == null ||
        deviceId == null ||
        deviceId.isEmpty ||
        (ledger.hold?.heldForSupport ?? false)) {
      return;
    }
    for (final record in ledger.records.values.toList()) {
      if (record.stage != RevocationStage.pendingDelivery) continue;
      if (!_accountActive(accountId)) return;
      final RestrictedQueueOutcome outcome;
      try {
        outcome = await runRestrictedQueue(
          openStore: _openStore,
          accountId: accountId,
          deviceId: deviceId,
          ranchId: record.ranchId,
          isCurrent: () => _accountActive(accountId),
          delivery: dependencies.delivery,
        );
      } catch (_) {
        // Sin poder abrir o leer la cola no se concluye nada: se conserva.
        continue;
      }
      await _mutate(accountId, (current) {
        final existing = current.records[record.ranchId];
        if (existing == null) return current;
        return current.withRecord(
          existing.copyWith(
            stage: outcome.purged
                ? RevocationStage.purged
                : RevocationStage.pendingDelivery,
            awaitingReceipt: outcome.awaitingReceipt,
            retainedOperations: outcome.retainedOperations,
            copiesRemoved: outcome.copiesRemoved,
          ),
        );
      });
      _notify();
    }
  }

  Future<RevocationLedger?> _ledgerOf(String accountId) async {
    final cached = _ledgers[accountId];
    if (cached != null) return cached;
    final dependencies = _dependencies;
    if (dependencies == null) return null;
    try {
      final stored = RevocationLedger.decode(
        await dependencies.records.read(accountId),
      );
      final cachedMeanwhile = _ledgers[accountId];
      if (cachedMeanwhile != null) return cachedMeanwhile;
      final detected = _volatile.remove(accountId);
      if (detected == null) return _ledgers[accountId] = stored;
      // Lo detectado mientras no se podía leer se suma a lo guardado.
      _unsaved.add(accountId);
      return _ledgers[accountId] = _combined(stored, detected);
    } catch (_) {
      // Cualquier fallo del almacén seguro niega el acceso; no se supone
      // que no hay retiros.
      return null;
    }
  }

  /// Suma a lo guardado lo detectado sin poder leerlo. Lo detectado nunca
  /// quita nada de lo guardado: ni un bloqueo ni un rancho retirado.
  static RevocationLedger _combined(
    RevocationLedger stored,
    RevocationLedger detected,
  ) {
    final storedHold = stored.hold;
    final reset = detected.distrustStored;
    return RevocationLedger(
      records: [
        ...stored.records.values,
        for (final record in detected.records.values)
          if (stored.records[record.ranchId]?.stage !=
              RevocationStage.pendingDelivery)
            record,
      ],
      revokedAuthorizationIds: {
        ...stored.revokedAuthorizationIds,
        ...detected.revokedAuthorizationIds,
      },
      trustedAuthorizationIds: {
        if (!reset) ...stored.trustedAuthorizationIds,
        ...detected.trustedAuthorizationIds,
      },
      distrustStored: stored.distrustStored || reset,
      hold: storedHold != null && storedHold.heldForSupport
          ? storedHold
          : detected.hold ?? storedHold,
    );
  }

  /// Aplica [change] sobre el estado más reciente y lo guarda.
  ///
  /// Si el registro guardado no se puede leer, **no se escribe encima**: el
  /// cambio queda en memoria y se combina con lo guardado cuando la lectura
  /// funcione. Mientras tanto no se concede acceso con autorizaciones
  /// guardadas ni se entrega nada.
  Future<void> _mutate(
    String accountId,
    RevocationLedger Function(RevocationLedger) change,
  ) async {
    await _ledgerOf(accountId);
    final base = _ledgers[accountId];
    if (base == null) {
      _volatile[accountId] = change(_volatile[accountId] ?? RevocationLedger());
      _unsaved.add(accountId);
      return;
    }
    final next = change(base);
    _ledgers[accountId] = next;
    if (identical(next, base) && !_unsaved.contains(accountId)) return;
    // Las escrituras salen en orden y siempre con el estado más reciente.
    final write = _writes.then((_) async {
      try {
        await _dependencies!.records.write(
          accountId,
          _ledgers[accountId]!.encode(),
        );
        _unsaved.remove(accountId);
      } catch (_) {
        _unsaved.add(accountId);
      }
    });
    _writes = write;
    await write;
  }

  /// Sigue el trabajo en curso para [idle]. Un fallo aquí nunca borra ni
  /// expone nada: lo ya registrado sigue como estaba.
  Future<void> _track(Future<void> Function() work) {
    final tracked = _guarded(work);
    _inFlight.add(tracked);
    unawaited(tracked.whenComplete(() => _inFlight.remove(tracked)));
    return tracked;
  }

  Future<void> _guarded(Future<void> Function() work) async {
    if (_disposed) return;
    try {
      await work();
    } on Exception {
      // Se conserva lo registrado.
    }
  }

  void _notify() {
    if (_disposed || _notifyPending) return;
    _notifyPending = true;
    // La sesión puede avisar mientras sus widgets se construyen.
    scheduleMicrotask(() {
      _notifyPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_sessionChanged);
    _navigation?.localStoreAccessChanges.removeListener(_accessChanged);
    super.dispose();
  }
}

/// Revisa cada respuesta del proveedor de autorizaciones offline.
final class _WatchedAuthorizationProvider
    implements OfflineAuthorizationProvider {
  const _WatchedAuthorizationProvider(this._owner, this._inner);

  final OfflineTrustController _owner;
  final OfflineAuthorizationProvider _inner;

  @override
  Future<OfflineAuthorizationUpdate> requestAuthorization(
    OfflineIdentity identity,
  ) async {
    final current = _owner._navigation?.metadata;
    final previous =
        current != null && current.authorization.identity == identity
        ? current
        : _owner._lastGrant[identity.accountId];
    final update = await _inner.requestAuthorization(identity);
    await _owner._authorizationAnswered(identity, previous, update);
    return update;
  }
}

final class _NoClock implements MonotonicClock {
  const _NoClock();

  @override
  MonotonicReading? read() => null;
}
