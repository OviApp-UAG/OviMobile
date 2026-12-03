import '../api/api_client.dart';
import '../api/api_result.dart';
import 'offline_access_policy.dart';
import 'session_protection_ports.dart';

/// Maps only permissions used by the local capture and lookup repositories.
final class ApiOfflineAuthorization implements OfflineAuthorizationProvider {
  ApiOfflineAuthorization(this.api, this.clock, this.ranches, this.isCurrent);
  final ApiClient api;
  final MonotonicClock clock;
  final List<String> Function() ranches;
  final bool Function(OfflineIdentity) isCurrent;

  static const _permissions = {
    'birth.read': ('reproduction', OfflineCapability.consult),
    'birth.capture': ('reproduction', OfflineCapability.capture),
    'birth.attach_evidence': ('birth_evidence', OfflineCapability.capture),
    'animal.read': ('inventory', OfflineCapability.consult),
    'animal.capture': ('inventory', OfflineCapability.capture),
    'measurement.read': ('weights', OfflineCapability.consult),
    'measurement.capture': ('weights', OfflineCapability.capture),
  };

  static bool grantsLocalConsult(String code) =>
      _permissions[code]?.$2 == OfflineCapability.consult;

  @override
  Future<OfflineAuthorizationUpdate> requestAuthorization(
    OfflineIdentity identity,
  ) async {
    const unavailable = OfflineAuthorizationUnavailable();
    final selected = ranches().toSet();
    if (selected.isEmpty || selected.length > 50) return unavailable;
    final client = await api.forDelivery(() => isCurrent(identity));
    final before = clock.read();
    if (client == null || before == null) return unavailable;
    final reply = await client.post(
      'sync/authorization/',
      body: {
        'device_id': identity.deviceId,
        'ranch_ids': selected.toList(),
        'sections': ['BIRTHS', 'INVENTORY', 'IDENTIFICATION'],
      },
    );
    if (!isCurrent(identity) || clock.read()?.since(before) == null) {
      return unavailable;
    }
    if (reply is ApiNormalizedError && reply.statusCode == 403) {
      return OfflineAuthorizationWithdrawn(ranches: selected);
    }
    if (reply is! ApiSuccess || reply.statusCode != 201 || reply.data is! Map) {
      return unavailable;
    }
    final data = reply.data! as Map;
    final id = data['id'];
    final scopes = data['scopes'];
    final permissions = data['effective_permissions'];
    if (data['account_id'] != identity.accountId ||
        data['device_id'] != identity.deviceId ||
        id is! String ||
        id.isEmpty ||
        scopes is! List ||
        permissions is! Map ||
        !scopes.every(selected.contains) ||
        !permissions.keys.every(scopes.contains) ||
        !scopes.every(permissions.containsKey)) {
      return unavailable;
    }
    DateTime? utc(Object? value) => value is String && value.endsWith('Z')
        ? DateTime.tryParse(value)
        : null;
    final reference = utc(data['server_reference_at']);
    final expiry = utc(data['expires_at']);
    if (reference == null ||
        expiry == null ||
        !expiry.isAfter(reference) ||
        expiry.difference(reference) > OfflineAccessPolicy.maximumValidity) {
      return unavailable;
    }
    final effective = <OfflinePermission>{};
    for (final ranch in selected) {
      if (!permissions.containsKey(ranch)) continue;
      final codes = permissions[ranch];
      if (codes is! List || codes.any((element) => element is! String)) {
        return unavailable;
      }
      for (final code in codes) {
        final scoped = _permissions[code];
        if (scoped != null) {
          effective.add((
            ranchId: ranch,
            section: scoped.$1,
            capability: scoped.$2,
          ));
        }
      }
    }
    return OfflineAuthorizationVerified(
      OfflineAuthorizationMetadata(
        authorization: OfflineAuthorization(
          id: id,
          identity: identity,
          serverReferenceAt: reference,
          expiresAt: expiry,
          permissions: effective,
        ),
        referenceReading: before,
      ),
    );
  }
}
