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

/// Authoritative withdrawal for the requested identity.
final class OfflineAuthorizationWithdrawn extends OfflineAuthorizationUpdate {
  const OfflineAuthorizationWithdrawn();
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
