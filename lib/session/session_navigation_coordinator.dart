import 'dart:async';

import 'package:flutter/widgets.dart';

import 'offline_access_policy.dart';
import 'session_controller.dart';
import 'session_models.dart';
import 'session_protection_controller.dart';
import 'session_protection_ports.dart';

/// Adapters supplied by the host when genuine protection services exist.
final class SessionNavigationDependencies {
  const SessionNavigationDependencies({
    required this.deviceId,
    required this.clock,
    required this.readAuthorization,
    required this.membershipAllows,
    this.unlockProvider,
    this.authorizationProvider,
  });

  final String deviceId;
  final MonotonicClock clock;
  final Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity)
  readAuthorization;
  final bool Function(RanchMembership, OfflinePermission) membershipAllows;
  final LocalUnlockProvider? unlockProvider;
  final OfflineAuthorizationProvider? authorizationProvider;
}

typedef _AuthorizationRequest = ({
  OfflineIdentity identity,
  int generation,
  int lockGeneration,
  int sequence,
});

final class SessionNavigationCoordinator extends ChangeNotifier
    with WidgetsBindingObserver
    implements LocalStoreAccessSource {
  SessionNavigationCoordinator(this._session, this._dependencies)
    : policy = OfflineAccessPolicy(
        _dependencies?.clock ?? const _UnavailableClock(),
      ),
      protection = SessionProtectionController(
        clock: _dependencies?.clock ?? const _UnavailableClock(),
        unlockProvider: _dependencies?.unlockProvider,
      ) {
    _session.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _sessionChanged();
  }

  final SessionController _session;
  final SessionNavigationDependencies? _dependencies;
  final OfflineAccessPolicy policy;
  final SessionProtectionController protection;
  final _lifecycleChanges = ChangeNotifier();
  OfflineAuthorizationMetadata? _metadata;
  final _supersededStoredIdentities = <OfflineIdentity>{};
  int _generation = 0;
  int _requestSequence = 0;
  bool _disposed = false;

  int get generation => _generation;
  bool get hasSession => _session.state is ActiveSession;
  OfflineAuthorizationMetadata? get metadata => _metadata;

  @override
  late final Listenable localStoreAccessChanges = Listenable.merge([
    this,
    protection,
    _lifecycleChanges,
  ]);

  @override
  LocalStoreAccessDecision? get localStoreAccess {
    final currentIdentity = identity;
    final permission = shellPermission;
    if (currentIdentity == null || permission == null) return null;
    final lockGeneration = protection.lockGeneration;
    final remaining = _accessFor(
      permission,
      generation: _generation,
      lockGeneration: lockGeneration,
    )?.remaining;
    if (remaining == null) return null;
    return (
      context: (
        identity: currentIdentity,
        authorizationId: _metadata!.authorization.id,
        permission: permission,
        generation: _generation,
        lockGeneration: lockGeneration,
      ),
      remaining: remaining,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        protection.resume();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        protection.suspend();
      case AppLifecycleState.inactive:
        break;
    }
    _lifecycleChanges.notifyListeners();
  }

  /// An active account with no active membership. It has no ranch whose
  /// records could be shown, so the host may present the online account area
  /// (create a ranch, RF-02) outside the protection gate. This grants no
  /// offline permission: [shellPermission], [localStoreAccess] and
  /// [canAccess] stay closed.
  bool get isAccountOnly {
    final session = _session.state;
    return session is ActiveSession && session.memberships.isEmpty;
  }

  OfflineIdentity? get identity {
    final session = _session.state;
    final deviceId = _dependencies?.deviceId;
    if (session is! ActiveSession || deviceId == null || deviceId.isEmpty) {
      return null;
    }
    return (accountId: session.account.id, deviceId: deviceId);
  }

  /// The current shell contains account selection and no business routes.
  /// Without a selected ranch, an eligible membership can admit that shell.
  OfflinePermission? get shellPermission {
    final session = _session.state;
    final grant = _metadata?.authorization;
    if (session is! ActiveSession || grant == null) return null;
    final selected = session.activeMembership;
    final memberships = selected == null ? session.memberships : [selected];
    for (final permission in grant.permissions) {
      if (permission.capability == OfflineCapability.consult &&
          memberships.any((membership) => _allows(membership, permission))) {
        return permission;
      }
    }
    return null;
  }

  bool _allows(RanchMembership membership, OfflinePermission permission) =>
      membership.isActive &&
      membership.ranch.id == permission.ranchId &&
      (_dependencies?.membershipAllows(membership, permission) ?? false);

  /// For protected destinations and actions. A captured context is invalid
  /// after a navigation transition, lock or suspension.
  bool canAccess(
    OfflinePermission permission, {
    required int generation,
    required int lockGeneration,
  }) =>
      _accessFor(
        permission,
        generation: generation,
        lockGeneration: lockGeneration,
      )?.status ==
      OfflineAccessStatus.valid;

  @override
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  ) =>
      context.identity == identity &&
      canAccess(
        permission,
        generation: context.generation,
        lockGeneration: context.lockGeneration,
      );

  OfflineAccessDecision? _accessFor(
    OfflinePermission permission, {
    required int generation,
    required int lockGeneration,
  }) {
    if (_disposed ||
        generation != _generation ||
        lockGeneration != protection.lockGeneration ||
        protection.isLocked) {
      return null;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return null;
    }
    final session = _session.state;
    final currentIdentity = identity;
    final membership = session is ActiveSession
        ? session.activeMembership
        : null;
    if (currentIdentity == null ||
        membership == null ||
        !_allows(membership, permission)) {
      return null;
    }
    return policy.evaluate(
      metadata: _metadata,
      identity: currentIdentity,
      permission: permission,
    );
  }

  void _sessionChanged() {
    _generation++;
    _metadata = null;
    protection.lock();
    notifyListeners();
    final currentIdentity = identity;
    final read = _dependencies?.readAuthorization;
    if (currentIdentity != null &&
        read != null &&
        !_supersededStoredIdentities.contains(currentIdentity)) {
      unawaited(_load(_beginRequest(currentIdentity), read));
    }
  }

  _AuthorizationRequest _beginRequest(OfflineIdentity identity) => (
    identity: identity,
    generation: _generation,
    lockGeneration: protection.lockGeneration,
    sequence: ++_requestSequence,
  );

  bool _isCurrent(_AuthorizationRequest request) =>
      !_disposed &&
      request.identity == identity &&
      request.generation == _generation &&
      request.lockGeneration == protection.lockGeneration &&
      request.sequence == _requestSequence;

  /// Refreshes the current identity without changing the local lock state.
  /// Unavailable or obsolete responses cannot change the existing grant.
  Future<void> refreshAuthorization() async {
    final currentIdentity = identity;
    final provider = _dependencies?.authorizationProvider;
    if (_disposed || currentIdentity == null || provider == null) return;
    final request = _beginRequest(currentIdentity);
    final OfflineAuthorizationUpdate update;
    try {
      update = await provider.requestAuthorization(currentIdentity);
    } on Exception {
      return;
    }
    if (!_isCurrent(request)) return;
    switch (update) {
      case OfflineAuthorizationVerified(:final metadata):
        final authorization = metadata.authorization;
        if (authorization.identity != request.identity) return;
        if (authorization.revoked || authorization.permissions.isEmpty) {
          invalidateAuthorization();
          return;
        }
        if (policy
                .evaluate(
                  metadata: metadata,
                  identity: request.identity,
                  permission: authorization.permissions.first,
                )
                .status !=
            OfflineAccessStatus.valid) {
          invalidateAuthorization();
          return;
        }
        _supersededStoredIdentities.add(request.identity);
        _metadata = metadata;
        _generation++;
        notifyListeners();
      case OfflineAuthorizationWithdrawn():
        invalidateAuthorization();
      case OfflineAuthorizationUnavailable():
        break;
    }
  }

  /// Withdraws access immediately. The previous protected copy cannot be
  /// restored for this identity by this coordinator, even after A → B → A.
  /// Durable invalidation is deferred until API-028 defines revisions.
  void invalidateAuthorization() {
    final currentIdentity = identity;
    if (_disposed || currentIdentity == null) return;
    _supersededStoredIdentities.add(currentIdentity);
    _metadata = null;
    _generation++;
    protection.lock();
    notifyListeners();
  }

  Future<void> _load(
    _AuthorizationRequest request,
    Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity) read,
  ) async {
    OfflineAuthorizationMetadata? metadata;
    try {
      metadata = await read(request.identity);
    } on Exception {
      // A failed protected read leaves authorization unavailable.
    }
    if (!_isCurrent(request) ||
        _supersededStoredIdentities.contains(request.identity) ||
        (metadata != null &&
            metadata.authorization.identity != request.identity)) {
      return;
    }
    _metadata = metadata;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_sessionChanged);
    _lifecycleChanges.dispose();
    protection.dispose();
    super.dispose();
  }
}

/// Binds permission checks to the protected navigator that received them.
class SessionNavigationScope extends InheritedWidget {
  SessionNavigationScope({
    super.key,
    required SessionNavigationCoordinator coordinator,
    required super.child,
  }) : _coordinator = coordinator,
       _generation = coordinator.generation,
       _lockGeneration = coordinator.protection.lockGeneration;

  final SessionNavigationCoordinator _coordinator;
  final int _generation;
  final int _lockGeneration;

  static bool allows(BuildContext context, OfflinePermission permission) {
    if (!context.mounted) return false;
    final scope = context
        .getInheritedWidgetOfExactType<SessionNavigationScope>();
    return scope != null &&
        scope._coordinator.canAccess(
          permission,
          generation: scope._generation,
          lockGeneration: scope._lockGeneration,
        );
  }

  @override
  bool updateShouldNotify(SessionNavigationScope oldWidget) =>
      _coordinator != oldWidget._coordinator ||
      _generation != oldWidget._generation ||
      _lockGeneration != oldWidget._lockGeneration;
}

final class _UnavailableClock implements MonotonicClock {
  const _UnavailableClock();

  @override
  MonotonicReading? read() => null;
}
