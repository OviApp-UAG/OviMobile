import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../api/api_client.dart';
import '../api/api_result.dart';
import '../api/operation_id.dart';
import '../config/api_config.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../session_exit/device_session_exit_store.dart';
import '../session_exit/session_exit_ports.dart';
import '../session_exit/session_exit_records.dart';
import 'auth_services.dart';

const _secureSessionOptions = AndroidOptions(
  resetOnError: false,
  storageNamespace: 'ovimobile_auth_session',
);

abstract interface class MobileSessionStorage {
  Future<String?> read(String entry);
  Future<void> write(String entry, String value);
  Future<void> delete(String entry);
}

/// Conecta el acceso móvil con las sesiones revocables de OviAPI.
/// El token de acceso vive en memoria. El refresh y el último contexto
/// confirmado se guardan juntos en el almacén seguro del dispositivo.
final class MobileAccessSession
    implements AccessService, SessionCredentialPort {
  MobileAccessSession({
    required this._config,
    required http.Client httpClient,
    required this._session,
    MobileSessionStorage? storage,
    SessionExitStore? exitStore,
  }) : _http = httpClient,
       _exitStore = exitStore ?? const SecureSessionExitStore(),
       _storage =
           storage ??
           const _SecureSessionStorage(
             FlutterSecureStorage(aOptions: _secureSessionOptions),
           );

  static const _deviceKey = 'device-id';
  final ApiConfigured _config;
  final http.Client _http;
  final SessionController _session;
  final MobileSessionStorage _storage;
  final SessionExitStore _exitStore;
  Future<String>? _deviceId;
  Future<void>? _restoring;
  Future<String?>? _refreshing;
  Future<String?>? _ending;
  Future<AccessResult>? _signingIn;
  _SavedSession? _saved;
  _Credentials? _credentials;

  String get _sessionKey => 'session:${_config.baseUri}';

  Future<String> deviceId() async {
    try {
      return await (_deviceId ??= _loadDeviceId());
    } on Exception {
      _deviceId = null;
      rethrow;
    }
  }

  Future<String> _loadDeviceId() async {
    final stored = await _storage.read(_deviceKey);
    if (stored != null) {
      if (!_uuid.hasMatch(stored)) {
        throw const FormatException('Identidad de dispositivo incorrecta.');
      }
      return stored;
    }
    final device = newOperationId();
    await _storage.write(_deviceKey, device);
    return device;
  }

  ApiClient _api([String? token]) => ApiClient(
    config: _config,
    httpClient: _http,
    accessTokenProvider: () => token,
  );

  @override
  Future<AccessResult> signIn({
    required String identifier,
    required String password,
  }) async {
    if (_signingIn != null || _ending != null) return AccessResult.unavailable;
    final attempt = _signIn(identifier, password);
    _signingIn = attempt;
    try {
      return await attempt;
    } finally {
      _signingIn = null;
    }
  }

  Future<AccessResult> _signIn(String identifier, String password) async {
    _Credentials? issued;
    try {
      await _restoring;
      if (_session.state is ActiveSession) return AccessResult.authenticated;
      final device = await deviceId();
      final reply = await _api().post(
        'auth/login/',
        body: {
          'identifier': identifier,
          'password': password,
          'client_type': 'MOBILE',
          'device_id': device,
        },
      );
      if (reply is ApiNormalizedError && reply.statusCode == 401) {
        return AccessResult.invalidCredentials;
      }
      if (reply is ApiSuccess && reply.statusCode == 202) {
        return AccessResult.additionalAuthentication;
      }
      issued = _Credentials.fromReply(reply);
      if (issued == null) return AccessResult.unavailable;
      final account = await _loadProfile(issued, device);
      if (account == null) return AccessResult.unavailable;
      if (account.institutionalOnly) return AccessResult.institutionalAccount;
      final prior = _saved;
      if (prior != null && prior.refreshToken != issued.refreshToken) {
        await _revoke(prior.refreshToken);
      }
      await _save(_SavedSession(issued.refreshToken, account));
      await _exitStore.delete(
        SessionExitRecords.removalEntry(account.account.id),
      );
      _credentials = issued;
      issued = null;
      _establish(account);
      return AccessResult.authenticated;
    } on Exception {
      return AccessResult.unavailable;
    } finally {
      if (issued != null) await _revoke(issued.refreshToken);
    }
  }

  @override
  Future<AccessResult> register({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async => AccessResult.unavailable;

  /// Se invoca una vez al entrar a la aplicación. El almacenamiento cifrado
  /// de un rancho sigue protegido por su propia concesión offline verificada.
  Future<void> restore() => _restoring ??= _restore();

  Future<void> _restore() async {
    try {
      final raw = await _storage.read(_sessionKey);
      if (raw == null) return;
      final previous = _SavedSession.read(raw);
      final device = await deviceId();
      if (previous == null ||
          previous.profile.deviceId != device ||
          previous.profile.institutionalOnly) {
        await _storage.delete(_sessionKey);
        return;
      }
      final removal = SessionExitRecords.removalEntry(
        previous.profile.account.id,
      );
      if ((await _exitStore.readAll()).containsKey(removal)) {
        // MOB-022 ya inició el cierre. El controlador de salida puede retirar
        // la credencial y revocarla; restaurar aquí reabriría la cuenta.
        _saved = previous;
        return;
      }
      final reply = await _renew(previous.refreshToken);
      if (reply is ApiTransportError) {
        _saved = previous;
        _establish(previous.profile);
        return;
      }
      final renewed = _Credentials.fromReply(reply);
      if (renewed == null || renewed.accountId != previous.profile.account.id) {
        if (renewed != null) await _revoke(renewed.refreshToken);
        if (reply is ApiNormalizedError && reply.statusCode >= 500) return;
        await _storage.delete(_sessionKey);
        return;
      }
      final profileReply = await _api(renewed.accessToken).get('auth/me/');
      final profile = profileReply is ApiTransportError
          ? previous.profile
          : _readProfile(profileReply, renewed, device);
      if (profile == null || profile.institutionalOnly) {
        await _storage.delete(_sessionKey);
        await _revoke(renewed.refreshToken);
        return;
      }
      await _save(_SavedSession(renewed.refreshToken, profile));
      _credentials = renewed;
      _establish(profile);
    } on Exception {
      _credentials = null;
      _saved = null;
    }
  }

  Future<String?> accessToken() async {
    if (_ending != null) return null;
    final active = _session.state;
    final saved = _saved;
    if (active is! ActiveSession ||
        active.account.id != saved?.profile.account.id) {
      return null;
    }
    final credentials = _credentials;
    if (credentials != null &&
        DateTime.now().isBefore(
          credentials.expiresAt.subtract(const Duration(seconds: 20)),
        )) {
      return credentials.accessToken;
    }
    if (saved == null) return null;
    return _refreshing ??= _refresh(saved)
        .whenComplete(() => _refreshing = null);
  }

  Future<String?> _refresh(_SavedSession current) async {
    try {
      final reply = await _renew(current.refreshToken);
      final renewed = _Credentials.fromReply(reply);
      if (renewed != null && renewed.accountId == current.profile.account.id) {
        try {
          await _save(_SavedSession(renewed.refreshToken, current.profile));
        } on Exception {
          await _revoke(renewed.refreshToken);
          await _clearLocal();
          rethrow;
        }
        _credentials = renewed;
        return _ending == null ? renewed.accessToken : null;
      }
      if (renewed != null) await _revoke(renewed.refreshToken);
      if (renewed != null ||
          (reply is ApiNormalizedError &&
              (reply.statusCode == 401 || reply.statusCode == 403))) {
        await _clearLocal();
      }
    } on Exception {
      return null;
    }
    return null;
  }

  @override
  Future<String?> surrender(String accountId) async {
    while (_ending != null) {
      final earlier = _ending;
      try {
        await earlier;
      } on Exception {
        // Cada intento vuelve a leer la credencial que sigue almacenada.
      }
    }
    final operation = _retire(accountId);
    _ending = operation;
    try {
      return await operation;
    } finally {
      _ending = null;
    }
  }

  Future<String?> _retire(String accountId) async {
    await _signingIn;
    await _restoring;
    await _refreshing;
    final active = _session.state;
    if (active is ActiveSession && active.account.id == accountId) return null;
    final raw = await _storage.read(_sessionKey);
    final stored = raw == null ? null : _SavedSession.read(raw);
    if (stored?.profile.account.id != accountId) return null;
    await _storage.delete(_sessionKey);
    if (_saved?.profile.account.id == accountId) {
      _credentials = null;
      _saved = null;
    }
    return stored?.refreshToken;
  }

  Future<void> _clearLocal() async {
    _credentials = null;
    _saved = null;
    _session.clear();
    await _storage.delete(_sessionKey);
  }

  Future<void> _save(_SavedSession value) async {
    await _storage.write(_sessionKey, value.encode());
    _saved = value;
  }

  Future<ApiResult> _renew(String token) =>
      _api().post('auth/refresh/', body: {'refresh_token': token});

  Future<void> _revoke(String token) async {
    await _api().post('auth/logout/', body: {'refresh_token': token});
  }

  Future<_Profile?> _loadProfile(
    _Credentials credentials,
    String device,
  ) async => _readProfile(
    await _api(credentials.accessToken).get('auth/me/'),
    credentials,
    device,
  );

  static _Profile? _readProfile(
    ApiResult reply,
    _Credentials credentials,
    String device,
  ) {
    final profile = reply is ApiSuccess ? _Profile.read(reply.data) : null;
    return profile?.account.id == credentials.accountId &&
            profile?.deviceId == device
        ? profile
        : null;
  }

  void _establish(_Profile profile) => _session.establish(
    account: profile.account,
    memberships: profile.memberships,
    activeRanchId: profile.activeRanch,
  );
}

final class _SecureSessionStorage implements MobileSessionStorage {
  const _SecureSessionStorage(this._secure);
  final FlutterSecureStorage _secure;

  @override
  Future<String?> read(String entry) => _secure.read(key: entry);
  @override
  Future<void> write(String entry, String value) =>
      _secure.write(key: entry, value: value);
  @override
  Future<void> delete(String entry) => _secure.delete(key: entry);
}

final _uuid = RegExp(
  r'^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$',
);

final class _Credentials {
  const _Credentials(
    this.accessToken,
    this.refreshToken,
    this.accountId,
    this.expiresAt,
  );
  final String accessToken;
  final String refreshToken;
  final String accountId;
  final DateTime expiresAt;

  static _Credentials? fromReply(ApiResult reply) {
    if (reply
        case ApiSuccess(
          statusCode: 200,
          data: {
            'access_token': final String access,
            'refresh_token': final String refresh,
            'expires_in': final int seconds,
            'token_type': 'Bearer',
            'user': {'id': final String id},
          },
        )
        when access.isNotEmpty &&
            refresh.isNotEmpty &&
            seconds > 0 &&
            _uuid.hasMatch(id)) {
      return _Credentials(
        access,
        refresh,
        id,
        DateTime.now().add(Duration(seconds: seconds)),
      );
    }
    return null;
  }
}

final class _SavedSession {
  const _SavedSession(this.refreshToken, this.profile);
  final String refreshToken;
  final _Profile profile;

  String encode() =>
      jsonEncode({'refresh_token': refreshToken, 'profile': profile.toJson()});

  static _SavedSession? read(String raw) {
    if (jsonDecode(raw)
        case {
          'refresh_token': final String token,
          'profile': final Object profile,
        }
        when token.isNotEmpty) {
      final decoded = _Profile.read(profile);
      if (decoded != null) return _SavedSession(token, decoded);
    }
    return null;
  }
}

/// Compatibilidad con los nombres usados por las pantallas anteriores a la
/// implementación del catálogo de permisos de OviAPI.
const _permissionAliases = {
  'animal.read': 'animals.view',
  'animal.capture': 'animals.create',
  'animal.edit_direct': 'animals.edit',
  'birth.capture': 'reproduction.capture',
  'measurement.capture': 'weights.capture',
  'isolation.capture': 'isolation.manage',
};

final class _Profile {
  const _Profile(
    this.account,
    this.deviceId,
    this.memberships,
    this.activeRanch,
    this.institutionalOnly,
  );
  final Account account;
  final String deviceId;
  final List<RanchMembership> memberships;
  final String? activeRanch;
  final bool institutionalOnly;

  Map<String, Object?> toJson() => {
    'id': account.id,
    'nombre': account.name,
    'device_id': deviceId,
    'memberships': [
      for (final link in memberships)
        {
          'scope_type': 'RANCH',
          'scope_id': link.ranch.id,
          'scope_name': link.ranch.name,
          'profile': link.profile,
          'permissions': link.permissions.toList(),
          'principal': link.ranch.id == activeRanch,
        },
    ],
  };

  static _Profile? read(Object? value) {
    if (value
        case {
          'id': final String id,
          'nombre': final String name,
          'device_id': final String device,
          'memberships': final List<Object?> links,
        }
        when _uuid.hasMatch(id) &&
            _uuid.hasMatch(device) &&
            name.trim().isNotEmpty) {
      final memberships = <RanchMembership>[];
      String? preferred;
      for (final link in links) {
        if (link case {'scope_type': 'ASSOCIATION'}) continue;
        if (link
            case {
              'scope_type': 'RANCH',
              'scope_id': final String ranch,
              'scope_name': final String ranchName,
              'profile': final String profile,
              'permissions': final List<Object?> permissions,
              'principal': final bool principal,
            }
            when _uuid.hasMatch(ranch) &&
                ranchName.trim().isNotEmpty &&
                permissions.every((value) => value is String)) {
          if (principal) preferred ??= ranch;
          final grants = permissions.cast<String>();
          memberships.add(
            RanchMembership(
              ranch: Ranch(id: ranch, name: ranchName),
              profile: switch (profile) {
                'PRIVATE_VET' => 'PRIVATE_VETERINARIAN',
                'ASSOCIATION_VET' => 'ASSOCIATION_VETERINARIAN',
                _ => profile,
              },
              permissions: {
                ...grants,
                for (final grant in grants) ?_permissionAliases[grant],
              },
              status: MembershipStatus.active,
            ),
          );
        } else {
          return null;
        }
      }
      return _Profile(
        Account(id: id, name: name),
        device,
        memberships,
        preferred ?? (memberships.isEmpty ? null : memberships.first.ranch.id),
        links.isNotEmpty && memberships.isEmpty,
      );
    }
    return null;
  }
}
