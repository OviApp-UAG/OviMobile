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
  });

  final String deviceId;
  final MonotonicClock clock;
  final Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity)
  readAuthorization;
  final bool Function(RanchMembership, OfflinePermission) membershipAllows;
  final LocalUnlockProvider? unlockProvider;
}

final class SessionNavigationCoordinator extends ChangeNotifier {
  SessionNavigationCoordinator(this._session, this._dependencies)
    : policy = OfflineAccessPolicy(
        _dependencies?.clock ?? const _UnavailableClock(),
      ),
      protection = SessionProtectionController(
        clock: _dependencies?.clock ?? const _UnavailableClock(),
        unlockProvider: _dependencies?.unlockProvider,
      ) {
    _session.addListener(_sessionChanged);
    _sessionChanged();
  }

  final SessionController _session;
  final SessionNavigationDependencies? _dependencies;
  final OfflineAccessPolicy policy;
  final SessionProtectionController protection;
  OfflineAuthorizationMetadata? _metadata;
  int _generation = 0;
  bool _disposed = false;

  int get generation => _generation;
  bool get hasSession => _session.state is ActiveSession;
  OfflineAuthorizationMetadata? get metadata => _metadata;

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
  }) {
    if (_disposed ||
        generation != _generation ||
        lockGeneration != protection.lockGeneration ||
        protection.isLocked) {
      return false;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return false;
    }
    final session = _session.state;
    final currentIdentity = identity;
    final membership = session is ActiveSession
        ? session.activeMembership
        : null;
    return currentIdentity != null &&
        membership != null &&
        _allows(membership, permission) &&
        policy
                .evaluate(
                  metadata: _metadata,
                  identity: currentIdentity,
                  permission: permission,
                )
                .status ==
            OfflineAccessStatus.valid;
  }

  void _sessionChanged() {
    final generation = ++_generation;
    _metadata = null;
    protection.lock();
    notifyListeners();
    final currentIdentity = identity;
    final read = _dependencies?.readAuthorization;
    if (currentIdentity != null && read != null) {
      unawaited(_load(generation, currentIdentity, read));
    }
  }

  Future<void> _load(
    int generation,
    OfflineIdentity identity,
    Future<OfflineAuthorizationMetadata?> Function(OfflineIdentity) read,
  ) async {
    OfflineAuthorizationMetadata? metadata;
    try {
      metadata = await read(identity);
    } on Exception {
      // A failed protected read leaves authorization unavailable.
    }
    if (_disposed || generation != _generation) return;
    _metadata = metadata;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_sessionChanged);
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
