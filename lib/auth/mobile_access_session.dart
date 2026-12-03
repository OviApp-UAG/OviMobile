import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart' show setEquals;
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

enum OperationalProfileStatus { current, updated, denied, unavailable }

/// Conecta el acceso móvil con las sesiones revocables de OviAPI.
/// El token de acceso vive en memoria. El refresh y el último contexto
/// confirmado se guardan juntos en el almacén seguro del dispositivo.
final class MobileAccessSession
    implements
        AccessService,
        RegistrationNoticeProvider,
        SessionCredentialPort {
  MobileAccessSession({
    required this._config,
    required http.Client httpClient,
    required this._session,
    MobileSessionStorage? storage,
    SessionExitStore? exitStore,
    this.noticeVersion = const String.fromEnvironment(
      'OVI_PRIVACY_NOTICE_VERSION',
    ),
    this.noticeText = const String.fromEnvironment('OVI_PRIVACY_NOTICE_TEXT'),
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
  @override
  final String noticeVersion;
  @override
  final String noticeText;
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
      await _profileWrite;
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
    String? acceptedNoticeVersion,
  }) async {
    if (acceptedNoticeVersion != noticeVersion ||
        noticeText.trim().isEmpty ||
        noticeVersion.trim().isEmpty ||
        noticeVersion.length > 32) {
      return AccessResult.unavailable;
    }
    // El registro no emite sesión y no admite reintentos automáticos.
    final reply = await _api().post(
      'auth/register/',
      body: {
        'nombre': name,
        'telefono': phone,
        'email': email,
        'password': password,
        'privacy_notice_version': acceptedNoticeVersion,
        'privacy_accepted': true,
      },
    );
    if (reply case ApiSuccess(statusCode: 201, data: {'id': final String id})
        when _uuid.hasMatch(id)) {
      return AccessResult.registered;
    }
    if (reply is ApiNormalizedError && reply.statusCode == 400) {
      return AccessResult.registrationRejected;
    }
    if (reply is ApiNormalizedError &&
        (reply.statusCode == 429 || reply.statusCode == 503)) {
      return AccessResult.unavailable;
    }
    return AccessResult.registrationUnknown;
  }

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
          : _readProfile(
              profileReply,
              renewed,
              device,
            )?.withPreferredRanch(previous.profile.activeRanch);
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
    await _profileWrite;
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

  Future<void>? _profileWrite;
  Future<bool>? _membershipRefresh;

  String _pendingMembershipKey(String accountId) =>
      'membership:${_config.baseUri}:$accountId';

  Future<void> rememberMembership(String accountId, String ranchId) =>
      _storage.write(_pendingMembershipKey(accountId), ranchId);

  Future<String?> pendingMembership(String accountId) async {
    final current = _session.state;
    if (current is! ActiveSession || current.account.id != accountId) {
      return null;
    }
    return _storage.read(_pendingMembershipKey(accountId));
  }

  /// Guarda la selección en el mismo contexto protegido que su credencial.
  /// La autorización offline del rancho sigue evaluándose por separado.
  Future<bool> selectRanch(ActiveSession expected, String ranchId) async {
    try {
      while (_profileWrite != null) {
        await _profileWrite;
      }
      final current = _saved;
      if (!_isCurrent(expected) ||
          _membershipRefresh != null ||
          current == null ||
          current.profile.account.id != expected.account.id ||
          expected.account.needsContactVerification ||
          !expected.memberships.any((link) => link.ranch.id == ranchId)) {
        return false;
      }
      final profile = current.profile.withPreferredRanch(ranchId);
      if (profile.activeRanch != ranchId) return false;
      var selected = false;
      await _saveWithProfileLock(
        _SavedSession(current.refreshToken, profile),
        onSaved: () =>
            selected = _isCurrent(expected) && _session.selectRanch(ranchId),
      );
      return selected;
    } on Exception {
      return false;
    }
  }

  /// Selecciona el vínculo confirmado por el servidor y conserva sus permisos
  /// en el mismo registro seguro que la credencial de esta cuenta.
  Future<bool> refreshMembership(String accountId, String ranchId) async {
    if (_membershipRefresh != null) return false;
    final updating = _refreshMembership(accountId, ranchId);
    _membershipRefresh = updating;
    try {
      return await updating;
    } finally {
      _membershipRefresh = null;
    }
  }

  Future<bool> _refreshMembership(String accountId, String ranchId) async {
    final initial = _session.state;
    if (initial is! ActiveSession || initial.account.id != accountId) {
      return false;
    }
    try {
      if (!_uuid.hasMatch(ranchId)) return false;
      await rememberMembership(accountId, ranchId);
      final token = await accessToken();
      final credentials = _credentials;
      if (token == null || credentials == null) return false;
      final profile = await _loadProfile(credentials, await deviceId());
      if (profile == null) return false;
      await _refreshing;
      while (_profileWrite != null) {
        await _profileWrite;
      }
      final current = _saved;
      if (current == null ||
          current.profile.account.id != accountId ||
          _ending != null ||
          !identical(initial, _session.state)) {
        return false;
      }
      if (profile.institutionalOnly) {
        await _clearLocal();
        return false;
      }
      final hasRanch =
          !profile.account.needsContactVerification &&
          profile.memberships.any((link) => link.ranch.id == ranchId);
      if (!hasRanch &&
          initial.memberships.isEmpty &&
          profile.memberships.isEmpty) {
        await _storage.delete(_pendingMembershipKey(accountId));
        return false;
      }
      final selected = _Profile(
        profile.account,
        profile.deviceId,
        profile.memberships,
        hasRanch ? ranchId : profile.activeRanch,
        false,
      );
      await _saveWithProfileLock(_SavedSession(current.refreshToken, selected));
      if (_ending != null || !identical(initial, _session.state)) return false;
      await _storage.delete(_pendingMembershipKey(accountId));
      if (_ending != null || !identical(initial, _session.state)) return false;
      _establish(selected);
      return hasRanch;
    } on Exception {
      return false;
    }
  }

  Future<String?> _refresh(_SavedSession current) async {
    try {
      final reply = await _renew(current.refreshToken);
      final renewed = _Credentials.fromReply(reply);
      if (renewed != null && renewed.accountId == current.profile.account.id) {
        try {
          while (_profileWrite != null) {
            await _profileWrite;
          }
          final latest = _saved;
          if (latest == null ||
              latest.refreshToken != current.refreshToken ||
              latest.profile.account.id != renewed.accountId) {
            await _revoke(renewed.refreshToken);
            return null;
          }
          await _saveWithProfileLock(
            _SavedSession(renewed.refreshToken, latest.profile),
          );
        } on Exception {
          await _revoke(renewed.refreshToken);
          await _clearLocal();
          rethrow;
        }
        _credentials = renewed;
        return _ending == null ? renewed.accessToken : null;
      }
      if (renewed != null) await _revoke(renewed.refreshToken);
      if (renewed != null || _isAuthenticationDenied(reply)) {
        while (_profileWrite != null) {
          await _profileWrite;
        }
        if (_saved?.refreshToken == current.refreshToken) await _clearLocal();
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
    await _profileWrite;
    final active = _session.state;
    if (active is ActiveSession && active.account.id == accountId) return null;
    final raw = await _storage.read(_sessionKey);
    final stored = raw == null ? null : _SavedSession.read(raw);
    if (stored?.profile.account.id != accountId) return null;
    await _storage.delete(_pendingMembershipKey(accountId));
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
    final clearing = _storage.delete(_sessionKey);
    _profileWrite = clearing;
    _session.clear();
    try {
      await clearing;
    } finally {
      if (identical(_profileWrite, clearing)) _profileWrite = null;
    }
  }

  Future<void> _save(_SavedSession value) async {
    await _storage.write(_sessionKey, value.encode());
    _saved = value;
  }

  Future<void> _saveWithProfileLock(
    _SavedSession value, {
    void Function()? onSaved,
  }) async {
    final write = _save(value).then((_) => onSaved?.call());
    _profileWrite = write;
    try {
      await write;
    } finally {
      if (identical(_profileWrite, write)) _profileWrite = null;
    }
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

  static bool _isAuthenticationDenied(ApiResult result) => switch (result) {
    ApiNormalizedError(:final statusCode) ||
    ApiOutOfContract(
      :final statusCode,
    ) => statusCode == 401 || statusCode == 403,
    _ => false,
  };

  void _establish(_Profile profile) => _session.establish(
    account: profile.account,
    memberships: profile.account.needsContactVerification
        ? const []
        : profile.memberships,
    activeRanchId: profile.activeRanch,
  );

  bool _isCurrent(ActiveSession expected) =>
      _ending == null && identical(_session.state, expected);

  Future<({ApiClient api, String device})?> _verifiedClient(
    ActiveSession expected,
  ) async {
    if (!_isCurrent(expected)) return null;
    final token = await accessToken();
    final device = await deviceId();
    if (token == null ||
        _credentials?.accountId != expected.account.id ||
        !_isCurrent(expected)) {
      return null;
    }
    return (api: _api(token), device: device);
  }

  /// Revalida los vínculos en el servidor al recuperar conexión.
  /// Una respuesta de transporte conserva la sesión protegida del teléfono.
  Future<OperationalProfileStatus> revalidateOperationalProfile(
    ActiveSession expected,
  ) async {
    try {
      final client = await _verifiedClient(expected);
      if (client == null) {
        return _session.state is NoSession
            ? OperationalProfileStatus.denied
            : OperationalProfileStatus.unavailable;
      }
      final response = await client.api.get('auth/me/');
      await _refreshing;
      while (_profileWrite != null) {
        await _profileWrite;
      }
      if (!_isCurrent(expected)) return OperationalProfileStatus.unavailable;

      if (_isAuthenticationDenied(response)) {
        await _clearLocal();
        return OperationalProfileStatus.denied;
      }
      final profile = response is ApiSuccess
          ? _Profile.read(response.data)
          : null;
      if (profile == null) {
        return OperationalProfileStatus.unavailable;
      }
      if (profile.account.id != expected.account.id ||
          profile.deviceId != client.device ||
          profile.institutionalOnly) {
        await _clearLocal();
        return OperationalProfileStatus.denied;
      }
      if (profile.account.contactVerificationRequired == null) {
        return OperationalProfileStatus.unavailable;
      }
      final saved = _saved;
      if (saved == null || saved.profile.account.id != expected.account.id) {
        return OperationalProfileStatus.unavailable;
      }
      final account = profile.account;
      if (account.name == expected.account.name &&
          account.phoneVerified == expected.account.phoneVerified &&
          account.emailVerified == expected.account.emailVerified &&
          account.contactVerificationRequired ==
              expected.account.contactVerificationRequired &&
          _sameMemberships(expected.memberships, profile.memberships)) {
        return OperationalProfileStatus.current;
      }
      if (_membershipRefresh != null) {
        return OperationalProfileStatus.unavailable;
      }
      final updated = profile.withPreferredRanch(expected.activeRanch?.id);
      var applied = false;
      try {
        await _saveWithProfileLock(
          _SavedSession(saved.refreshToken, updated),
          onSaved: () {
            if (!_isCurrent(expected)) return;
            _establish(updated);
            applied = true;
          },
        );
      } on Exception {
        if (_isCurrent(expected)) await _clearLocal();
        return OperationalProfileStatus.denied;
      }
      return applied
          ? OperationalProfileStatus.updated
          : OperationalProfileStatus.unavailable;
    } on Exception {
      return OperationalProfileStatus.unavailable;
    }
  }

  static bool _sameMemberships(
    List<RanchMembership> expected,
    List<RanchMembership> actual,
  ) =>
      actual.length == expected.length &&
      expected.every(
        (current) => actual.any(
          (link) =>
              link.isActive &&
              current.isActive &&
              link.ranch.id == current.ranch.id &&
              link.profile == current.profile &&
              setEquals(link.permissions, current.permissions),
        ),
      );

  Future<bool> verifyOnlineProfile(ActiveSession expected) async {
    try {
      final client = await _verifiedClient(expected);
      if (client == null) return false;
      final response = await client.api.get('auth/me/');
      final profile = response is ApiSuccess
          ? _Profile.read(response.data)
          : null;
      if (!_isCurrent(expected) ||
          profile == null ||
          profile.account.id != expected.account.id ||
          profile.deviceId != client.device ||
          profile.institutionalOnly ||
          profile.account.contactVerificationRequired == null ||
          profile.account.needsContactVerification) {
        return false;
      }
      return _sameMemberships(expected.memberships, profile.memberships);
    } on Exception {
      return false;
    }
  }

  Future<bool> reauthenticate(ActiveSession expected, String password) async {
    if (password.isEmpty) return false;
    try {
      final client = await _verifiedClient(expected);
      if (client == null) return false;
      final result = await client.api.post(
        'auth/reauthenticate/',
        body: {'password': password},
      );
      if (result
          case ApiSuccess(
            statusCode: 200,
            data: {'valid_until': final String expiry},
          )
          when _isCurrent(expected)) {
        return DateTime.tryParse(expiry)?.isAfter(DateTime.now()) ?? false;
      }
      return false;
    } on Exception {
      return false;
    }
  }

  Future<PendingContacts?> loadPendingContacts(ActiveSession expected) async {
    try {
      final client = await _verifiedClient(expected);
      if (client == null) return null;
      final response = await client.api.get('auth/me/');
      if (!_isCurrent(expected) ||
          response is! ApiSuccess ||
          response.data is! Map<String, Object?>) {
        return null;
      }
      final data = response.data! as Map<String, Object?>;
      if (data['id'] != expected.account.id ||
          data['device_id'] != client.device) {
        return null;
      }
      final email = switch ((data['email_verified'], data['email'])) {
        (false, final String value) when value.isNotEmpty => value,
        _ => null,
      };
      final phone = switch ((data['phone_verified'], data['telefono'])) {
        (false, final String value) when value.isNotEmpty => value,
        _ => null,
      };
      return PendingContacts(
        email: email,
        phone: phone,
        service: _BoundContactVerification(
          contacts: {
            ContactChannel.email: ?email,
            ContactChannel.phone: ?phone,
          },
          isCurrent: () => _isCurrent(expected),
          client: () async => (await _verifiedClient(expected))?.api,
        ),
      );
    } on Exception {
      return null;
    }
  }

  Future<bool> refreshVerifiedProfile(ActiveSession expected) async {
    try {
      final client = await _verifiedClient(expected);
      if (client == null) return false;
      final response = await client.api.get('auth/me/');
      final profile = response is ApiSuccess
          ? _Profile.read(response.data)
          : null;
      await _refreshing;
      while (_profileWrite != null) {
        await _profileWrite;
      }
      final current = _saved;
      if (!_isCurrent(expected) ||
          profile == null ||
          profile.deviceId != client.device ||
          profile.account.id != expected.account.id ||
          profile.institutionalOnly ||
          current == null ||
          current.profile.account.id != expected.account.id) {
        return false;
      }
      final activeRanch = expected.activeRanch?.id;
      final updated = _Profile(
        profile.account,
        profile.deviceId,
        profile.memberships,
        profile.memberships.any((link) => link.ranch.id == activeRanch)
            ? activeRanch
            : profile.activeRanch,
        false,
      );
      await _saveWithProfileLock(_SavedSession(current.refreshToken, updated));
      if (!_isCurrent(expected)) return false;
      _establish(updated);
      return true;
    } on Exception {
      return false;
    }
  }
}

final class _BoundContactVerification implements ContactVerificationService {
  _BoundContactVerification({
    required this.contacts,
    required this.isCurrent,
    required this.client,
  });

  final Map<ContactChannel, String> contacts;
  final bool Function() isCurrent;
  final Future<ApiClient?> Function() client;
  final _challenges = <ContactChannel, String>{};

  @override
  Future<VerificationSendResult> sendCode(
    ContactChannel channel,
    String contact,
  ) async {
    if (contacts[channel] != contact) return VerificationSendResult.unavailable;
    final api = await client();
    if (api == null) return VerificationSendResult.unavailable;
    final (route, field) = switch (channel) {
      ContactChannel.email => ('email-verifications', 'email'),
      ContactChannel.phone => ('phone-verifications', 'telefono'),
    };
    final result = await api.post('auth/$route/', body: {field: contact});
    if (result
        case ApiSuccess(
          statusCode: 202,
          data: {'challenge_id': final String challenge, 'status': 'PENDING'},
        )
        when isCurrent() && _uuid.hasMatch(challenge)) {
      _challenges[channel] = challenge;
      return VerificationSendResult.sent;
    }
    return VerificationSendResult.unavailable;
  }

  @override
  Future<VerificationResult> verifyCode(
    ContactChannel channel,
    String contact,
    String code,
  ) async {
    final challenge = _challenges[channel];
    if (contacts[channel] != contact || challenge == null) {
      return VerificationResult.unavailable;
    }
    final api = await client();
    if (api == null) return VerificationResult.unavailable;
    final result = await api.post(
      'auth/verifications/$challenge/confirm/',
      body: {'code': code},
    );
    if (!isCurrent()) return VerificationResult.unavailable;
    if (result
        case ApiSuccess(
          statusCode: 200,
          data: {
            'challenge_id': final String id,
            'status': 'VERIFIED',
            'channel': final String verifiedChannel,
          },
        )
        when id == challenge && verifiedChannel == channel.name.toUpperCase()) {
      _challenges.remove(channel);
      return VerificationResult.verified;
    }
    return result is ApiNormalizedError && result.statusCode == 400
        ? VerificationResult.invalidCode
        : VerificationResult.unavailable;
  }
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

  _Profile withPreferredRanch(String? ranchId) =>
      ranchId != null &&
          ranchId != activeRanch &&
          !account.needsContactVerification &&
          memberships.any((link) => link.ranch.id == ranchId)
      ? _Profile(account, deviceId, memberships, ranchId, institutionalOnly)
      : this;

  Map<String, Object?> toJson() => {
    'id': account.id,
    'nombre': account.name,
    'phone_verified': account.phoneVerified,
    'email_verified': account.emailVerified,
    'contact_verification_required': account.contactVerificationRequired,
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
    if (value is! Map<String, Object?>) return null;
    for (final key in [
      'phone_verified',
      'email_verified',
      'contact_verification_required',
    ]) {
      if (value[key] != null && value[key] is! bool) return null;
    }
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
        Account(
          id: id,
          name: name,
          phoneVerified: value['phone_verified'] as bool?,
          emailVerified: value['email_verified'] as bool?,
          contactVerificationRequired:
              value['contact_verification_required'] as bool?,
        ),
        device,
        memberships,
        preferred ?? (memberships.isEmpty ? null : memberships.first.ranch.id),
        links.isNotEmpty && memberships.isEmpty,
      );
    }
    return null;
  }
}
