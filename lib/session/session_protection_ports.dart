import 'package:flutter/foundation.dart' show Listenable;

typedef OfflineIdentity = ({String accountId, String deviceId});

enum OfflineCapability { consult, capture }

typedef OfflinePermission = ({
  String ranchId,
  String section,
  OfflineCapability capability,
});

typedef LocalStoreAccessContext = ({
  OfflineIdentity identity,
  String authorizationId,
  OfflinePermission permission,
  int generation,
  int lockGeneration,
});

typedef LocalStoreAccessDecision = ({
  LocalStoreAccessContext context,
  Duration remaining,
});

/// A projection of the existing session policy, evaluated on every read.
abstract interface class LocalStoreAccessSource {
  Listenable get localStoreAccessChanges;
  LocalStoreAccessDecision? get localStoreAccess;
  bool allowsStorage(
    LocalStoreAccessContext context,
    OfflinePermission permission,
  );
}

/// [continuityId] identifies a single trusted counter timeline. An adapter
/// must report no reading when it cannot establish that timeline.
final class MonotonicReading {
  const MonotonicReading(this.elapsed, this.continuityId);

  final Duration elapsed;
  final String continuityId;

  Duration? since(MonotonicReading earlier) {
    if (continuityId.isEmpty ||
        continuityId != earlier.continuityId ||
        earlier.elapsed.isNegative ||
        elapsed < earlier.elapsed) {
      return null;
    }
    return elapsed - earlier.elapsed;
  }
}

abstract interface class MonotonicClock {
  MonotonicReading? read();
}

enum LocalUnlockResult { unlocked, failed, cancelled, unavailable }

abstract interface class LocalUnlockProvider {
  bool get isAvailable;
  Future<LocalUnlockResult> unlock();
}

/// Android can pause the Flutter activity while the system verifies credentials.
abstract interface class SystemActivityUnlockProvider
    implements LocalUnlockProvider {}

/// The integration supplies an authorization already verified as coming
/// from the server. The app may only use its original validity window.
final class OfflineAuthorization {
  OfflineAuthorization({
    required this.id,
    required this.identity,
    required this.serverReferenceAt,
    required this.expiresAt,
    required Set<OfflinePermission> permissions,
    this.revoked = false,
  }) : permissions = Set.unmodifiable(permissions);

  final String id;
  final OfflineIdentity identity;
  final DateTime serverReferenceAt;
  final DateTime expiresAt;
  final Set<OfflinePermission> permissions;
  final bool revoked;
}

final class OfflineAuthorizationMetadata {
  const OfflineAuthorizationMetadata({
    required this.authorization,
    required this.referenceReading,
  });

  final OfflineAuthorization authorization;

  /// Verified counter reading tied to the server time reference.
  final MonotonicReading referenceReading;

  OfflineAuthorizationMetadata? withoutRanches(Set<String> removed) {
    if (removed.isEmpty) return this;
    final original = authorization;
    final remaining = original.permissions
        .where((p) => !removed.contains(p.ranchId))
        .toSet();
    if (removed.contains('') || remaining.isEmpty) return null;
    return OfflineAuthorizationMetadata(
      referenceReading: referenceReading,
      authorization: OfflineAuthorization(
        id: original.id,
        identity: original.identity,
        serverReferenceAt: original.serverReferenceAt,
        expiresAt: original.expiresAt,
        revoked: original.revoked,
        permissions: remaining,
      ),
    );
  }
}

abstract interface class OfflineAuthorizationProvider {
  Future<OfflineAuthorizationUpdate> requestAuthorization(
    OfflineIdentity identity,
  );
}

sealed class OfflineAuthorizationUpdate {
  const OfflineAuthorizationUpdate();
}

/// Supplied only after the provider has verified the authorization.
final class OfflineAuthorizationVerified extends OfflineAuthorizationUpdate {
  const OfflineAuthorizationVerified(this.metadata);

  final OfflineAuthorizationMetadata metadata;
}

/// Providers can withdraw specific ranches or the entire grant.
final class OfflineAuthorizationWithdrawn extends OfflineAuthorizationUpdate {
  const OfflineAuthorizationWithdrawn({this.ranches});

  final Set<String>? ranches;
}

/// No authoritative change, for example a transport failure.
final class OfflineAuthorizationUnavailable extends OfflineAuthorizationUpdate {
  const OfflineAuthorizationUnavailable();
}

/// Durable invalidation and write ordering require the API-028 revision
/// contract. Session updates do not write to this store until that exists.
abstract interface class ProtectedSessionMetadataStore {
  Future<OfflineAuthorizationMetadata?> readAuthorization(
    OfflineIdentity identity,
  );
  Future<void> saveAuthorization(OfflineAuthorizationMetadata metadata);
}

enum RecentAuthenticationResult { recent, required, unavailable }

/// A separate server-backed check. A local unlock cannot grant this result.
abstract interface class RecentAuthenticationProvider {
  Future<RecentAuthenticationResult> check({
    required String accountId,
    required String action,
  });
}
