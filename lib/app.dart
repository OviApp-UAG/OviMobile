import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'auth/auth_page.dart';
import 'config/api_config.dart';
import 'navigation/app_shell.dart';
import 'navigation/destinations.dart';
import 'pages/session_locked_page.dart';
import 'session/offline_access_policy.dart';
import 'session/api_offline_authorization.dart';
import 'session/session_controller.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_gate.dart';
import 'session/session_protection_ports.dart';
import 'session_exit/api_session_revoker.dart';
import 'session_exit/session_exit_controller.dart';
import 'session_exit/session_exit_frame.dart';
import 'session_exit/session_exit_ports.dart';
import 'storage/device_storage.dart';
import 'storage/local_store.dart';
import 'storage/local_store_controller.dart';
import 'ui/ovi_theme.dart';

export 'ui/ovi_theme.dart' show buildOviTheme, oviSeedColor;

/// Idioma único de la aplicación: español de México.
const Locale oviLocale = Locale('es', 'MX');

/// Aplicación OviApp.
///
/// Las dependencias se reciben por constructor para poder sustituirlas en
/// pruebas. Sin argumentos, lee la configuración de compilación, crea su
/// propio cliente HTTP y arranca sin sesión.
class OviApp extends StatefulWidget {
  const OviApp({
    super.key,
    this.apiConfig,
    this.httpClient,
    this.sessionController,
    this.requireSignIn = true,
    this.openLocalStore,
    this.sessionNavigation,
    this.sessionExit,
    this.destinations,
    this.accessTokenProvider,
  });

  /// Configuración de la API; por defecto [ApiConfig.fromEnvironment].
  final ApiConfig? apiConfig;

  /// Cliente HTTP; si se proporciona, quien lo crea se encarga de cerrarlo.
  final http.Client? httpClient;

  /// Contexto de sesión; si se proporciona, quien lo crea lo libera.
  final SessionController? sessionController;

  /// Las pruebas del área operativa pueden montarla sin establecer sesión.
  final bool requireSignIn;

  /// Abre el almacenamiento local de una cuenta. Por omisión usa las
  /// implementaciones del teléfono (SQLCipher y almacén seguro del sistema),
  /// que solo se invocan cuando hay una sesión.
  final LocalStoreOpenFn? openLocalStore;

  /// Unset in production until API-028 and the native clock and unlock
  /// adapters are available. Without them only unauthenticated navigation runs.
  final SessionNavigationDependencies? sessionNavigation;

  /// Cierre y cambio de sesión (MOB-022): credenciales por retirar,
  /// revocación en el servidor y módulos con pendientes propios. Sin ellas
  /// el cierre es solo local y usa el almacén seguro del sistema.
  final SessionExitDependencies? sessionExit;

  /// Destinos opcionales del área operativa para pruebas.
  final List<AppDestination>? destinations;
  final AccessTokenProvider? accessTokenProvider;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;
  late final SessionNavigationCoordinator _navigation;
  late final SessionExitController _sessionExit;
  http.Client? _ownedHttpClient;
  int? _navigatorGeneration;
  late ProtectedBackGuard _backGuard;
  ApiClient? _deliveryApi;
  int _deliveryGeneration = 0;
  int? _scheduledDelivery;
  Future<void> _delivery = Future.value();

  LocalStoreOpenFn get _openStore =>
      widget.openLocalStore ?? deviceLocalStoreFactory().open;

  @override
  void initState() {
    super.initState();
    _session = widget.sessionController ?? SessionController();
    _navigation = SessionNavigationCoordinator(
      _session,
      widget.sessionNavigation,
      withdrawnRanches: widget.accessTokenProvider == null ? null : _withdrawn,
      loadGrant: widget.accessTokenProvider == null
          ? null
          : (id) => _metadataOpening(id, (store) => store.loadGrant(id)),
      saveGrant: widget.accessTokenProvider == null
          ? null
          : (grant, current) => _metadataOpening(
              grant.authorization.identity,
              (store) => store.saveGrant(grant, current),
            ),
      withdrawGrant: widget.accessTokenProvider == null
          ? null
          : (id, grant, ranches) => _metadataOpening(
              id,
              (store) => store.withdrawGrant(id, grant, ranches),
            ),
    );
    _localStore = LocalStoreController(
      access: _navigation,
      openStore: _openStore,
      onCaptured: _networkChanged,
    );

    RemoteSessionRevoker? sessionRevoker;
    final config = widget.apiConfig ?? ApiConfig.fromEnvironment();
    if (config is ApiConfigured) {
      final client = widget.httpClient ?? (_ownedHttpClient = http.Client());
      // Sin token: la renovación que se revoca viaja sola (MOB-022).
      sessionRevoker = ApiSessionRevoker(
        ApiClient(config: config, httpClient: client),
      );
      if (widget.accessTokenProvider != null) {
        _deliveryApi = ApiClient(
          config: config,
          httpClient: client,
          accessTokenProvider: widget.accessTokenProvider,
        );
        final clock = widget.sessionNavigation?.clock;
        if (clock != null) {
          _navigation.onlineAuthorization = ApiOfflineAuthorization(
            _deliveryApi!,
            clock,
            () {
              final state = _session.state;
              if (state is! ActiveSession) return [];
              final selected = state.activeRanch;
              return selected == null
                  ? state.memberships
                        .where((link) => link.isActive)
                        .map((link) => link.ranch.id)
                        .toList()
                  : [selected.id];
            },
            (id) => mounted && id == _navigation.identity,
          );
        }
      }
      _connection = ConnectionController(
        client: ApiClient(config: config, httpClient: client),
      );
      // Una sola comprobación al abrir; después, solo a petición.
      _connection.addListener(_networkChanged);
      _session.addListener(_accountChanged);
      unawaited(_connection.check());
    } else {
      _connection = ConnectionController.notConfigured(config);
    }
    _sessionExit = SessionExitController(
      session: _session,
      navigation: _navigation,
      localStore: _localStore,
      connection: _connection,
      defaultRevoker: sessionRevoker,
      dependencies: widget.sessionExit,
    );
  }

  Future<Set<String>> _withdrawn(
    OfflineIdentity identity,
    String grantId,
  ) async {
    return _metadataOpening(
      identity,
      (handle) => handle.withdrawnRanches(identity, grantId),
    );
  }

  Future<T> _metadataOpening<T>(
    OfflineIdentity identity,
    Future<T> Function(LocalStore) work,
  ) async {
    final handle = await _openStore(identity.accountId);
    try {
      return await work(handle);
    } finally {
      await handle.close();
    }
  }

  void _accountChanged() {
    _deliveryGeneration++;
    _networkChanged();
  }

  Future<void> _reconnect() async {
    await _connection.check();
    if (mounted && _connection.status is ConnectionAvailable) {
      await _navigation.refreshAuthorization();
    }
  }

  void _networkChanged() {
    final api = _deliveryApi;
    final identity = _navigation.identity;
    if (api == null ||
        identity == null ||
        _connection.status is! ConnectionAvailable) {
      return;
    }
    final generation = _deliveryGeneration;
    if (_scheduledDelivery == generation) return;
    _scheduledDelivery = generation;
    bool current() =>
        mounted &&
        generation == _deliveryGeneration &&
        _navigation.identity == identity;
    _delivery = _delivery
        .then((_) async {
          if (_scheduledDelivery == generation) _scheduledDelivery = null;
          if (!current()) return;
          final handle = await _openStore(identity.accountId);
          try {
            await handle.deliver(api, identity, current, (grant, ranch) {
              if (current()) {
                _navigation.observeRestrictedReceipt(identity, grant, ranch);
              }
            });
          } finally {
            await handle.close();
          }
        })
        .onError((Object error, StackTrace stack) {
          // Local data remain queued. A new connectivity check can resume delivery.
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: StateError(
                'No se pudo completar la sincronización local.',
              ),
              library: 'OviMobile',
            ),
          );
        });
  }

  @override
  void dispose() {
    _deliveryGeneration++;
    _session.removeListener(_accountChanged);
    _connection.removeListener(_networkChanged);
    _sessionExit.dispose();
    // Antes que la sesión: deja de escucharla y cierra la base abierta.
    _localStore.dispose();
    _navigation.dispose();
    if (widget.sessionController == null) {
      _session.dispose();
    }
    _connection.dispose();
    _ownedHttpClient?.close();
    super.dispose();
  }

  /// Avisos del cierre de sesión y salida desde pantallas sin acceso
  /// (MOB-022).
  Widget _exitFramed(Widget content) => SessionExitFrame(
    controller: _sessionExit,
    navigation: _navigation,
    child: content,
  );

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: _session,
      child: LocalStoreScope(
        controller: _localStore,
        child: ConnectionScope(
          controller: _connection,
          child: ListenableBuilder(
            listenable: _navigation,
            builder: (context, _) {
              final generation = _navigation.generation;
              if (_navigatorGeneration != generation) {
                _navigatorGeneration = generation;
                _backGuard = ProtectedBackGuard();
              }
              return MaterialApp(
                key: ValueKey(generation),
                navigatorObservers: [_backGuard],
                title: 'OviApp',
                debugShowCheckedModeBanner: false,
                // La aplicación solo existe en español de México: también las
                // etiquetas propias de Material (por ejemplo, «Pestaña 1 de 2»
                // para lectores de pantalla) deben salir en ese idioma.
                locale: oviLocale,
                supportedLocales: const [oviLocale],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildOviTheme(),
                builder: (context, navigator) {
                  if (!_navigation.hasSession) return _exitFramed(navigator!);
                  final identity = _navigation.identity;
                  final permission = _navigation.shellPermission;
                  if (identity == null || permission == null) {
                    return _exitFramed(
                      OfflineAccessBlockedPage(
                        status: OfflineAccessStatus.unverifiable,
                        onReconnect: identity != null && _deliveryApi != null
                            ? _reconnect
                            : null,
                      ),
                    );
                  }
                  return _exitFramed(
                    SessionProtectionGate(
                      controller: _navigation.protection,
                      backGuard: _backGuard,
                      policy: _navigation.policy,
                      identity: identity,
                      permission: permission,
                      metadata: _navigation.metadata,
                      onReconnect: _deliveryApi != null ? _reconnect : null,
                      contentBuilder: (_) => SessionNavigationScope(
                        coordinator: _navigation,
                        child: navigator!,
                      ),
                    ),
                  );
                },
                home: widget.requireSignIn && !_navigation.hasSession
                    ? const AuthPage.signIn()
                    : AppShell(destinations: widget.destinations),
              );
            },
          ),
        ),
      ),
    );
  }
}
