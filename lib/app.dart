import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'api/api_client.dart';
import 'api/connection_status.dart';
import 'auth/auth_page.dart';
import 'config/api_config.dart';
import 'navigation/app_shell.dart';
import 'navigation/destinations.dart';
import 'offline_trust/offline_trust_controller.dart';
import 'offline_trust/offline_trust_frame.dart';
import 'pages/session_locked_page.dart';
import 'session/offline_access_policy.dart';
import 'session/session_controller.dart';
import 'session/session_navigation_coordinator.dart';
import 'session/session_protection_gate.dart';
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
    this.offlineTrust,
    this.destinations,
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

  /// Contraste de tiempo y trato de retiros de acceso (MOB-021). Sin estas
  /// dependencias el módulo queda inerte.
  final OfflineTrustDependencies? offlineTrust;

  /// Destinos opcionales del área operativa para pruebas.
  final List<AppDestination>? destinations;

  @override
  State<OviApp> createState() => _OviAppState();
}

class _OviAppState extends State<OviApp> {
  late final SessionController _session;
  late final ConnectionController _connection;
  late final LocalStoreController _localStore;
  late final SessionNavigationCoordinator _navigation;
  late final OfflineTrustController _offlineTrust;
  http.Client? _ownedHttpClient;
  int? _navigatorGeneration;
  late ProtectedBackGuard _backGuard;

  @override
  void initState() {
    super.initState();
    _session = widget.sessionController ?? SessionController();
    _offlineTrust = OfflineTrustController(
      session: _session,
      openStore: widget.openLocalStore ?? deviceLocalStoreFactory().open,
      dependencies: widget.offlineTrust,
    );
    _navigation = SessionNavigationCoordinator(
      _session,
      _offlineTrust.guard(widget.sessionNavigation),
    );
    _offlineTrust.attach(_navigation);
    _localStore = LocalStoreController(
      access: _navigation,
      openStore: widget.openLocalStore ?? deviceLocalStoreFactory().open,
    );

    final config = widget.apiConfig ?? ApiConfig.fromEnvironment();
    if (config is ApiConfigured) {
      final client = widget.httpClient ?? (_ownedHttpClient = http.Client());
      _connection = ConnectionController(
        client: ApiClient(config: config, httpClient: client),
      );
      // Una sola comprobación al abrir; después, solo a petición.
      unawaited(_connection.check());
    } else {
      _connection = ConnectionController.notConfigured(config);
    }
  }

  @override
  void dispose() {
    // Antes que la sesión: deja de escucharla y cierra la base abierta.
    _localStore.dispose();
    _offlineTrust.dispose();
    _navigation.dispose();
    if (widget.sessionController == null) {
      _session.dispose();
    }
    _connection.dispose();
    _ownedHttpClient?.close();
    super.dispose();
  }

  /// Avisos de reloj y de retiro de acceso sobre el contenido (MOB-021).
  Widget _framed(Widget navigator) =>
      OfflineTrustFrame(controller: _offlineTrust, child: navigator);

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
                  if (!_navigation.hasSession) return _framed(navigator!);
                  final identity = _navigation.identity;
                  final permission = _navigation.shellPermission;
                  if (identity == null || permission == null) {
                    return const OfflineAccessBlockedPage(
                      status: OfflineAccessStatus.unverifiable,
                    );
                  }
                  return SessionProtectionGate(
                    controller: _navigation.protection,
                    backGuard: _backGuard,
                    policy: _navigation.policy,
                    identity: identity,
                    permission: permission,
                    metadata: _navigation.metadata,
                    contentBuilder: (_) => SessionNavigationScope(
                      coordinator: _navigation,
                      child: _framed(navigator!),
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
