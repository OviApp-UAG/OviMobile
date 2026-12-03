import 'dart:async';

import 'package:flutter/widgets.dart';

import 'api_offline_authorization.dart';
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
  SessionNavigationCoordinator(
    this._session,
    this._dependencies, {
    this.withdrawnRanches,
    this.loadGrant,
    this.saveGrant,
    this.withdrawGrant,
    this.verifyOnlineProfile,
  }) : policy = OfflineAccessPolicy(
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
  final Future<bool> Function(ActiveSession)? verifyOnlineProfile;
  final Future<Set<String>> Function(OfflineIdentity, String)? withdrawnRanches;
  final Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity)?
  loadGrant;
  final Future<void> Function(OfflineAuthorizationMetadata, bool Function())?
  saveGrant;
  final Future<void> Function(OfflineIdentity, String, Set<String>)?
  withdrawGrant;
  final _withdrawnGrants = <(OfflineIdentity, String), Set<String>>{};
  OfflineAuthorizationProvider? onlineAuthorization;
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

  /// A producer membership with API permissions but no locally consultable
  /// section. The stored profile only selects the gate; it cannot admit it.
  ActiveSession? get onlineOnlySession {
    final state = _session.state;
    if (verifyOnlineProfile == null ||
        identity == null ||
        state is! ActiveSession ||
        state.account.needsContactVerification) {
      return null;
    }
    final selected = state.activeMembership;
    final links = selected == null ? state.memberships : [selected];
    if (links.isEmpty ||
        links.any(
          (link) =>
              link.permissions.isEmpty ||
              link.permissions.any(ApiOfflineAuthorization.grantsLocalConsult),
        )) {
      return null;
    }
    return state;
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
    if (session is! ActiveSession ||
        grant == null ||
        onlineOnlySession != null) {
      return null;
    }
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
        onlineOnlySession != null ||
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
    final retained =
        _metadata?.authorization.identity == identity &&
        _metadata != null &&
        _supersededStoredIdentities.contains(identity);
    if (!retained) _metadata = null;
    protection.lock();
    notifyListeners();
    if (retained || onlineOnlySession != null) return;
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
    final provider =
        _dependencies?.authorizationProvider ?? onlineAuthorization;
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
      case OfflineAuthorizationVerified(metadata: final issued):
        if (issued.authorization.identity != request.identity) return;
        final metadata = await _filterGrant(issued);
        if (metadata == null) {
          if (_isCurrent(request)) invalidateAuthorization();
          return;
        }
        if (!_isCurrent(request)) return;
        final authorization = metadata.authorization;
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
        try {
          await saveGrant?.call(metadata, () => _isCurrent(request));
        } on Exception {
          if (_isCurrent(request)) invalidateAuthorization();
          return;
        }
        if (!_isCurrent(request)) return;
        _supersededStoredIdentities.add(request.identity);
        _metadata = metadata;
        _generation++;
        notifyListeners();
      case OfflineAuthorizationWithdrawn(:final ranches):
        final read = _dependencies?.readAuthorization;
        if (_metadata == null &&
            read != null &&
            !_supersededStoredIdentities.contains(currentIdentity)) {
          // Refresh can finish before the startup read of the previous grant.
          final previous = await _readGrant(currentIdentity, read);
          if (!_isCurrent(request)) return;
          _metadata = previous;
        }
        final grant = _metadata?.authorization.id;
        if (grant == null) {
          invalidateAuthorization();
          return;
        }
        final removed = ranches ?? const {''};
        _observeWithdrawal(currentIdentity, grant, removed);
        await withdrawGrant?.call(currentIdentity, grant, removed);
      case OfflineAuthorizationUnavailable():
        break;
    }
  }

  /// Withdraws access immediately. The previous protected copy cannot be
  /// restored for this identity by this coordinator, even after A → B → A.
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
    final metadata = await _readGrant(request.identity, read);
    if (!_isCurrent(request) ||
        _supersededStoredIdentities.contains(request.identity)) {
      return;
    }
    _metadata = metadata?.withoutRanches(
      _withdrawnGrants[(request.identity, metadata.authorization.id)] ?? {},
    );
    notifyListeners();
  }

  Future<OfflineAuthorizationMetadata?> _readGrant(
    OfflineIdentity owner,
    Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity) read,
  ) async {
    try {
      // Without the optional hooks the read starts synchronously and adds no
      // extra turns, as before the hooks existed.
      final load = loadGrant;
      final stored =
          (load == null ? null : await load(owner)) ?? await read(owner);
      if (stored == null || stored.authorization.identity != owner) return null;
      if (withdrawnRanches == null) {
        return stored.withoutRanches(
          _withdrawnGrants[(owner, stored.authorization.id)] ?? const {},
        );
      }
      return await _filterGrant(stored);
    } on Exception {
      return null;
    }
  }

  bool _dropUnavailableSelection() {
    final grant = _metadata?.authorization;
    final state = _session.state;
    if (grant == null ||
        state is! ActiveSession ||
        state.activeRanch == null ||
        grant.permissions.any((p) => p.ranchId == state.activeRanch!.id)) {
      return false;
    }
    _supersededStoredIdentities.add(grant.identity);
    _session.clearRanchSelection();
    return true;
  }

  Future<OfflineAuthorizationMetadata?> _filterGrant(
    OfflineAuthorizationMetadata metadata,
  ) async {
    final grant = metadata.authorization;
    try {
      final stored =
          await withdrawnRanches?.call(grant.identity, grant.id) ?? {};
      return metadata.withoutRanches({
        ...stored,
        ...?_withdrawnGrants[(grant.identity, grant.id)],
      });
    } on Exception {
      return null;
    }
  }

  void observeRestrictedReceipt(
    OfflineIdentity owner,
    String grantId,
    String ranch,
  ) => _observeWithdrawal(owner, grantId, {ranch});

  void _observeWithdrawal(
    OfflineIdentity owner,
    String grantId,
    Set<String> ranches,
  ) {
    final removed = _withdrawnGrants.putIfAbsent((owner, grantId), () => {});
    if (removed.containsAll(ranches)) return;
    removed.addAll(ranches);
    if (owner != identity || _metadata?.authorization.id != grantId) {
      return;
    }
    _metadata = _metadata!.withoutRanches(removed);
    if (_metadata == null) {
      invalidateAuthorization();
      return;
    }
    _supersededStoredIdentities.add(owner);
    if (_dropUnavailableSelection()) return;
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
