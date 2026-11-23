import 'session_protection_ports.dart';

enum OfflineAccessStatus { valid, expired, unverifiable }

final class OfflineAccessDecision {
  const OfflineAccessDecision._(this.status, [this.remaining]);

  final OfflineAccessStatus status;
  final Duration? remaining;
}

final class OfflineAccessPolicy {
  const OfflineAccessPolicy(this.clock);

  static const maximumValidity = Duration(days: 7);
  final MonotonicClock clock;

  OfflineAccessDecision evaluate({
    required OfflineAuthorizationMetadata? metadata,
    required OfflineIdentity identity,
    required OfflinePermission permission,
  }) {
    const unverifiable = OfflineAccessDecision._(
      OfflineAccessStatus.unverifiable,
    );
    if (metadata == null) return unverifiable;

    final authorization = metadata.authorization;
    if (authorization.revoked ||
        authorization.id.isEmpty ||
        identity.accountId.isEmpty ||
        identity.deviceId.isEmpty ||
        authorization.identity != identity ||
        !authorization.permissions.contains(permission)) {
      return unverifiable;
    }

    final validity = authorization.expiresAt.difference(
      authorization.serverReferenceAt,
    );
    final elapsed = clock.read()?.since(metadata.referenceReading);
    if (validity <= Duration.zero ||
        validity > maximumValidity ||
        elapsed == null) {
      return unverifiable;
    }
    if (elapsed >= validity) {
      return const OfflineAccessDecision._(OfflineAccessStatus.expired);
    }
    return OfflineAccessDecision._(
      OfflineAccessStatus.valid,
      validity - elapsed,
    );
  }
}
